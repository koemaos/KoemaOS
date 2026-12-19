#!/bin/sh
# Usage: scripts/testes/repo-local.sh
# Tries scripts/repo-local.sh without docker, without the administrator and without a network: it
# runs from a copy of itself in a throwaway git checkout whose build-package.sh is a stand-in that
# follows the real one's contract (leaves the package in $XDG_CACHE_HOME/koema/pacotes/pkg and its
# name in .last; makepkg reads $HOME/.makepkg.conf there), and pacman, pacman-key and the keyring
# are a fake root of its own (--config with RootDir, DBPath, GPGDir and the rest inside the throwaway
# folder). Every key is a throwaway key. Fakeroot stands in for the administrator: pacman -Sy and
# pacman-key refuse a plain user even on a fake root. docker, sudo and pkexec on the PATH are traps
# that log and fail; the test fails if one of them was called.
# What it cannot show: pacman run as root reading the folder as the user alpm, PackageKit, a real
# build in a container.
# Needs pacman, pacman-key, repo-add, vercmp, makepkg, fakeroot, gpg, bsdtar, git, flock.
set -u
umask 022

repo_root=$(cd "$(dirname "$0")/../.." && pwd -P)
W=$(mktemp -d "${TMPDIR:-/tmp}/repo-local-teste.XXXXXX")
chmod 755 "$W"
cleanup() {
    for d in "$W"/gh-public "$W"/gnupg "$W"/xdg/koema/repo-local/chave "$W"/outra/chave; do
        [ -d "$d" ] && gpgconf --homedir "$d" --kill all >/dev/null 2>&1
    done
    rm -rf "$W"
}
trap cleanup EXIT
ok=0; failed=0
check() { d=$1; shift; if "$@" >"$W/last.out" 2>&1 </dev/null; then ok=$((ok + 1)); echo "ok   $d"; else failed=$((failed + 1)); echo "FAIL $d"; sed 's/^/     | /' "$W/last.out" | head -25; fi; }
# a command that must fail, and say something
refuses() { pat=$1; shift; out=$("$@" 2>&1) && { echo "it did not fail: $*"; return 1; }; case $out in *$pat*) ;; *) echo "no '$pat' in: $out"; return 1 ;; esac; }
has() { case $2 in *$1*) ;; *) echo "no '$1' in: $2"; return 1 ;; esac; }

p=$W; while [ "$p" != / ]; do
    case $(($(stat -c %a "$p") % 10)) in 1 | 3 | 5 | 7) ;; *) echo "the folder of the test ($p) cannot be entered by everyone: set TMPDIR to another one" >&2; exit 2 ;; esac
    p=$(dirname "$p")
done
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t

# --- traps for what must never run -----------------------------------------------------------------
mkdir "$W/bin"
for t in docker sudo pkexec unshare qemu-system-x86_64 mkarchiso; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/proibido.log"\nexit 99\n' "$t" "$W" > "$W/bin/$t"
    chmod +x "$W/bin/$t"
done
: > "$W/proibido.log"

# --- the throwaway checkout: the script, a stand-in builder, four commits ----------------------------
co=$W/co
mkdir -p "$co/scripts" "$co/packaging/koemaos-keyring"
cp "$repo_root/scripts/repo-local.sh" "$co/scripts/"
for n in koema-comp koema-shell koema-painel koema-loja koema-login koema-lock koema-hw koema-boot; do mkdir "$co/packaging/$n"; echo "pkgname=$n" > "$co/packaging/$n/PKGBUILD"; done
cat > "$co/scripts/build-package.sh" <<'EOF'
#!/bin/sh
set -eu
name=$1
root=$(cd "$(dirname "$0")/.." && pwd -P)
echo "build $name XDG_CACHE_HOME=${XDG_CACHE_HOME:-}" >> "$FAKE_LOG"
[ "${FAKE_BUILD_FAIL:-}" != "$name" ] || { echo "stand-in builder: failing on purpose" >&2; exit 1; }
c=$XDG_CACHE_HOME/koema/pacotes
mkdir -p "$c/pkg" "$c/home"
v=r$(git -C "$root" rev-list --count HEAD).$(git -C "$root" rev-parse --short HEAD)
w=$c/work/$name; rm -rf "$w"; mkdir -p "$w"
printf 'pkgname=%s\npkgver=%s\npkgrel=1\narch=(any)\npackage() { install -d "$pkgdir/usr/share/%s"; echo %s > "$pkgdir/usr/share/%s/v"; }\n' "$name" "$v" "$name" "$v" "$name" > "$w/PKGBUILD"
(cd "$w" && HOME="$c/home" PKGDEST="$c/pkg" BUILDDIR="$w/b" SRCDEST="$w/s" makepkg --nodeps --nocolor --force >/dev/null 2>&1)
echo "/cache/pkg/$name-$v-1-any.pkg.tar.zst" > "$c/pkg/.last"
EOF
git -C "$co" init -q -b main
i=0; while [ $i -lt 4 ]; do i=$((i + 1)); echo "$i" > "$co/n"; git -C "$co" add -A; git -C "$co" commit -q -m "c$i"; done
export FAKE_LOG=$W/build.log; : > "$FAKE_LOG"

# --- the fake pacman root, with a public repository trusted in its keyring ---------------------------------
conf=$W/etc/pacman.conf
mkdir -p "$W/etc/pacman.d" "$W/root" "$W/db/local" "$W/cache" "$W/hooks" "$W/gnupg" "$W/public" "$W/homefake" "$W/mk"
echo 9 > "$W/db/local/ALPM_DB_VERSION"
cat > "$conf" <<EOF
[options]
RootDir = $W/root
DBPath = $W/db/
CacheDir = $W/cache/
LogFile = $W/pacman.log
GPGDir = $W/gnupg/
HookDir = $W/hooks/
Architecture = any
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[koemaos]
SigLevel = Required
Server = file://$W/public
EOF
cp "$conf" "$W/pacman.conf.original"
pmr() { LC_ALL=C fakeroot -- pacman --config "$conf" "$@" </dev/null; }
pmq() { LC_ALL=C pacman --config "$conf" "$@" </dev/null; }
mkpkg() { # mkpkg <name> <version> <outdir>
    d=$W/mk/$1-$2; rm -rf "$d"; mkdir -p "$d"
    printf 'pkgname=%s\npkgver=%s\npkgrel=1\narch=(any)\npackage() { install -d "$pkgdir/usr/share/%s"; echo %s > "$pkgdir/usr/share/%s/v"; }\n' "$1" "$2" "$1" "$2" "$1" > "$d/PKGBUILD"
    (cd "$d" && HOME="$W/homefake" PKGDEST="$3" BUILDDIR="$d/b" SRCDEST="$d/s" makepkg --nodeps --nocolor --force >/dev/null 2>&1)
}
# the public repository: signed by a key of its own, which this machine trusts
mkdir -m 700 "$W/gh-public"
pg() { gpg --homedir "$W/gh-public" --batch "$@"; }
pg --quiet --pinentry-mode loopback --passphrase '' --quick-gen-key "repo-local test public key" ed25519 sign never 2>/dev/null
pubfpr=$(pg --with-colons --list-secret-keys 2>/dev/null | awk -F: '$1 == "fpr" {print $10; exit}')
pg --armor --export "$pubfpr" > "$W/public.asc" 2>/dev/null
publish() { # publish <koema-comp version> <koema-shell version>: the public repository, as published then
    rm -rf "$W/public"; mkdir -p "$W/public"
    mkpkg koema-comp "$1" "$W/public"; mkpkg koema-shell "$2" "$W/public"; mkpkg other-package 1 "$W/public"
    for f in "$W"/public/*.pkg.tar.zst; do pg --local-user "$pubfpr" --detach-sign --no-armor "$f"; done
    (cd "$W/public" && GNUPGHOME=$W/gh-public repo-add --sign --key "$pubfpr" koemaos.db.tar.gz ./*.pkg.tar.zst >/dev/null 2>&1)
}
publish r1.aaaaaaa r1.aaaaaaa
fakeroot -- pacman-key --config "$conf" --init >/dev/null 2>&1
fakeroot -- pacman-key --config "$conf" --add "$W/public.asc" >/dev/null 2>&1
fakeroot -- pacman-key --config "$conf" --lsign-key "$pubfpr" >/dev/null 2>&1
pmr -Sy >/dev/null 2>&1 || { echo "the fake pacman root does not work"; exit 2; }
pmr -S --noconfirm koema-comp koema-shell >/dev/null 2>&1   # the owner has the public versions installed

# the command under test
base=$W/xdg/koema/repo-local
rlenv() { env XDG_CACHE_HOME="$W/xdg" KOEMA_LOCAL_PACMAN_CONF="$conf" KOEMA_LOCAL_SUDO="fakeroot --" PATH="$W/bin:$PATH" "$@" </dev/null; }
rl() { rlenv sh "$co/scripts/repo-local.sh" "$@"; }
# rl_in <folder> args...: the same, with the folder named
rl_in() { f=$1; shift; rlenv KOEMA_REPO_LOCAL="$f" sh "$co/scripts/repo-local.sh" "$@"; }
# rl_fail <package> args...: the same, with the stand-in builder failing on that package
rl_fail() { n=$1; shift; rlenv FAKE_BUILD_FAIL="$n" sh "$co/scripts/repo-local.sh" "$@"; }

# --- the rule of the versions -----------------------------------------------------------------------
v() { [ "$(vercmp "$1" "$2")" = "$3" ] || { echo "vercmp $1 $2 is $(vercmp "$1" "$2"), not $3"; return 1; }; }
check "version: a later main is newer than the last public build" v r1725.0a1b2c3d-1 r1708.77cad36a-1 1
check "version: the next public build, from a later main, wins" v r1725.0a1b2c3d-1 r1800.9f8e7d6c-1 -1
check "version: the same commit is a tie (so it is left out)" v r1725.0a1b2c3d-1 r1725.0a1b2c3d-1 0
check "version: two local builds in a row, the second is newer" v r1730.1b2c3d4e-1 r1725.0a1b2c3d-1 1
check "version: 1000 commits is newer than 999" v r1000.0a1b2c3d-1 r999.77cad36a-1 1
check "version: same pkgver, public has the higher pkgrel" v 0.1.12-11 0.1.12-12 -1
check "version: same pkgver, local has the higher pkgrel" v 0.1.12-12 0.1.12-11 1

# --- the folders it must never touch ----------------------------------------------------------------
cache=$W/xdg/koema
mkdir -p "$cache/repo/x86_64" "$cache/pacotes/pkg" "$cache/iso" "$cache/repo.anterior" "$W/seguro"
ln -s "$cache/repo" "$W/ligacao"
find "$W/xdg" "$W/seguro" | sort > "$W/antes.lista"
for f in "$cache/repo" "$cache/repo/sub" "$cache/repo.anterior" "$cache/repo.anterior/a/b" "$cache/pacotes" "$cache/pacotes/koema/x" \
         "$cache/iso" "$cache/iso/x" "$cache/repo-prova-163" "$cache/iso-prova-9/y" "$cache" "$W/xdg" "$W" "$W/ligacao" "$W/ligacao/sub" "$co/dentro"; do
    check "refuses the folder $(echo "$f" | sed "s|$W|\$W|")" refuses "repo-local:" rl_in "$f" build --dry-run
done
refuse_sub() { refuses "$1" rl_in "$2" build --dry-run; }
check "refuses a folder with a space" refuse_sub "may only hold" "$W/com espaco"
check "refuses a folder with a colon" refuse_sub "may only hold" "$W/com:dois"
check "refuses a relative folder" refuse_sub "absolute" "relativa"
check "refuses by the key command too" refuses "repo-local:" rl_in "$cache/repo/k" key
untouched() { find "$W/xdg" "$W/seguro" | sort | diff - "$W/antes.lista"; }
check "the refused folders were left as they were" untouched
# the caches folder made of links to another disk (each name a link), the folder given by its real path
mkdir -p "$W/disk/koema/repo" "$W/disk/koema/repo.novo" "$W/disk/koema/repo-prova-177" "$W/disk/koema/pacotes" "$W/xdg2/koema"
for n in repo repo.novo repo-prova-177 pacotes; do ln -s "$W/disk/koema/$n" "$W/xdg2/koema/$n"; done
rl_in2() { f=$1; shift; rlenv XDG_CACHE_HOME="$W/xdg2" KOEMA_REPO_LOCAL="$f" sh "$co/scripts/repo-local.sh" "$@"; }
for f in "$W/disk/koema/repo/x" "$W/disk/koema/repo.novo" "$W/disk/koema/repo-prova-177/x" "$W/disk/koema/repo-prova-999" \
         "$W/disk/koema/iso-prova-5/y" "$W/disk/koema" "$W/disk"; do
    check "with the caches made of links, refuses the real path $(echo "$f" | sed "s|$W|\$W|")" refuses "repo-local:" rl_in2 "$f" build --dry-run
done
check "with the caches made of links, a folder of its own beside the real ones is fine" rl_in2 "$W/disk/koema/repo-local" build --dry-run
closed() {
    mkdir -m 700 "$W/fechada"
    out=$(rl_in "$W/fechada/repo-local" key 2>&1); rc=$?
    out2=$(rl_in "$W/fechada/repo-local" build --dry-run 2>&1); rc2=$?
    chmod 755 "$W/fechada"
    [ "$rc" != 0 ] && [ "$rc2" != 0 ] && has "cannot be entered by every user" "$out" && has "cannot be entered by every user" "$out2" && [ ! -e "$W/fechada/repo-local" ]
}
check "key and the dry run refuse a folder whose path is closed (the default would fall in a home folder), and make nothing" closed
check "build refuses a package that is not made from the project's code" refuses "not one of the packages" rl build koemaos
check "a folder of its own is fine (dry run)" rl_in "$W/seguro/mais" build --dry-run
check "the default folder is fine (dry run)" rl build --dry-run

not_main() {
    git -C "$co" checkout -q -b outro
    out=$(rl build --dry-run 2>&1); rc=$?
    git -C "$co" checkout -q main
    [ "$rc" != 0 ] && has "not on main" "$out"
}
check "refuses to build from a branch that is not main" not_main
usage_ok() { rl --help | grep -q '^Usage:' && ! rl >/dev/null 2>&1; }
check "no command prints the usage and fails; --help prints it" usage_ok

# --- the dry run writes and runs nothing ------------------------------------------------------------------
dry() {
    out=$(rl build --dry-run) || return 1
    has "dry run: nothing is built" "$out" && has "koema-comp" "$out" && has "koema-hw" "$out" && has "XDG_CACHE_HOME=$base/build" "$out" || return 1
    [ ! -e "$base" ] && [ ! -s "$FAKE_LOG" ] && [ ! -s "$W/proibido.log" ]
}
check "the dry run says what it would do and touches nothing" dry

# --- the key ----------------------------------------------------------------------------------------
check "build needs the key first" refuses "no key yet" rl build
mkkey() {
    rl key >/dev/null || return 1
    [ "$(stat -c %a "$base/chave")" = 700 ] && [ -s "$base/koema-local.asc" ] || return 1
    fpr=$(gpg --batch --show-keys --with-colons "$base/koema-local.asc" | awk -F: '$1 == "fpr" {print $10; exit}')
    [ -n "$fpr" ] || return 1
    gpg --batch --show-keys --with-colons "$base/koema-local.asc" | awk -F: '$1 == "uid" && $10 !~ /@/ {f = 1} END {exit !f}'
}
check "the key is made, mode 700, public half exported, identity without an address" mkkey
fpr=$(gpg --batch --show-keys --with-colons "$base/koema-local.asc" | awk -F: '$1 == "fpr" {print $10; exit}')
key_again() { rl key | grep -q 'already exists'; }
check "the key command is repeatable" key_again
realkey() {
    echo "$fpr" > "$co/packaging/koemaos-keyring/chave-de-assinatura"
    out=$(rl build koema-comp 2>&1) && return 1
    rm -f "$co/packaging/koemaos-keyring/chave-de-assinatura"
    has "real signing key" "$out"
}
check "the real key's fingerprint is refused" realkey

# --- building: the repository is swapped in whole, or not at all ---------------------------------------------
build_fail() {
    rl_fail koema-shell build koema-comp koema-shell >/dev/null 2>&1 && return 1
    [ ! -e "$base/atual" ] && [ -z "$(ls -A "$base/gen" 2>/dev/null)" ]
}
check "a build that fails leaves no repository at all (and nothing half made)" build_fail
check "build, with the stand-in builder" rl build koema-comp koema-shell
cat "$FAKE_LOG" > "$W/build.1"
built_ok() {
    [ -L "$base/atual" ] && [ -e "$base/atual/koema-local.db" ] && [ -e "$base/atual/koema-local.db.sig" ] || return 1
    ls "$base"/atual/koema-comp-r4.*-1-any.pkg.tar.zst "$base"/atual/koema-shell-r4.*-1-any.pkg.tar.zst >/dev/null || return 1
    for f in "$base"/atual/*.pkg.tar.zst; do [ -e "$f.sig" ] || { echo "no signature for $f"; return 1; }; done
    grep -q "XDG_CACHE_HOME=$base/build" "$W/build.1" && ! grep -q "XDG_CACHE_HOME=$W/xdg\$" "$W/build.1"
}
check "the packages, their signatures and the database are there, built in the folder's own cache" built_ok
marker() { bsdtar -xOf "$(ls "$base"/atual/koema-comp-*.pkg.tar.zst)" .PKGINFO | grep -qx 'packager = KoemaOS local build <local@koemaos.invalid>'; }
check "the package says it is a local build (the packager)" marker
gen1=$(readlink "$base/atual")
build_fail_keeps() {
    rl_fail koema-comp build koema-comp koema-shell >/dev/null 2>&1 && return 1
    [ "$(readlink "$base/atual")" = "$gen1" ] && ls "$base"/gen/.novo-* "$base"/gen/.candidatos-* >/dev/null 2>&1 && return 1
    return 0
}
check "a later build that fails leaves the repository as it was" build_fail_keeps
check "the build with no key trust still works (pacman is another step)" test -e "$base/atual/koema-local.db"
only_public_newer() { # the packages are strictly newer than the public r1: kept; nothing at all is left out
    out=$(rl status) && has "koema-comp" "$out" && has "koema-shell" "$out"
}
check "status lists both" only_public_newer

# --- pacman reads it: signature and trust ------------------------------------------------------------------
cat > "$W/etc/pacman.conf.sem-confianca" <<EOF
$(cat "$conf")

[koema-local]
SigLevel = Required
Server = file://$base/atual
EOF
untrusted() { # the same repository, in a pacman that does not trust the key: refused
    LC_ALL=C fakeroot -- pacman --config "$W/etc/pacman.conf.sem-confianca" -Sy </dev/null 2>&1 | grep -q "unknown\|PGP signature"
}
check "pacman without the key refuses the repository (unknown key)" untrusted
check "enable refuses until pacman trusts the key" refuses "trust" rl enable --yes
check "trust (the steps are shown, asked, run as the administrator)" rl trust --yes
closed_folder() { chmod 700 "$base"; out=$(rl enable --yes 2>&1); rc=$?; chmod 755 "$base"; [ "$rc" != 0 ] && has "cannot be entered by every user" "$out" && ! grep -q "Include" "$conf"; }
check "enable refuses a folder that not everyone can enter (pacman as root reads it as the user alpm)" closed_folder
declined() { out=$(printf 'n\nn\n' | env XDG_CACHE_HOME="$W/xdg" KOEMA_LOCAL_PACMAN_CONF="$conf" KOEMA_LOCAL_SUDO="fakeroot --" sh "$co/scripts/repo-local.sh" enable 2>&1); [ $? != 0 ] && has "skipped" "$out" && cmp -s "$W/pacman.conf.original" "$conf" && [ ! -e "$W/etc/pacman.d/koema-local.conf" ]; }
check "answering no to a step changes nothing" declined
trusted_now() { gpg --homedir "$W/gnupg" --batch --no-auto-check-trustdb --with-colons --list-keys "$fpr" 2>/dev/null | awk -F: '$1 == "pub" {print $2; exit}' | grep -q '^[fu]$'; }
check "the key is in pacman's keyring with full trust" trusted_now
check "enable (the file, then the line)" rl enable --yes
enabled_ok() {
    [ "$(pacman-conf --config "$conf" --repo-list | tr '\n' ' ')" = "koema-local koemaos " ] || { echo "order: $(pacman-conf --config "$conf" --repo-list | tr '\n' ' ')"; return 1; }
    diff "$W/pacman.conf.original" "$conf" > "$W/diff.out"
    [ "$(grep -c '^[<>]' "$W/diff.out")" = 3 ] && grep -q "^> Include = $W/etc/pacman.d/koema-local.conf" "$W/diff.out" || { cat "$W/diff.out"; return 1; }
    # the line is the last thing in [options]: the very next header follows it
    awk '/^Include = / {getline; getline; if ($0 != "[koemaos]") exit 1; found = 1} END {exit !found}' "$conf" || { echo "the Include is not right before [koemaos]"; return 1; }
    grep -qx 'SigLevel = Required' "$W/etc/pacman.d/koema-local.conf" && grep -qx "Server = file://$base/atual" "$W/etc/pacman.d/koema-local.conf"
}
check "the pacman.conf has the one line, last in [options]; the repository is read first, SigLevel Required" enabled_ok
enable_again() { rl enable --yes | grep -q 'already enabled'; }
check "enable is repeatable" enable_again
read_signed() {
    pmr -Sy >/dev/null 2>&1 || return 1
    out=$(pmq -Sl koema-local) && has "koema-local koema-comp r4." "$out" && has "koema-local koema-shell r4." "$out" || return 1
    pmq -Si koema-comp | grep -q '^Repository *: koema-local'
}
check "pacman reads the repository (-Sy with the database signature checked) and takes the package from it" read_signed
offered() { pmr -Su --noconfirm --print 2>&1 | grep -q "koema-local/koema-comp-r4\|atual/koema-comp-r4\|koema-comp-r4"; }
check "pacman -Su offers the local build over the installed public one" offered
install_local() {
    pmr -Su --noconfirm >/dev/null 2>&1 || return 1
    pmq -Q koema-comp | grep -q ' r4\.' && pmq -Qi koema-comp | grep -q '^Packager *: KoemaOS local build <local@koemaos.invalid>$'
}
check "the install passes the signature check, and -Qi says Packager: KoemaOS local build" install_local
tampered() { # a byte changed in a package: refused, in a pacman that trusts the key
    rm -rf "$W/adulterado" "$W/db2" "$W/cache2"; cp -r "$base/gen/$(basename "$(readlink "$base/atual")")" "$W/adulterado"
    mkdir -p "$W/db2/local" "$W/cache2"; echo 9 > "$W/db2/local/ALPM_DB_VERSION"
    f=$(ls "$W"/adulterado/koema-shell-*.pkg.tar.zst); printf 'x' | dd of="$f" bs=1 seek=40 conv=notrunc 2>/dev/null
    sed "s|^DBPath.*|DBPath = $W/db2/|; s|^CacheDir.*|CacheDir = $W/cache2/|; /^\[koemaos\]/,\$d" "$W/pacman.conf.original" > "$W/etc/pacman.conf.adulterado"
    printf '[koema-local]\nSigLevel = Required\nServer = file://%s/adulterado\n' "$W" >> "$W/etc/pacman.conf.adulterado"
    LC_ALL=C fakeroot -- pacman --config "$W/etc/pacman.conf.adulterado" -Sy </dev/null || return 1
    out=$(LC_ALL=C fakeroot -- pacman --config "$W/etc/pacman.conf.adulterado" -Sw --noconfirm koema-shell </dev/null 2>&1)
    case $out in *"invalid or corrupted"*) ;; *) echo "$out"; return 1 ;; esac
}
check "a package changed after signing is refused" tampered

# --- going back --------------------------------------------------------------------------------------
roll() {
    out=$(rl rollback) || return 1
    has "koema-comp r4." "$out" && has "public r1.aaaaaaa-1" "$out" && has "sudo pacman -S koemaos/koema-comp koemaos/koema-shell" "$out" || return 1
    has "disable" "$out"
}
check "rollback names each installed local package, its public version and the command" roll
back() {
    pmr -S --noconfirm koemaos/koema-comp koemaos/koema-shell 2>&1 | grep -q downgrading || return 1
    pmq -Q koema-comp | grep -q 'koema-comp r1.aaaaaaa-1'
}
check "pacman -S koemaos/<name> puts the public version back" back
returns() { pmr -Su --noconfirm --print 2>&1 | grep -q "koema-comp-r4"; }
check "with the local repository still on, the next -Su takes the local build again (hence 'disable')" returns

# --- the public repository passes ahead: the local one hides it until pruned -----------------------------
pubnew() { publish r1.aaaaaaa r10.bbbbbbb; pmr -Syy >/dev/null 2>&1; }
check "the public repository publishes a newer koema-shell" pubnew
pmr -Su --noconfirm >/dev/null 2>&1   # back on the local builds
hides() {
    out=$(pmr -Su --noconfirm 2>&1); has "there is nothing to do" "$out" || return 1
    out=$(rl status) && has "koema-shell" "$out" && has "HIDES the public one" "$out"
}
check "the older local koema-shell hides the newer public one, and status says so" hides
prune() {
    rl prune >/dev/null 2>&1 || return 1
    for f in "$base"/atual/koema-shell-*.pkg.tar.zst; do [ ! -e "$f" ] || return 1; done
    ls "$base"/atual/koema-comp-*.pkg.tar.zst >/dev/null
}
check "prune drops it from the repository (the other one stays)" prune
offered_public() { pmr -Syy >/dev/null 2>&1; pmr -Su --noconfirm --print 2>&1 | grep -q "/public/koema-shell-r10"; }
check "after the prune, pacman offers the public koema-shell" offered_public
gens() { [ "$(ls "$base/gen" | wc -l)" -le 2 ]; }
check "only this generation and the one before are kept" gens
empty() {
    publish r9.cccccccc r10.bbbbbbb
    pmr -Syy >/dev/null 2>&1; rl prune >/dev/null 2>&1 || return 1
    [ -e "$base/atual/koema-local.db" ] && [ -e "$base/atual/koema-local.db.sig" ] && ! ls "$base"/atual/*.pkg.tar.zst >/dev/null 2>&1 || return 1
    pmr -Sy >/dev/null 2>&1 && [ -z "$(pmq -Sl koema-local)" ]
}
check "when the public repository has caught up with everything, the repository is empty and pacman still reads it" empty

check "still only two generations after another" gens

# --- turning it off and forgetting the key ------------------------------------------------------------------
check "disable (the line, then the file)" rl disable --yes
disabled_ok() {
    cmp -s "$W/pacman.conf.original" "$conf" && [ ! -e "$W/etc/pacman.d/koema-local.conf" ] \
        && [ "$(pacman-conf --config "$conf" --repo-list | tr '\n' ' ')" = "koemaos " ]
}
check "the pacman.conf is byte for byte what it was, and the included file is gone" disabled_ok
check "disable is repeatable" rl disable --yes
check "untrust" rl untrust --yes
forgotten() { ! trusted_now; }
check "pacman no longer trusts the key" forgotten
refused_again() { LC_ALL=C fakeroot -- pacman --config "$W/etc/pacman.conf.sem-confianca" -Syy </dev/null 2>&1 | grep -q "unknown\|PGP signature"; }
check "and the repository is refused again" refused_again
check "no docker, sudo, pkexec or unshare was called" test ! -s "$W/proibido.log"

echo "$ok passed, $failed failed"
[ "$failed" = 0 ]
