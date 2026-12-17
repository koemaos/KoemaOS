#!/bin/sh
# Usage: scripts/testes/build-repo.sh
# Tries scripts/build-repo.sh and scripts/build-iso.sh with throwaway keys and tiny throwaway
# packages, in docker containers, under KOEMA_TESTE_DIR (default ~/.cache/koema/t-build-repo; the
# folder name must start with t-build-repo and the folder is removed at the end, only if it is new
# or holds the marker this test wrote). It never touches the real repository folders, the real
# keys or the gpg of this machine: every gpg command runs in a container, on key folders made here.
# The passphrase of the throwaway signing subkey reaches gpg through a stand-in for pinentry (a
# test hook of the script) or, on the real path, through a pseudo-terminal answering pinentry-curses.
# Needs docker, git, flock and python3 on this machine. About 15 minutes.
set -eu

repo_root=$(cd "$(dirname "$0")/../.." && pwd -P)
self=$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")
W="${KOEMA_TESTE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/koema/t-build-repo}"
case "$(basename "$W")" in
    t-build-repo*) ;;
    *) echo "KOEMA_TESTE_DIR must end in a folder named t-build-repo...: $W" >&2; exit 2 ;;
esac
if [ -e "$W" ] && [ ! -f "$W/.t-build-repo-marker" ]; then
    echo "$W exists and is not a folder of this test (no marker): not touching it" >&2; exit 2
fi
uid="$(id -u):$(id -g)"
image=koema-pacote:arch
pass=senha-de-descarte-$$
pass_count=0; fail_count=0
ok() { echo "ok   $*"; pass_count=$((pass_count + 1)); }
no() { echo "FAIL $*"; fail_count=$((fail_count + 1)); }
check() { # check "name" command...
    n=$1; shift
    if "$@" >/dev/null 2>&1; then ok "$n"; else no "$n"; fi
}
cleanup() { rm -rf "$W"; }
trap cleanup EXIT
rm -rf "$W"; mkdir -p -m 700 "$W"
: > "$W/.t-build-repo-marker"
mkdir -p "$W/keys" "$W/pk" "$W/pin" "$W/xdg" "$W/hooks"
chmod 700 "$W/keys"

# the guard itself: a folder with the wrong name, and a folder with the right name but no marker
mkdir -p "$W/guard/t-build-repo-alheio"; : > "$W/guard/t-build-repo-alheio/arquivo"
if KOEMA_TESTE_DIR="$W/guard" sh "$self" >/dev/null 2>&1; then no "the test refuses a folder not named t-build-repo*"; else ok "the test refuses a folder not named t-build-repo*"; fi
if KOEMA_TESTE_DIR="$W/guard/t-build-repo-alheio" sh "$self" >/dev/null 2>&1; then no "the test refuses a folder without its marker"; else ok "the test refuses a folder without its marker"; fi
check "the refused folders are still there" test -f "$W/guard/t-build-repo-alheio/arquivo"
if KOEMA_TESTE_DIR="$HOME" sh "$self" >/dev/null 2>&1; then no "the test refuses the home folder"; else ok "the test refuses the home folder"; fi
check "the home folder is still there" test -d "$HOME/.cache"

docker build -q -t "$image" --build-arg UID="$(id -u)" --build-arg GID="$(id -g)" - < "$repo_root/scripts/pacote.Dockerfile" >/dev/null

box() { # box script: a throwaway container as this user, $W mounted at /w
    docker run --rm --user "$uid" --tmpfs /tmp:mode=1777 -e HOME=/tmp -e P="$pass" -v "$W:/w" "$image" sh -ec "$1"
}

# --- keys. real: primary (certify only, offline) + one signing subkey with a passphrase, only the
# subkey in the folder (sec#). cs: certify+sign primary (the emergency key). exp, rev, dois: the
# subkey expired, revoked, two of them. duas: real plus another secret key. All keys that carry a
# passphrase use the same throwaway one.
box '
q() { gpg --batch --pinentry-mode loopback --passphrase "$P" "$@" 2>/dev/null; }
mkkey() { # mkkey <name> <primary use> <subkeys> <faked time or -> <subkey expiry> <rev or ->
    n=$1
    mkdir -m 700 /w/keys/$n.full /w/keys/$n
    export GNUPGHOME=/w/keys/$n.full
    ft=; [ "$4" = - ] || ft="--faked-system-time $4"
    q $ft --quick-gen-key "Teste $n <$n@teste.invalid>" ed25519 $2 never
    f=$(gpg --batch --with-colons --list-keys | awk -F: "/^fpr/ {print \$10; exit}")
    echo $f > /w/keys/$n.fpr
    i=0
    while [ $i -lt $3 ]; do q $ft --quick-add-key $f ed25519 sign $5; i=$((i + 1)); done
    if [ "$6" = rev ]; then
        printf "key 1\nrevkey\ny\n0\n\ny\nsave\n" | gpg --batch --pinentry-mode loopback --passphrase "$P" --command-fd 0 --edit-key $f >/dev/null 2>&1 || true
    fi
    gpg --batch --with-colons --list-keys | awk -F: "/^sub/ {s=1; next} s && /^fpr/ {print \$10; exit}" > /w/keys/$n.sub
    q --export-secret-subkeys > /tmp/$n.gpg
    q --armor --export $f > /w/keys/$n.pub
    export GNUPGHOME=/w/keys/$n
    q --import /tmp/$n.gpg
}
mkkey real cert 1 - 2y -
mkkey cs cert,sign 1 - 2y -
mkkey exp cert 1 20200101T000000 30d -
mkkey rev cert 1 - 2y rev
mkkey dois cert 2 - 2y -
plain() { # plain <name> <user id>: a key with no passphrase
    mkdir -m 700 /w/keys/$1
    export GNUPGHOME=/w/keys/$1
    gpg --batch --pinentry-mode loopback --passphrase "" --quick-gen-key "$2" ed25519 sign never 2>/dev/null
    gpg --batch --with-colons --list-keys | awk -F: "/^fpr/ {print \$10; exit}" > /w/keys/$1.fpr
}
plain mesmouid "KoemaOS chave de teste <teste@koema.invalid>"
plain outra "Outra <o@teste.invalid>"
plain naoinv "Chave <c@example.org>"
GNUPGHOME=/w/keys/outra gpg --batch --pinentry-mode loopback --passphrase "" --export-secret-keys > /tmp/o.gpg 2>/dev/null
cp -a /w/keys/real /w/keys/duas
GNUPGHOME=/w/keys/duas gpg --batch --pinentry-mode loopback --passphrase "" --import /tmp/o.gpg 2>/dev/null
cat /w/keys/real.pub /w/keys/cs.pub > /w/keys/pub.gpg'
fpr=$(cat "$W/keys/real.fpr"); sub=$(cat "$W/keys/real.sub"); outra=$(cat "$W/keys/outra.fpr"); csfpr=$(cat "$W/keys/cs.fpr")

# --- the stand-in for pinentry: the passphrase comes from the file senha beside it; it counts the
# questions and tells whether its own folder is writable, into the repository being built
cat > "$W/pin/pinentry" <<'EOF'
#!/bin/sh
d=$(dirname "$0")
if touch "$d/escrita" 2>/dev/null; then echo rw > /repo/.montagem; else echo ro > /repo/.montagem; fi
echo "OK ready"
while read -r cmd rest; do
    case $cmd in
        GETPIN) echo x >> /repo/.perguntas; read -r pw < "$d/senha"; echo "D $pw"; echo OK ;;
        BYE) echo OK; exit 0 ;;
        *) echo OK ;;
    esac
done
EOF
chmod 755 "$W/pin/pinentry"
echo "$pass" > "$W/pin/senha"
export KOEMA_PINENTRY_TESTE="$W/pin"

# --- hooks (files, so no quoting accidents): each is run as `exec sh <file> <repo.novo>`
hook() { printf '%s\n' "$2" > "$W/hooks/$1.sh"; }
hook corrupt 'echo x >> "$1"/x86_64/prova-a-3-1-any.pkg.tar.zst'
hook kill 'kill -9 $PPID'
hook rmsig 'rm "$1"/x86_64/prova-a-3-1-any.pkg.tar.zst.sig'
hook falha 'exit 1'
hook dorme 'sleep 25'
hook resign "docker run --rm --user $uid --tmpfs /tmp:mode=1777 -e HOME=/tmp -e GNUPGHOME=/tmp/gh -e P=$pass \\
    -v $W/keys/cs.full:/src:ro -v \"\$1:/r\" $image sh -ec 'mkdir -m 700 /tmp/gh; cp -a /src/private-keys-v1.d /src/pubring.kbx /tmp/gh/
    gpg --batch --yes --pinentry-mode loopback --passphrase \"\$P\" --local-user $csfpr --detach-sign --no-armor /r/x86_64/prova-a-3-1-any.pkg.tar.zst'"
with_hook() { # with_hook <hook name> <command...>
    h=$1; shift
    (KOEMA_GANCHO_ANTES_DE_VERIFICAR="exec sh $W/hooks/$h.sh \"\$1\""; export KOEMA_GANCHO_ANTES_DE_VERIFICAR; "$@")
}

# --- throwaway packages: mkpkg <dest> <name> <version> [<folder with keyring files>]
mkpkg() {
    set -- "$1" "$2" "$3" "${4:-nenhum}"
    mkdir -p "$W/pk/$1"
    box "
        mkdir /tmp/w && cd /tmp/w
        if [ -d /w/$4 ]; then cp /w/$4/* .; fi
        {
        printf \"pkgname=$2\\npkgver=$3\\npkgrel=1\\npkgdesc=t\\narch=(any)\\nlicense=(GPL-3.0-or-later)\\n\"
        if [ -d /w/$4 ]; then echo 'package() { cd \"\$startdir\"; install -Dm644 koemaos.gpg koemaos-trusted koemaos-revoked -t \"\$pkgdir/usr/share/pacman/keyrings\"; }'
        else echo 'package() { mkdir -p \"\$pkgdir/usr/share/t\"; echo \"\$pkgname \$pkgver\" > \"\$pkgdir/usr/share/t/\$pkgname\"; }'; fi
        } > PKGBUILD
        PKGDEST=/w/pk/$1 BUILDDIR=/tmp/b makepkg --nodeps --force >/tmp/mk.log 2>&1 || { cat /tmp/mk.log; exit 1; }"
}
keyring_files() { # keyring_files <folder under $W> <public key file under $W> <fingerprint>...
    d=$1; p=$2; shift 2
    mkdir -p "$W/$d"; cp "$W/$p" "$W/$d/koemaos.gpg"; : > "$W/$d/koemaos-trusted"; : > "$W/$d/koemaos-revoked"
    for f in "$@"; do echo "$f:4:" >> "$W/$d/koemaos-trusted"; done
}
keyring_files kr-real keys/pub.gpg "$fpr" "$csfpr"
mkpkg v1 koemaos-keyring 1 kr-real; mkpkg v1 prova-a 1; mkpkg v1 prova-b 1
mkpkg v2 koemaos-keyring 1 kr-real; mkpkg v2 prova-a 2; mkpkg v2 prova-b 1
mkpkg v3 koemaos-keyring 1 kr-real; mkpkg v3 prova-a 3; mkpkg v3 prova-b 1
ls "$W/pk/v1" | grep -q prova-a || { echo "could not build the throwaway packages" >&2; exit 1; }

cache="$W/xdg/koema"
# run_repo <expected fingerprint> <gpg home> <packages folder> [<script options>]
run_repo() {
    e=$1; h=$2; p=$3; shift 3
    env XDG_CACHE_HOME="$W/xdg" KOEMA_CHAVE_ESPERADA="$e" KOEMA_GNUPGHOME="$h" KOEMA_PACOTES_PRONTOS="$p" \
        sh "$repo_root/scripts/build-repo.sh" "$@" < /dev/null
}
real() { run_repo "$fpr" "$W/keys/real" "$@"; }
snap() { # snap <cache> <folder>
    (cd "$1/$2" 2>/dev/null && find . -type f -o -type l | sort | xargs sha256sum 2>/dev/null | sha256sum) || echo none
}
refuses() { # refuses <name> <text expected in the message> <command...>
    n=$1; t=$2; shift 2
    if msg=$("$@" 2>&1); then no "$n (it ran)"; else case $msg in *"$t"*) ok "$n" ;; *) no "$n (message: $msg)" ;; esac; fi
}
nothing_there() { [ ! -e "$cache/repo" ] && [ ! -e "$cache/repo.novo" ]; }

# --- refusals of the hooks (nothing is built: no repository appears)
refuses "a hook with a key that is not a throwaway one: refused, names the hook" "KOEMA_PACOTES_PRONTOS" run_repo "$(cat "$W/keys/naoinv.fpr")" "$W/keys/naoinv" "$W/pk/v1"
refuses "a hook value with docker flags in it: refused" "is not a folder" env KOEMA_PINENTRY_TESTE='/x --privileged --network host' XDG_CACHE_HOME="$W/xdg" KOEMA_GNUPGHOME="$W/keys/real" KOEMA_CHAVE_ESPERADA="$fpr" KOEMA_PACOTES_PRONTOS="$W/pk/v1" sh "$repo_root/scripts/build-repo.sh"
mkdir "$W/keys/a:b"; cp -a "$W/keys/real/." "$W/keys/a:b/"
refuses "a key folder with a colon in its path: refused" "must not contain" run_repo "$fpr" "$W/keys/a:b" "$W/pk/v1"
refuses "unexpected key: refused, says the expected one" "expected primary $outra" run_repo "$outra" "$W/keys/real" "$W/pk/v1"
refuses "a fingerprint that is not 40 hex characters: refused" "40 hex" run_repo "ABC123" "$W/keys/real" "$W/pk/v1"
chmod 755 "$W/keys/real"
refuses "world-readable key folder: refused" "mode 700" run_repo "$fpr" "$W/keys/real" "$W/pk/v1"
chmod 700 "$W/keys/real"
refuses "key with the test user ID: refused" "user ID" run_repo "$(cat "$W/keys/mesmouid.fpr")" "$W/keys/mesmouid" "$W/pk/v1"
refuses "primary with its secret part: refused" "offline" run_repo "$fpr" "$W/keys/real.full" "$W/pk/v1"
refuses "a primary that also signs: refused" "certify-only" run_repo "$csfpr" "$W/keys/cs" "$W/pk/v1"
refuses "an expired signing subkey: refused" "no valid secret signing subkey" run_repo "$(cat "$W/keys/exp.fpr")" "$W/keys/exp" "$W/pk/v1"
refuses "a revoked signing subkey: refused" "no valid secret signing subkey" run_repo "$(cat "$W/keys/rev.fpr")" "$W/keys/rev" "$W/pk/v1"
refuses "two valid signing subkeys: refused" "more than one valid signing subkey" run_repo "$(cat "$W/keys/dois.fpr")" "$W/keys/dois" "$W/pk/v1"
refuses "two secret keys in the folder: refused" "does not hold the expected key" run_repo "$fpr" "$W/keys/duas" "$W/pk/v1"
mkdir "$repo_root/.build-repo-dentro"; cp -a "$W/keys/real/." "$repo_root/.build-repo-dentro/"; chmod 700 "$repo_root/.build-repo-dentro"
refuses "key folder inside the repository: refused" "inside the repository" run_repo "$fpr" "$repo_root/.build-repo-dentro" "$W/pk/v1"
rm -rf "$repo_root/.build-repo-dentro"
if [ -z "$(grep -v '^#' "$repo_root/packaging/koemaos-keyring/chave-de-assinatura" 2>/dev/null | tr -d ' \n')" ]; then
    refuses "no real key yet: refused" "does not exist yet" env -u KOEMA_PINENTRY_TESTE XDG_CACHE_HOME="$W/xdg" KOEMA_GNUPGHOME="$W/keys/real" sh "$repo_root/scripts/build-repo.sh"
fi
check "no repository made by the refusals" nothing_there

# --- the test key as the real key: made here as build-repo.sh --test-key makes it (this checkout
# cannot run --test-key: git tracks the real keyring files), then refused by fingerprint
box 'mkdir -p /w/xdg/koema; mkdir -m 700 /w/xdg/koema/repo-chave-teste; GNUPGHOME=/w/xdg/koema/repo-chave-teste gpg --batch --quiet --passphrase "" --quick-gen-key "KoemaOS chave de teste <teste@koema.invalid>" ed25519 sign never' >/dev/null 2>&1
tfpr=$(box 'export GNUPGHOME=/tmp/g; mkdir -m 700 /tmp/g; cp -a /w/xdg/koema/repo-chave-teste/. /tmp/g/; gpg --batch --with-colons --list-keys | awk -F: "/^fpr/ {print \$10; exit}"')
refuses "the test key as the real key: refused" "throwaway test key" run_repo "$tfpr" "$cache/repo-chave-teste" "$W/pk/v1"
rm -rf "$cache/repo.novo" "$cache/repo"

# --- the real structure, through the hooks: one passphrase prompt, signed by the subkey, installable with only the public key
if real "$W/pk/v1" > "$W/v1.log" 2>&1; then ok "v1 built"; else no "v1 built"; sed 's/^/    /' "$W/v1.log" | tail -20; fi
check "passphrase asked once for the packages and the database" test "$(wc -l < "$cache/repo/.perguntas")" = 1
check "the pinentry folder is mounted read-only" grep -qx ro "$cache/repo/.montagem"
check "the test run said so and marked the repository" sh -c "grep -q 'MODO DE TESTE: KOEMA_CHAVE_ESPERADA' '$W/v1.log' && grep -q '^test hooks' '$cache/repo/.kind'"
check "repo/x86_64 has the database and the signatures (db, files, links)" sh -c "cd '$cache/repo/x86_64' && ls koemaos.db.tar.gz.sig koemaos.files.tar.gz.sig koemaos.db.sig koemaos.files.sig prova-a-1-1-any.pkg.tar.zst.sig koemaos-keyring-1-1-any.pkg.tar.zst.sig"
check "every published file is readable by others (signatures and the public key too)" sh -c "[ -z \"\$(find '$cache/repo' -type f ! -name '.*' ! -perm -o=r)\" ]"
check "no repo.anterior after the first build" test ! -e "$cache/repo.anterior"
install_test() { # install_test <folder> <package>: a clean Arch container that trusts only the shipped public key installs it
    docker run --rm --network none -v "$1:/repo:ro" archlinux:base sh -ec '
        pacman-key --init >/dev/null 2>&1
        bsdtar -C / -xf /repo/x86_64/koemaos-keyring-*.pkg.tar.zst usr/share/pacman/keyrings
        pacman-key --populate koemaos >/dev/null 2>&1
        printf "[options]\nSigLevel = Required DatabaseRequired\n[koemaos]\nServer = file:///repo/x86_64\n" > /tmp/p.conf
        pacman --config /tmp/p.conf -Sy >/dev/null
        pacman --config /tmp/p.conf -S --noconfirm '"$2"' >/dev/null
        pacman -Q '"$2"
}
check "a clean container with only the public key installs from it (no network)" install_test "$cache/repo" prova-a
subsig() { # made by the subkey, not by the primary, checked with a keyring of only the public key
    docker run --rm --network none -v "$cache/repo:/repo:ro" -v "$W/keys/real.pub:/pub.gpg:ro" archlinux:base sh -ec '
        mkdir -m 700 /tmp/g; gpg --homedir /tmp/g --batch --import /pub.gpg 2>/dev/null
        gpg --homedir /tmp/g --status-fd 1 --verify /repo/x86_64/prova-a-1-1-any.pkg.tar.zst.sig 2>/dev/null \
            | awk -v s="$1" -v p="$2" "/VALIDSIG/ {ok = (\$3==s && \$3!=p)} END {exit !ok}"' sh "$sub" "$fpr"
}
check "the signature is the subkey's" subsig
# does pacman -Swdd really check the signatures? a wrong .sig on one package must stop it
swdd_wrong_sig() {
    docker run --rm --network none -v "$cache/repo:/repo:ro" archlinux:base sh -ec '
        pacman-key --init >/dev/null 2>&1
        bsdtar -C / -xf /repo/x86_64/koemaos-keyring-*.pkg.tar.zst usr/share/pacman/keyrings
        pacman-key --populate koemaos >/dev/null 2>&1
        cp -a /repo /tmp/r
        printf "[options]\nSigLevel = Required DatabaseRequired\n[koemaos]\nServer = file:///tmp/r/x86_64\n" > /tmp/p.conf
        pacman --config /tmp/p.conf -Sy >/dev/null
        cp /tmp/r/x86_64/koemaos.db.tar.gz.sig /tmp/r/x86_64/prova-a-1-1-any.pkg.tar.zst.sig
        mkdir /tmp/c
        if pacman --config /tmp/p.conf --cachedir /tmp/c -Swdd --noconfirm prova-a >/dev/null 2>&1; then exit 1; fi'
}
check "pacman -Swdd with SigLevel Required rejects a package whose .sig is wrong" swdd_wrong_sig
v1=$(snap "$cache" repo)

real "$W/pk/v2" > "$W/v2.log" 2>&1 && ok "v2 built" || no "v2 built"
check "v2: repo.anterior is the whole v1 repository" test "$(snap "$cache" repo.anterior)" = "$v1"
check "v2: the new repository has prova-a 2 only" sh -c "ls '$cache/repo/x86_64' | grep -q 'prova-a-2-1' && ! ls '$cache/repo/x86_64' | grep -q 'prova-a-1-1'"
real "$W/pk/v3" > "$W/v3.log" 2>&1 && ok "v3 built" || no "v3 built"
check "v3: the previous version is kept (a 2) and the one before it (a 1) is gone" sh -c "ls '$cache/repo.anterior/x86_64' | grep -q 'prova-a-2-1' && ! ls '$cache/repo.anterior/x86_64' '$cache/repo/x86_64' | grep -q 'prova-a-1-1'"
v3=$(snap "$cache" repo); a3=$(snap "$cache" repo.anterior)

untouched() { test "$(snap "$cache" repo)" = "$v3" && test "$(snap "$cache" repo.anterior)" = "$a3" && test ! -e "$cache/repo.novo"; }
fails_with() { # fails_with <name> <text in its log> <command...>: the run fails, says so, and leaves the repositories as they were
    n=$1; t=$2; shift 2
    if "$@" > "$W/f.log" 2>&1; then no "$n (it ran)"; elif grep -q "$t" "$W/f.log"; then ok "$n"; else no "$n (log: $(tail -3 "$W/f.log"))"; fi
    check "$n: repo and repo.anterior untouched, no repo.novo" untouched
}
fails_with "a package changed after signing" "does not verify" with_hook corrupt real "$W/pk/v3"
fails_with "a package without its .sig" "no signature for" with_hook rmsig real "$W/pk/v3"
fails_with "a package signed by another key the keyring trusts (the primary-type emergency key)" "not signed by the expected key" with_hook resign real "$W/pk/v3"
echo "errada" > "$W/pin/senha"
fails_with "a wrong passphrase" "gpg" real "$W/pk/v3"
echo "$pass" > "$W/pin/senha"

# --- an interrupted run
if with_hook kill real "$W/pk/v3" > "$W/kill.log" 2>&1; then no "killed run"; else ok "killed run: it died"; fi
check "killed run: repo and repo.anterior untouched" test "$(snap "$cache" repo)" = "$v3" -a "$(snap "$cache" repo.anterior)" = "$a3"
check "killed run: the dead run's repo.novo is there" test -d "$cache/repo.novo"
real "$W/pk/v3" > "$W/depois.log" 2>&1 && ok "the next run builds" || no "the next run builds"
check "the leftover repo.novo was removed and said so" sh -c "grep -q 'leftovers of a dead run' '$W/depois.log' && test ! -e '$cache/repo.novo'"
# died between the two renames: no repo, repo.anterior holds the previous one
mv "$cache/repo" "$cache/repo.anterior.x"; rm -rf "$cache/repo.anterior"; mv "$cache/repo.anterior.x" "$cache/repo.anterior"; mkdir "$cache/repo.novo"
snap_a=$(snap "$cache" repo.anterior)
with_hook falha real "$W/pk/v3" > "$W/meio.log" 2>&1 || true
check "died between the renames: repo.anterior was put back as repo" sh -c "grep -q 'put back' '$W/meio.log' && test \"$(snap "$cache" repo)\" = \"$snap_a\""

# --- two runs at once: the second is refused, the first is not harmed
(with_hook dorme real "$W/pk/v3" > "$W/primeira.log" 2>&1) &
primeira=$!
n=0; while [ ! -d "$cache/repo.novo" ] && [ $n -lt 90 ]; do sleep 1; n=$((n + 1)); done
refuses "a second run at the same time: refused" "another build-repo.sh is running" real "$W/pk/v3"
if wait $primeira; then ok "the first run finished well"; else no "the first run finished well"; fi
check "the two runs left a sane repository" test -f "$cache/repo/x86_64/koemaos.db" -a ! -e "$cache/repo/repo.novo"

# --- build-iso.sh: says which kind it uses, and --release takes only a real one
mkdir -p "$W/iso-repo/x86_64"; : > "$W/iso-repo/koemaos.gpg"; : > "$W/iso-repo/x86_64/koemaos.db"
refuses "build-iso --release with a repository that has no marker: refused" "not marked real" env KOEMA_REPO_DIR="$W/iso-repo" sh "$repo_root/scripts/build-iso.sh" --release
echo "test --test-key" > "$W/iso-repo/.kind"
refuses "build-iso --release with a test repository: refused, says TEST" "TEST key" env KOEMA_REPO_DIR="$W/iso-repo" sh "$repo_root/scripts/build-iso.sh" --release

# --- a root of its own, with a git of its own: the real path with no hook at all, on a terminal
names=$(sed -n '/^    names="/,/"$/p' "$repo_root/scripts/build-repo.sh" | tr -d '"' | sed 's/^    names=//')
mkroot() { # mkroot <folder>: a copy of the scripts and a keyring folder (committed or not: the caller)
    r=$W/$1
    mkdir -p "$r/scripts" "$r/packaging/koemaos-keyring"
    cp "$repo_root/scripts/build-repo.sh" "$r/scripts/"
    for n in $names; do # a PKGBUILD for every package: the script asks makepkg which version it gives now
        mkdir -p "$r/packaging/$n"
        v=1; [ "$n" != python-pid ] || v=2
        printf 'pkgname=%s\npkgver=%s\npkgrel=1\npkgdesc=t\narch=(any)\nlicense=(GPL-3.0-or-later)\n' "$n" "$v" > "$r/packaging/$n/PKGBUILD"
        # pkgrel 3 in these: makepkg sets it back to 1 in the built file, and the commit alone must decide
        case $n in koema-comp | koema-shell | koema-painel | koema-loja | koema-login | koema-lock | koema-hw) sed -i 's/^pkgrel=1/pkgrel=3/' "$r/packaging/$n/PKGBUILD"; echo 'pkgver() { :; }' >> "$r/packaging/$n/PKGBUILD" ;; esac
    done
    cat > "$r/scripts/build-package.sh" <<'EOF'
#!/bin/sh
# stand-in: builds only koemaos-keyring, from the files of its folder (STUB_ADULTERA adds a line to koemaos-revoked)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd -P)
pkg="${XDG_CACHE_HOME}/koema/pacotes/pkg"
mkdir -p "$pkg"
docker run --rm --user "$(id -u):$(id -g)" --tmpfs /tmp:mode=1777 -e HOME=/tmp -e ADULTERA="${STUB_ADULTERA:-}" \
    -v "$root/packaging/koemaos-keyring:/k:ro" -v "$pkg:/out" koema-pacote:arch sh -ec '
    mkdir /tmp/w; cd /tmp/w
    cp /k/koemaos.gpg /k/koemaos-trusted /k/koemaos-revoked .
    [ -z "$ADULTERA" ] || echo x >> koemaos-revoked
    printf "pkgname=koemaos-keyring\npkgver=1\npkgrel=1\npkgdesc=t\narch=(any)\nlicense=(GPL-3.0-or-later)\n" > PKGBUILD
    echo "package() { cd \"\$startdir\"; install -Dm644 koemaos.gpg koemaos-trusted koemaos-revoked -t \"\$pkgdir/usr/share/pacman/keyrings\"; }" >> PKGBUILD
    PKGDEST=/out BUILDDIR=/tmp/b makepkg --nodeps --force >/dev/null 2>&1'
EOF
}
commit_root() { # commit_root <folder>
    git -C "$W/$1" init -q
    git -C "$W/$1" add -A
    git -C "$W/$1" -c user.name=t -c user.email=t@teste.invalid -c commit.gpgsign=false commit -q -m t
}
# the 18 other packages, in a packages folder: also a planted look-alike and two versions of one
c2="$W/xdg2/koema"
mkdir -p "$c2/pacotes/pkg"
cat > "$W/mk18.sh" <<'EOF'
set -e
mkdir /tmp/w; cd /tmp/w
hdr() { printf 'pkgname=%s\npkgver=%s\npkgrel=1\npkgdesc=t\narch=(any)\nlicense=(GPL-3.0-or-later)\n' "$1" "$2"; }
for n in $NAMES; do
    if [ "$n" = koemaos-keyring ]; then continue; fi
    { hdr "$n" 1; echo 'package() { mkdir -p "$pkgdir/usr/share/t"; echo $pkgname > "$pkgdir/usr/share/t/$pkgname"; }'; } > PKGBUILD
    PKGDEST=/w/xdg2/koema/pacotes/pkg BUILDDIR=/tmp/b makepkg --nodeps --force >/dev/null 2>&1
done
hdr outro 9999 > PKGBUILD
PKGDEST=/tmp/x BUILDDIR=/tmp/b makepkg --nodeps --force >/dev/null 2>&1
cp /tmp/x/outro-9999-1-any.pkg.tar.zst /w/xdg2/koema/pacotes/pkg/koema-comp-9999-1-any.pkg.tar.zst
{ hdr python-pid 2; echo 'package() { mkdir -p "$pkgdir/usr/share/t"; echo 2 > "$pkgdir/usr/share/t/python-pid"; }'; } > PKGBUILD
PKGDEST=/w/xdg2/koema/pacotes/pkg BUILDDIR=/tmp/b makepkg --nodeps --force >/dev/null 2>&1
EOF
docker run --rm --user "$uid" --tmpfs /tmp:mode=1777 -e HOME=/tmp -e NAMES="$names" -v "$W:/w" "$image" sh /w/mk18.sh
# the seven packages made from the project source are named after the HEAD of the root they are for
cat > "$W/mkgit.sh" <<'EOF'
set -e
mkdir /tmp/w; cd /tmp/w
for n in koema-comp koema-shell koema-painel koema-loja koema-login koema-lock koema-hw; do
    rm -f /w/$XD/koema/pacotes/pkg/$n-1-1-any.pkg.tar.zst /w/$XD/koema/pacotes/pkg/$n-r*
    printf 'pkgname=%s\npkgver=r1.%s\npkgrel=1\npkgdesc=t\narch=(any)\nlicense=(GPL-3.0-or-later)\n' "$n" "$H" > PKGBUILD
    echo 'package() { mkdir -p "$pkgdir/usr/share/t"; echo $pkgname > "$pkgdir/usr/share/t/$pkgname"; }' >> PKGBUILD
    PKGDEST=/w/$XD/koema/pacotes/pkg BUILDDIR=/tmp/b makepkg --nodeps --force >/dev/null 2>&1
done
EOF
mkgit() { # mkgit <xdg folder under $W> <root>
    docker run --rm --user "$uid" --tmpfs /tmp:mode=1777 -e HOME=/tmp -e XD="$1" -e H="$(git -C "$W/$2" rev-parse --short=7 HEAD)" -v "$W:/w" "$image" sh /w/mkgit.sh
}
tgit() { # tgit <root> <git args>: git as the test's committer
    r=$1; shift
    git -C "$W/$r" -c user.name=t -c user.email=t@teste.invalid -c commit.gpgsign=false "$@"
}
mkroot root1
cp "$W/kr-real/"* "$W/root1/packaging/koemaos-keyring/"
echo "$fpr" > "$W/root1/packaging/koemaos-keyring/chave-de-assinatura"
commit_root root1
r1="$W/root1/scripts/build-repo.sh"
realrun() { # realrun <script>: no hook at all, no terminal
    env -u KOEMA_PINENTRY_TESTE -u KOEMA_CHAVE_ESPERADA -u KOEMA_PACOTES_PRONTOS -u KOEMA_GANCHO_ANTES_DE_VERIFICAR \
        XDG_CACHE_HOME="$W/xdg2" KOEMA_GNUPGHOME="$W/keys/real" sh "$1" < /dev/null
}
refuses "the real path with no terminal: refused" "terminal" realrun "$r1"
echo "ABC" > "$W/root1/packaging/koemaos-keyring/chave-de-assinatura"; git -C "$W/root1" -c user.name=t -c user.email=t@teste.invalid -c commit.gpgsign=false commit -qam f
refuses "a committed fingerprint file that is not 40 hex characters: refused" "40 hex" realrun "$r1"
echo "$fpr" > "$W/root1/packaging/koemaos-keyring/chave-de-assinatura"; git -C "$W/root1" -c user.name=t -c user.email=t@teste.invalid -c commit.gpgsign=false commit -qam f
mkgit xdg2 root1
echo "$fpr:4:" >> "$W/root1/packaging/koemaos-keyring/koemaos-trusted"
refuses "keyring files with uncommitted changes: refused" "uncommitted" realrun "$r1"
git -C "$W/root1" checkout -q -- packaging/koemaos-keyring/koemaos-trusted
refuses "--test-key when git tracks the keyring files: refused" "git tracks" env XDG_CACHE_HOME="$W/xdg2" sh "$r1" --test-key

cat > "$W/pty.py" <<'EOF'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("sh", ["sh", sys.argv[1]])
out = b""; sent = 0; t0 = time.time()
while time.time() - t0 < 900:
    r, _, _ = select.select([fd], [], [], 1)
    if r:
        try: d = os.read(fd, 4096)
        except OSError: break
        if not d: break
        out += d
    if not sent and b"assphrase" in out:
        time.sleep(0.5); os.write(fd, (os.environ["PW"] + "\r").encode()); sent = 1
_, st = os.waitpid(pid, 0)
open(sys.argv[2], "wb").write(out)
sys.exit(os.waitstatus_to_exitcode(st))
EOF
ptyrun() { # ptyrun <script> <log>: the real path on a terminal; the passphrase is typed once
    env -u KOEMA_PINENTRY_TESTE -u KOEMA_CHAVE_ESPERADA -u KOEMA_PACOTES_PRONTOS -u KOEMA_GANCHO_ANTES_DE_VERIFICAR \
        XDG_CACHE_HOME="$W/xdg2" KOEMA_GNUPGHOME="$W/keys/real" PW="$pass" TERM=xterm python3 -I "$W/pty.py" "$1" "$2"
}
if ptyrun "$r1" "$W/real1.log"; then ok "the real path on a terminal built (one passphrase typed)"; else no "the real path on a terminal built"; tail -c 1500 "$W/real1.log"; fi
check "the real build is marked real with the primary's fingerprint" grep -qx "real $fpr" "$c2/repo/.kind"
check "a planted look-alike was skipped and the older version of python-pid left out" sh -c "grep -a -q 'skipped .*koema-comp-9999' '$W/real1.log' && ls '$c2/repo/x86_64' | grep -q python-pid-2-1 && ! ls '$c2/repo/x86_64' | grep -q python-pid-1-1"
check "the planted package is not in the repository" sh -c "! ls '$c2/repo/x86_64' | grep -q 9999"
check "the real repository installs in a clean container" install_test "$c2/repo" koemaos-aplicativos
real_a=$(snap "$c2" repo)
refuses "a test build (hooks) will not replace a real repository" "marked real" env XDG_CACHE_HOME="$W/xdg2" KOEMA_CHAVE_ESPERADA="$fpr" KOEMA_GNUPGHOME="$W/keys/real" KOEMA_PACOTES_PRONTOS="$W/pk/v1" sh "$repo_root/scripts/build-repo.sh"
# from a copy whose keyring files git does not track (this checkout tracks the real ones, and --test-key stops there first)
mkroot root0
refuses "--test-key will not replace a real repository" "marked real" env XDG_CACHE_HOME="$W/xdg2" sh "$W/root0/scripts/build-repo.sh" --test-key
check "the real repository is untouched by those refusals" test "$(snap "$c2" repo)" = "$real_a"
# a real build over a test one: the test one is not kept as repo.anterior
mv "$c2/repo" "$c2/repo.real"
env XDG_CACHE_HOME="$W/xdg2" KOEMA_CHAVE_ESPERADA="$fpr" KOEMA_GNUPGHOME="$W/keys/real" KOEMA_PACOTES_PRONTOS="$W/pk/v1" sh "$repo_root/scripts/build-repo.sh" < /dev/null > "$W/t2.log" 2>&1 || no "a test build over nothing"
check "that one is marked test" grep -q '^test' "$c2/repo/.kind"
if ptyrun "$r1" "$W/real2.log"; then ok "the real path built over a test repository"; else no "the real path built over a test repository"; tail -c 1500 "$W/real2.log"; fi
check "the test repository was not kept as repo.anterior, and said so" sh -c "test ! -e '$c2/repo.anterior' && grep -a -q 'not kept as repo.anterior' '$W/real2.log'"
check "and the new one is real" grep -qx "real $fpr" "$c2/repo/.kind"
if ptyrun "$r1" "$W/real3.log"; then ok "the real path built over a real repository"; else no "the real path built over a real repository"; fi
check "a real repository is kept as repo.anterior" grep -qx "real $fpr" "$c2/repo.anterior/.kind"
check "the keyring package of a real build is not rebuilt: the same bytes in repo and repo.anterior" sh -c "cmp '$c2'/repo/x86_64/koemaos-keyring-*.pkg.tar.zst '$c2'/repo.anterior/x86_64/koemaos-keyring-*.pkg.tar.zst"
rm -rf "$c2/repo.real"

# --- a package that is not the version the PKGBUILD gives now: refused, naming it and both versions
# (the real path, on a terminal; the refusal comes before anything is signed)
c2_before=$(snap "$c2" repo)
sed -i 's/^pkgrel=1/pkgrel=2/' "$W/root1/packaging/python-xkbregistry/PKGBUILD"
if ptyrun "$r1" "$W/stale1.log"; then no "real path: a package older than its PKGBUILD (pkgrel) is refused (it ran)"
elif grep -a -q 'python-xkbregistry: no built package has the version the PKGBUILD gives now (1-2); the newest built is 1-1: run scripts/build-package.sh python-xkbregistry' "$W/stale1.log"; then ok "real path: a package older than its PKGBUILD (pkgrel) is refused, naming it and both versions"
else no "real path: a stale package (log: $(tail -c 300 "$W/stale1.log"))"; fi
check "real path: the stale refusal left repo as it was" test "$(snap "$c2" repo)" = "$c2_before"
tgit root1 checkout -q -- packaging
# a package file built from an older commit than HEAD (one more commit: the seven are now out of date)
tgit root1 commit -q --allow-empty -m novo
if ptyrun "$r1" "$W/stale2.log"; then no "real path: a package built from an older commit is refused (it ran)"
elif grep -a -q "koema-comp: no built package has the version the PKGBUILD gives now (r<N>.$(git -C "$W/root1" rev-parse --short=7 HEAD)-<any release>)" "$W/stale2.log"; then ok "real path: a package built from an older commit is refused, naming it"
else no "real path: an old commit (log: $(tail -c 300 "$W/stale2.log"))"; fi
mkgit xdg2 root1
if ptyrun "$r1" "$W/stale3.log"; then ok "real path: the packages named after the new HEAD pass"; else no "real path: the packages named after the new HEAD pass"; tail -c 800 "$W/stale3.log"; fi

# --- --test-key in a root whose keyring files are not committed: the keyring generation block runs
mkroot root2
git -C "$W/root2" init -q
tgit root2 commit -q --allow-empty -m t
c3="$W/xdg3/koema"; mkdir -p "$c3/pacotes"; cp -a "$c2/pacotes/pkg" "$c3/pacotes/pkg"
rm -f "$c3"/pacotes/pkg/koemaos-keyring-*
mkgit xdg3 root2
if env XDG_CACHE_HOME="$W/xdg3" sh "$W/root2/scripts/build-repo.sh" --test-key < /dev/null > "$W/t3.log" 2>&1; then ok "--test-key built (keyring made from the test key, then packaged)"; else no "--test-key built"; tail -15 "$W/t3.log"; fi
check "--test-key: marked test" grep -qx "test --test-key" "$c3/repo/.kind"
check "--test-key: the keyring files were written in the tree" test -s "$W/root2/packaging/koemaos-keyring/koemaos.gpg"
check "--test-key: a clean container installs from it" install_test "$c3/repo" koemaos-aplicativos
# a keyring package that is not the files beside it: refused
if env XDG_CACHE_HOME="$W/xdg3" STUB_ADULTERA=1 sh "$W/root2/scripts/build-repo.sh" --test-key < /dev/null > "$W/t4.log" 2>&1; then no "a packaged keyring that differs from the files: refused"; elif grep -q 'is not the committed one' "$W/t4.log"; then ok "a packaged keyring that differs from the files: refused"; else no "a packaged keyring that differs (log: $(tail -3 "$W/t4.log"))"; fi
# the same on the --test-key path: a stale package is refused, and so is one from an older commit
sed -i 's/^pkgrel=1/pkgrel=2/' "$W/root2/packaging/python-pid/PKGBUILD"
if env XDG_CACHE_HOME="$W/xdg3" sh "$W/root2/scripts/build-repo.sh" --test-key < /dev/null > "$W/t5.log" 2>&1; then no "--test-key: a package older than its PKGBUILD is refused (it ran)"
elif grep -q 'python-pid: no built package has the version the PKGBUILD gives now (2-2); the newest built is 2-1: run scripts/build-package.sh python-pid' "$W/t5.log"; then ok "--test-key: a package older than its PKGBUILD is refused, naming it and both versions"
else no "--test-key: a stale package (log: $(tail -3 "$W/t5.log"))"; fi
sed -i 's/^pkgrel=2/pkgrel=1/' "$W/root2/packaging/python-pid/PKGBUILD"
tgit root2 commit -q --allow-empty -m novo
if env XDG_CACHE_HOME="$W/xdg3" sh "$W/root2/scripts/build-repo.sh" --test-key < /dev/null > "$W/t6.log" 2>&1; then no "--test-key: a package built from an older commit is refused (it ran)"
elif grep -q 'koema-comp: no built package has the version the PKGBUILD gives now' "$W/t6.log"; then ok "--test-key: a package built from an older commit is refused, naming it"
else no "--test-key: an old commit (log: $(tail -3 "$W/t6.log"))"; fi
mkgit xdg3 root2
if env XDG_CACHE_HOME="$W/xdg3" sh "$W/root2/scripts/build-repo.sh" --test-key < /dev/null > "$W/t7.log" 2>&1; then ok "--test-key: the matching versions pass"; else no "--test-key: the matching versions pass"; tail -5 "$W/t7.log"; fi

echo "== $pass_count ok, $fail_count failed"
[ "$fail_count" = 0 ]
