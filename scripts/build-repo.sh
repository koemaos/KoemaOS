#!/bin/sh
# Usage: scripts/build-repo.sh [--test-key]
# Builds the pacman repository koemaos in ${XDG_CACHE_HOME:-~/.cache}/koema/repo/x86_64/ from
# the packages koema-comp, koema-shell, koema-painel, koema-loja, koema-login, koema-lock, koema-hw, koema-boot, koema-onda, greetd-koema, koemaos,
# koemaos-aplicativos, anaconda-koema, anaconda-webui-koema, the ten python-* libraries of the installer and
# koemaos-keyring. The -debug packages are skipped. Every package and the database are signed
# (detached .sig, repo-add --sign). The public key is left beside it as koemaos.gpg (taken out of
# the koemaos-keyring package, so it is the one that ships). Nothing is published.
#
# What it builds and what it does not: it builds ONE package, koemaos-keyring (it runs
# scripts/build-package.sh for it; with the real key only when that version is not built yet, so a
# published file never changes under its name). All the others it only COLLECTS, already built in
# ${XDG_CACHE_HOME:-~/.cache}/koema/pacotes/pkg/: run scripts/build-package.sh <name> for each of
# them first, and again after any change to its PKGBUILD or (for the eight made from the project's
# own source: koema-comp, koema-shell, koema-painel, koema-loja, koema-login, koema-lock, koema-hw, koema-boot) after any new commit,
# because their version names the commit. For each name it takes a built file only if the version
# in its .PKGINFO is the one the PKGBUILD gives NOW (makepkg --printsrcinfo; for those eight, the
# short hash of HEAD alone, because makepkg resets their pkgrel to 1 when pkgver() changes it). If there is none it stops, naming the package, the version
# wanted and the newest one found. It never takes "the newest file" of a name that is out of date,
# with --test-key or without it. Those eight are made from the committed HEAD, not from the working
# tree: uncommitted changes are not in them.
# Needs docker and flock (util-linux) on this machine; gpg runs only in containers.
#
# The real key. The primary key (certify only) is kept offline; this machine holds only its signing
# SUBKEY, with a passphrase, in a gpg home of its own outside this repository: KOEMA_GNUPGHOME
# (mode 700 and yours; a folder inside the repository is refused; the mode check does not look at
# ACLs or at the folders above it). That folder must show `sec#` (the primary's secret part absent)
# and the primary whose fingerprint is written in packaging/koemaos-keyring/chave-de-assinatura:
# the COMMITTED file is the only source of the expected fingerprint on the real path (40 hex
# characters; empty or missing means there is no real key yet and the script stops). Whoever
# controls the environment of the person who runs this script controls KOEMA_GNUPGHOME, so keep
# that folder yours and do not run this script from an environment you do not trust. The keyring
# files beside it (koemaos.gpg, koemaos-trusted, koemaos-revoked) must be committed and clean,
# never made here. The script refuses the throwaway test key, and any other key, and says which
# fingerprint it expects.
# Everything gpg does runs in ONE container run (no network, no capabilities), as your user, with
# your terminal: gpg-agent and pinentry-curses ask for the passphrase there, once, and forget it
# when the container ends. The key folder is mounted read-only and copied into the container's
# memory (the gpg-agent socket lives there too); nothing of your own gpg or session is used. The
# passphrase is never an argument, a variable or a file. Without a terminal the real path stops.
#
# --test-key instead uses a throwaway key kept in ~/.cache/koema/repo-chave-teste/ (made on first
# use, no passphrase, kept so a VM that trusts it can take an update; rm -rf it to throw it away):
# only for the test in a VM; it writes the keyring files from that key into
# packaging/koemaos-keyring (and refuses to if git tracks them: build from a clean copy then).
#
# Every repository carries a marker, .kind, in its top folder: "real <fingerprint>" or
# "test <why>". A test build (--test-key, or any test hook) refuses to replace a repository marked
# real; a real build does not keep a test or unmarked repository as repo.anterior. scripts/build-iso.sh
# says which kind it uses and, with --release, takes only a real one.
#
# The build goes into repo.novo, beside repo/. It is signed, then checked in a clean Arch
# container whose pacman trusts only the shipped public key (pacman-key --verify of every
# signature, made by the signing key; every file pacman reads has its .sig; pacman -Sy and -Swdd
# with SigLevel Required). Only then are the folders renamed: repo.anterior is dropped, repo
# becomes repo.anterior (the previous repository, whole, to go back to), repo.novo becomes repo.
# One run at a time (a lock in the cache folder). A failed or killed run leaves repo as it was; a
# repo.novo left by a dead run is removed at the next start, and if the run died between the two
# renames (no repo) repo.anterior is put back first. To publish: send the files of repo/x86_64
# that the bucket lacks, then the .db and .sig files, and remove later what is in repo.anterior
# but not in repo: a client that has the old database still finds its files.
#
# Test hooks, only for scripts/testes/build-repo.sh: KOEMA_CHAVE_ESPERADA (the expected
# fingerprint), KOEMA_PACOTES_PRONTOS (a folder of built packages, koemaos-keyring among them,
# used instead of building them), KOEMA_PINENTRY_TESTE (a folder with an executable `pinentry`
# that stands for the person; mounted read-only), KOEMA_GANCHO_ANTES_DE_VERIFICAR (a command run
# on repo.novo after signing, before checking). They are honoured only when every user ID of every
# key in the key folder ends in .invalid> (a throwaway key); with any other key and a hook set the
# script refuses and names the hook. A run that uses one prints MODO DE TESTE and marks the
# repository as test. XDG_CACHE_HOME moves everything.
set -eu
# KOEMA_CPUSET (optional, e.g. 0-15 or 0,2,4) limits the cores of every container: it becomes --cpuset-cpus
case "${KOEMA_CPUSET:-}" in *[!0-9,-]*) echo "KOEMA_CPUSET must be a list of cores like 0-15 or 0,2,4" >&2; exit 2 ;; esac
cpuset=${KOEMA_CPUSET:+--cpuset-cpus=$KOEMA_CPUSET}

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
cache="${XDG_CACHE_HOME:-$HOME/.cache}/koema"
out="$cache/repo"
novo="$cache/repo.novo"
anterior="$cache/repo.anterior"
descartar="$cache/repo.descartar"
image=koema-pacote:arch
keyring="$repo_root/packaging/koemaos-keyring"
uid="$(id -u):$(id -g)"
teste_uid='KoemaOS chave de teste <teste@koema.invalid>'
cname="koema-build-repo-$$"

die() { echo "$*" >&2; exit 2; }
# a path that goes into docker -v must not hold the characters of its syntax
safe() { case "$2" in *:* | *,*) die "$1 must not contain : or , ($2)" ;; esac; }
kind_of() { head -n 1 "$1/.kind" 2>/dev/null || true; }

test_key=
case "${1:-}" in
    '') ;;
    --test-key) test_key=1 ;;
    *) die "usage: build-repo.sh [--test-key]" ;;
esac
safe "the cache folder" "$cache"
mkdir -p "$cache"
# one run at a time: two would undo each other's renames
exec 9> "$cache/.build-repo.lock"
flock -n 9 || die "another build-repo.sh is running (lock $cache/.build-repo.lock)"

hooks=
for h in KOEMA_CHAVE_ESPERADA KOEMA_PACOTES_PRONTOS KOEMA_GANCHO_ANTES_DE_VERIFICAR KOEMA_PINENTRY_TESTE; do
    eval "v=\${$h:-}"
    [ -z "$v" ] || hooks="$hooks $h"
done
hooks=${hooks# }
# the hooks that name a folder: it must exist, and not hold the docker -v syntax
for h in KOEMA_PACOTES_PRONTOS KOEMA_PINENTRY_TESTE; do
    eval "v=\${$h:-}"
    [ -z "$v" ] || { safe "$h" "$v"; [ -d "$v" ] || die "$h is not a folder"; }
done

# runs a script in a container with a copy of the gpg home $1 (the folder itself is read-only)
gpg_box() {
    docker run --rm $cpuset --network none --cap-drop ALL --security-opt no-new-privileges --ulimit core=0 \
        --user "$uid" --tmpfs /tmp:mode=1777,size=16m,noexec,nosuid -e HOME=/tmp -e GNUPGHOME=/tmp/gh \
        -v "$1:/gnupg-src:ro" "$image" sh -ec '
            mkdir -m 700 /tmp/gh
            cp -a /gnupg-src/private-keys-v1.d /gnupg-src/pubring.kbx /tmp/gh/
            '"$2"
}
list_keys='gpg --batch --with-colons --list-secret-keys'
list_pub='gpg --batch --with-colons --list-keys'

teste_dir="$cache/repo-chave-teste"
tracked_keyring=
for f in koemaos.gpg koemaos-trusted koemaos-revoked; do
    if git -C "$repo_root" ls-files --error-unmatch "packaging/koemaos-keyring/$f" >/dev/null 2>&1; then tracked_keyring=1; fi
done

if [ -n "$test_key" ]; then
    [ -z "$tracked_keyring" ] || die "git tracks the keyring files of packaging/koemaos-keyring: a test build would overwrite them; build from a clean copy of the repository without them"
    gnupghome=$teste_dir
    if [ ! -d "$gnupghome" ]; then
        mkdir -m 700 "$gnupghome"
        docker run --rm $cpuset --network none --cap-drop ALL --security-opt no-new-privileges \
            --user "$uid" -e GNUPGHOME=/gnupg -v "$gnupghome:/gnupg" \
            "$image" gpg --batch --quiet --passphrase '' \
            --quick-gen-key "$teste_uid" ed25519 sign never
    fi
else
    # the expected fingerprint: the committed file (a test hook may replace it, below)
    expected=$(grep -v '^#' "$keyring/chave-de-assinatura" 2>/dev/null | tr -d ' \t\r\n' || true)
    if [ -z "$expected" ] && [ -z "${KOEMA_CHAVE_ESPERADA:-}" ]; then
        echo "the real signing key does not exist yet: packaging/koemaos-keyring/chave-de-assinatura holds no fingerprint" >&2
        die "(for a test in a VM use --test-key)"
    fi
    gnupghome=${KOEMA_GNUPGHOME:?set KOEMA_GNUPGHOME to the gpg home with the signing subkey, or use --test-key}
    [ -d "$gnupghome" ] || die "KOEMA_GNUPGHOME is not a folder"
    gnupghome=$(cd "$gnupghome" && pwd -P)
    safe KOEMA_GNUPGHOME "$gnupghome"
    # the private key never lives inside the code's repository
    case "$gnupghome/" in
        "$repo_root"/*) die "KOEMA_GNUPGHOME is inside the repository" ;;
    esac
    [ -O "$gnupghome" ] && [ "$(stat -c %a "$gnupghome")" = 700 ] \
        || die "KOEMA_GNUPGHOME must be yours and mode 700 (chmod 700)"
fi

# the keys of the folder (a failing container must stop the script, not give an empty list)
listing=$(gpg_box "$gnupghome" "$list_keys") || die "could not list the secret keys of $gnupghome"
publisting=$(gpg_box "$gnupghome" "$list_pub") || die "could not list the keys of $gnupghome"
[ -n "$listing" ] || die "no secret key in $gnupghome"
# a throwaway key: every user ID of every key ends in .invalid>
if printf '%s\n%s\n' "$listing" "$publisting" | awk -F: '$1=="uid" {n++; if ($10 !~ /\.invalid>$/) bad=1} END {exit !(n>0 && !bad)}'; then
    throwaway=1
else
    throwaway=
fi
if [ -n "$hooks" ] && [ -z "$throwaway" ]; then
    die "$hooks: a test hook is set, but the keys of $gnupghome are not throwaway keys (every user ID must end in .invalid>): refused"
fi
if [ -n "$hooks" ]; then echo "MODO DE TESTE: $hooks (throwaway key; the repository will be marked test)"; fi

if [ -n "$test_key" ]; then
    key=$(printf '%s\n' "$listing" | awk -F: '$1=="fpr" {print $10; exit}')
    [ -n "$key" ] || die "no key in $gnupghome"
    signer=$key
    spec=$key
    kind="test --test-key"
else
    [ -z "${KOEMA_CHAVE_ESPERADA:-}" ] || expected=${KOEMA_CHAVE_ESPERADA}
    expected=$(printf %s "$expected" | tr a-f A-F)
    case "$expected" in
        *[!0-9A-F]* | '') die "the expected fingerprint must be 40 hex characters (packaging/koemaos-keyring/chave-de-assinatura)" ;;
    esac
    [ "${#expected}" = 40 ] || die "the expected fingerprint must be 40 hex characters (packaging/koemaos-keyring/chave-de-assinatura)"
    # never the throwaway test key (by fingerprint, or by its user ID)
    if [ -d "$teste_dir" ]; then
        tlist=$(gpg_box "$teste_dir" "$list_keys") || die "could not list the test key"
        tfprs=$(printf '%s\n' "$tlist" | awk -F: '$1=="fpr" {print $10}')
        for f in $(printf '%s\n' "$listing" | awk -F: '$1=="fpr" {print $10}'); do
            case "$tfprs" in *"$f"*) die "KOEMA_GNUPGHOME holds the throwaway test key: refused" ;; esac
        done
    fi
    if printf '%s\n' "$listing" | awk -F: -v u="$teste_uid" '$1=="uid" && $10==u {f=1} END {exit !f}'; then
        die "KOEMA_GNUPGHOME holds a key of the test key's user ID: refused"
    fi
    key=$(printf '%s\n' "$listing" | awk -F: '$1=="sec" {s=1; next} s && $1=="fpr" {print $10; exit}')
    if [ "$(printf '%s\n' "$listing" | grep -c '^sec:')" != 1 ] || [ "$key" != "$expected" ]; then
        die "KOEMA_GNUPGHOME does not hold the expected key: expected primary $expected, found ${key:-none}"
    fi
    if [ "$(printf '%s\n' "$listing" | awk -F: '$1=="sec" {print $15; exit}')" != '#' ]; then
        die "the primary key's secret part is on this machine: it must stay offline (sec#)"
    fi
    # the primary only certifies (lowercase letters are the key's own use; the emergency key, certify+sign, is not here)
    prim=$(printf '%s\n' "$listing" | awk -F: '$1=="sec" {print $2 ":" $12; exit}')
    case "${prim%%:*}" in e | r | d | i) die "the primary key is expired, revoked or invalid" ;; esac
    [ "$(printf %s "${prim#*:}" | tr -d 'A-Z')" = c ] || die "the primary key must be certify-only (found ${prim#*:})"
    signers=$(printf '%s\n' "$listing" | awk -F: '
        $1=="ssb" {ok = ($2!="e" && $2!="r" && $2!="d" && $2!="i" && $12 ~ /s/ && $12 !~ /c/ && $15!="#"); next}
        $1=="fpr" && ok {print $10; ok=0}')
    [ -n "$signers" ] || die "no valid secret signing subkey in KOEMA_GNUPGHOME"
    [ "$(printf '%s\n' "$signers" | wc -l)" = 1 ] || die "more than one valid signing subkey in KOEMA_GNUPGHOME: expire or revoke the old one"
    signer=$signers
    spec="$signer!"
    if [ -n "$hooks" ]; then kind="test hooks: $hooks"; else kind="real $key"; fi
fi
case "$kind" in real*) is_real=1 ;; *) is_real= ;; esac

if [ -z "$is_real" ]; then
    # a test build never replaces a real repository
    for d in "$out" "$anterior"; do
        case "$(kind_of "$d")" in real*) die "$d is marked real: a test build will not replace it. Move it away by hand first (mv \"$d\" \"$d.real\")" ;; esac
    done
else
    for f in koemaos.gpg koemaos-trusted koemaos-revoked; do
        [ -f "$keyring/$f" ] || die "packaging/koemaos-keyring/$f is missing: the public keys must be committed there"
    done
    # the keyring that ships is the committed one
    for f in koemaos.gpg koemaos-trusted koemaos-revoked chave-de-assinatura; do
        git -C "$repo_root" ls-files --error-unmatch "packaging/koemaos-keyring/$f" >/dev/null 2>&1 \
            || die "packaging/koemaos-keyring/$f is not committed"
    done
    [ -z "$(git -C "$repo_root" status --porcelain -- packaging/koemaos-keyring)" ] \
        || die "packaging/koemaos-keyring has uncommitted changes: commit them first"
    # no terminal, no passphrase prompt
    [ -t 0 ] || die "the passphrase is asked on the terminal: run this from one"
fi

# leftovers of a dead run: put the previous repository back if the run died between the renames
if [ ! -d "$out" ]; then
    if [ -d "$anterior" ]; then mv -T "$anterior" "$out"; echo "repo was missing: repo.anterior put back"
    elif [ -d "$descartar/atual" ]; then mv -T "$descartar/atual" "$out"; echo "repo was missing: the previous one put back"; fi
fi
if [ -e "$novo" ] || [ -e "$descartar" ]; then echo "removing the leftovers of a dead run"; fi
rm -rf "$novo" "$descartar"
cleanup() { docker kill "$cname" >/dev/null 2>&1 || true; rm -rf "$novo"; }
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
mkdir -p "$novo/x86_64"
printf '%s\n' "$kind" > "$novo/.kind"

if [ -n "${KOEMA_PACOTES_PRONTOS:-}" ]; then
    cp "$KOEMA_PACOTES_PRONTOS"/*.pkg.tar.zst "$novo/x86_64/"
    rm -f "$novo"/x86_64/*-debug-*
else
    if [ -n "$test_key" ]; then
        # the keyring package: the public key, its trust line, no revoked key
        docker run --rm $cpuset --network none --cap-drop ALL --security-opt no-new-privileges \
            --user "$uid" --tmpfs /tmp:mode=1777,size=16m,noexec,nosuid -e HOME=/tmp -e GNUPGHOME=/tmp/gh -e KEY="$key" \
            -v "$gnupghome:/gnupg-src:ro" -v "$keyring:/keyring" "$image" sh -ec '
            mkdir -m 700 /tmp/gh
            cp -a /gnupg-src/private-keys-v1.d /gnupg-src/pubring.kbx /tmp/gh/
            gpg --batch --armor --export "$KEY" > /keyring/koemaos.gpg
            echo "$KEY:4:" > /keyring/koemaos-trusted
            : > /keyring/koemaos-revoked'
    fi
    # on the real path the keyring package is built once per version: a rebuild gives other bytes
    # under the same file name, and a published file never changes under its name (a client with
    # the previous database, a cache). The check below still refuses one whose files are not the
    # committed ones: then raise pkgrel in packaging/koemaos-keyring/PKGBUILD.
    kver=$(sed -n 's/^pkgver=//p' "$keyring/PKGBUILD")-$(sed -n 's/^pkgrel=//p' "$keyring/PKGBUILD")
    if [ -n "$is_real" ] && [ -f "$cache/pacotes/pkg/koemaos-keyring-$kver-any.pkg.tar.zst" ]; then
        echo "koemaos-keyring $kver: already built, kept as it is"
    else
        sh "$repo_root/scripts/build-package.sh" koemaos-keyring
    fi
    # for each name: a built file whose .PKGINFO says that name AND the version the PKGBUILD gives
    # now (a build could leave another package under a name that sorts first, or an old version)
    safe "the packages folder" "$cache/pacotes/pkg"
    names="koema-comp koema-shell koema-painel koema-loja koema-login koema-lock koema-hw koema-boot koema-onda greetd-koema koemaos koemaos-aplicativos koemaos-keyring anaconda-koema anaconda-webui-koema
        python-blivet python-crypt-r python-iso639 python-langtable python-meh python-pid
        python-productmd python-requests-ftp python-simpleline python-xkbregistry"
    head=$(git -C "$repo_root" rev-parse --short=7 HEAD 2>/dev/null) || die "no commit in $repo_root: the packages made from the project's source are named after HEAD"
    chosen=$(docker run --rm $cpuset --network none --cap-drop ALL --security-opt no-new-privileges --user "$uid" \
        --tmpfs /tmp:mode=1777 -e HOME=/tmp -e BUILDDIR=/tmp -e SRCDEST=/tmp -e PKGDEST=/tmp -e HEAD="$head" \
        -e NAMES="$names" -v "$cache/pacotes/pkg:/pkg:ro" -v "$repo_root/packaging:/pk:ro" "$image" sh -ec '
        for name in $NAMES; do
            info=$(cd /pk/"$name" && makepkg --printsrcinfo | sed "/^pkgname/q")
            get() { printf "%s\n" "$info" | sed -n "s/^[[:space:]]*$1 = //p" | head -n 1; }
            [ -n "$(get pkgver)" ] || { echo "$name: makepkg --printsrcinfo gave no version" >&2; exit 1; }
            rel=$(get pkgrel); want=$(get pkgver)-$rel
            [ -z "$(get epoch)" ] || want=$(get epoch):$want
            pat=$want
            # a package made from the project source has a pkgver() that names the commit
            # makepkg sets pkgrel back to 1 whenever pkgver() changes the version, so the file never carries
            # the PKGBUILD pkgrel: the commit alone decides, any release number counts
            if grep -q "^pkgver()" /pk/"$name"/PKGBUILD; then want="r<N>.$HEAD-<any release>"; pat="*.$HEAD*-*"; fi
            chosen=; n=0; newest=
            for f in $(ls -t /pkg/"$name"-[0-9r]*.pkg.tar.zst 2>/dev/null | grep -v -- -debug-); do
                info=$(bsdtar -xOf "$f" .PKGINFO)
                p=$(printf "%s\n" "$info" | awk -F " = " "\$1==\"pkgname\" {print \$2}")
                v=$(printf "%s\n" "$info" | awk -F " = " "\$1==\"pkgver\" {print \$2}")
                if [ "$p" != "$name" ]; then echo "skipped $f: its pkgname is $p" >&2; continue; fi
                [ -n "$newest" ] || newest=$v
                case "$v" in $pat) n=$((n + 1)); [ -n "$chosen" ] || chosen=$f ;; esac
            done
            [ -n "$chosen" ] || { echo "$name: no built package has the version the PKGBUILD gives now ($want); the newest built is ${newest:-none}: run scripts/build-package.sh $name" >&2; exit 1; }
            [ "$n" = 1 ] || echo "note: $n candidates for $name, taking the newest by modification time: $(basename "$chosen")" >&2
            echo "OK $(basename "$chosen")"
        done') || die "could not choose the packages"
    for f in $(printf '%s\n' "$chosen" | sed -n 's/^OK //p'); do
        echo "package $f"
        cp "$cache/pacotes/pkg/$f" "$novo/x86_64/"
    done
fi

# one container run signs everything: the passphrase is asked once (pinentry-curses on the terminal)
tty_flag=-i; [ ! -t 0 ] || tty_flag=-it
pinentry=/usr/bin/pinentry-curses
set -- docker run --rm $cpuset --name "$cname" $tty_flag --network none --cap-drop ALL --security-opt no-new-privileges \
    --ulimit core=0 --user "$uid" --tmpfs /tmp:mode=1777,size=16m,noexec,nosuid -e HOME=/tmp -e GNUPGHOME=/tmp/gh \
    -e SPEC="$spec" -e TERM="${TERM:-xterm}" -v "$gnupghome:/gnupg-src:ro" -v "$novo:/repo"
if [ -n "${KOEMA_PINENTRY_TESTE:-}" ]; then
    pinentry=/pinentry-teste/pinentry
    set -- "$@" -v "$KOEMA_PINENTRY_TESTE:/pinentry-teste:ro"
fi
"$@" -e PINENTRY="$pinentry" "$image" sh -ec '
        umask 077
        mkdir -m 700 /tmp/gh
        cp -a /gnupg-src/private-keys-v1.d /gnupg-src/pubring.kbx /tmp/gh/
        printf "default-cache-ttl 7200\nmax-cache-ttl 7200\npinentry-program %s\n" "$PINENTRY" > /tmp/gh/gpg-agent.conf
        GPG_TTY=$(tty 2>/dev/null) || GPG_TTY=
        export GPG_TTY
        infocmp "$TERM" >/dev/null 2>&1 || export TERM=xterm-256color
        cd /repo/x86_64
        bsdtar -xOf koemaos-keyring-*.pkg.tar.zst usr/share/pacman/keyrings/koemaos.gpg > /repo/koemaos.gpg
        for pkg in *.pkg.tar.zst; do
            gpg --batch --yes --local-user "$SPEC" --detach-sign --no-armor "$pkg"
        done
        GPGKEY="$SPEC" repo-add --sign --key "$SPEC" koemaos.db.tar.gz *.pkg.tar.zst
        # umask 077 is for the key folder; what is published is read by others (a web server, the download user of pacman)
        chmod 644 ./*.sig /repo/koemaos.gpg
        gpgconf --kill gpg-agent'

[ -z "${KOEMA_GANCHO_ANTES_DE_VERIFICAR:-}" ] || sh -c "$KOEMA_GANCHO_ANTES_DE_VERIFICAR" sh "$novo"

# the check: a clean Arch container that trusts only the shipped public key, as a client would
# (on the real path the packaged keyring must also be the committed files, byte for byte)
set -- docker run --rm $cpuset --network none -e PRIMARY="$key" -e SIGNER="$signer" -v "$novo:/repo:ro"
if [ -z "${KOEMA_PACOTES_PRONTOS:-}" ]; then set -- "$@" -v "$keyring:/kr:ro"; fi
"$@" archlinux:base sh -ec '
    pacman-key --init >/dev/null 2>&1
    bsdtar -C / -xf /repo/x86_64/koemaos-keyring-*.pkg.tar.zst usr/share/pacman/keyrings
    k=/usr/share/pacman/keyrings
    [ "$(sha256sum < /repo/koemaos.gpg)" = "$(sha256sum < $k/koemaos.gpg)" ]
    if [ -d /kr ]; then
        for f in koemaos.gpg koemaos-trusted koemaos-revoked; do
            [ "$(sha256sum < /kr/$f)" = "$(sha256sum < $k/$f)" ] || { echo "the packaged $f is not the committed one (raise pkgrel of koemaos-keyring if the files changed)" >&2; exit 1; }
        done
    fi
    gpg --show-keys --with-colons /repo/koemaos.gpg | grep -q "^fpr:::::::::$PRIMARY:"
    grep -q "^$PRIMARY:4:" $k/koemaos-trusted
    pacman-key --populate koemaos >/dev/null 2>&1
    # every file pacman reads has its signature, and the database lists every package
    cd /repo/x86_64
    for f in *.pkg.tar.zst koemaos.db.tar.gz koemaos.files.tar.gz; do
        [ -f "$f.sig" ] || { echo "no signature for $f" >&2; exit 1; }
    done
    for f in koemaos.db koemaos.db.sig koemaos.files koemaos.files.sig; do
        [ -e "$f" ] || { echo "missing $f" >&2; exit 1; }
    done
    cd /
    for sig in /repo/x86_64/*.sig; do
        pacman-key --verify "$sig" >/dev/null 2>&1 || { echo "signature does not verify: $sig" >&2; exit 1; }
        # made by the signing key, whose primary is the shipped one
        gpg --homedir /etc/pacman.d/gnupg --status-fd 1 --verify "$sig" 2>/dev/null \
            | awk -v s="$SIGNER" -v p="$PRIMARY" "/VALIDSIG/ {ok = (\$3==s && \$NF==p)} END {exit !ok}" \
            || { echo "not signed by the expected key: $sig" >&2; exit 1; }
    done
    mkdir /tmp/cache
    printf "[options]\nSigLevel = Required DatabaseRequired\n[koemaos]\nServer = file:///repo/x86_64\n" > /tmp/pacman.conf
    pacman --config /tmp/pacman.conf -Sy
    names=$(pacman --config /tmp/pacman.conf -Sl koemaos | awk "{print \$2}")
    [ "$(echo $names | wc -w)" = "$(ls /repo/x86_64/*.pkg.tar.zst | wc -l)" ] || { echo "the database does not list every package" >&2; exit 1; }
    pacman --config /tmp/pacman.conf -Si koemaos-keyring >/dev/null
    pacman --config /tmp/pacman.conf --cachedir /tmp/cache -Swdd --noconfirm $names >/dev/null
    echo "verified: $(echo $names | wc -w) packages and the database"'

# the swap (a signal here is ignored: the renames are short, and a run that dies between them is mended at the next start)
trap - EXIT
trap '' INT TERM HUP
rm -rf "$descartar"
mkdir "$descartar"
[ ! -d "$anterior" ] || mv -T "$anterior" "$descartar/anterior"
if [ -d "$out" ]; then
    if [ -n "$is_real" ] && [ "$(kind_of "$out" | cut -c1-4)" != real ]; then
        echo "the previous repository is a test or unmarked one: not kept as repo.anterior"
        mv -T "$out" "$descartar/atual"
    else
        mv -T "$out" "$anterior"
    fi
fi
mv -T "$novo" "$out"
rm -rf "$descartar"
echo "== $out/x86_64 ($kind)"; ls -1 "$out/x86_64"
echo "== key $key (signed by ${signer})"
