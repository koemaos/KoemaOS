#!/bin/sh
# Usage: scripts/entregar-iso.sh <path to koemaos-YYYY.MM.DD-x86_64.iso>
# Prepares an image to be given out. It sends nothing anywhere: it writes, beside the image,
#   <image>.sha256   the sha256sum line, with the bare file name (sha256sum -c works beside the download)
#   <image>.sig      a detached signature made by the signing subkey of the package repository
# and then verifies that signature with only the committed public keys.
#
# The image is always named by whoever runs this (never "the newest file"), and it is refused,
# by what is inside it and not by its name alone, when:
#   - its name or its volume label is not KoemaOS's (koemaos-YYYY.MM.DD-x86_64.iso, KOEMAOS_...),
#     or its os-release does not say KoemaOS (the old name);
#   - its pacman keyring is not the committed one (scripts/check-iso-keyring.sh: a test key);
#   - it carries the Brave package (not redistributed);
#   - it is a --serial image (root autologin on the serial port; only for tests in a VM).
#
# The key: the rules of scripts/build-repo.sh's real path. KOEMA_GNUPGHOME is the folder with only
# the signing subkey (yours, mode 700, outside this repository); it must show `sec#` and the primary
# whose fingerprint is committed in packaging/koemaos-keyring/chave-de-assinatura, and exactly one
# valid signing subkey. gpg runs only in containers without network; the passphrase is asked on
# your terminal (pinentry-curses) and forgotten when the container ends.
# Needs docker and 7z. The test: scripts/testes/entregar-iso.sh.
set -eu

die() { echo "$*" >&2; exit 2; }
refuse() { echo "$iso: REFUSED: $*" >&2; exit 1; }

iso=${1:?usage: scripts/entregar-iso.sh <path to koemaos-YYYY.MM.DD-x86_64.iso>}
[ -f "$iso" ] || die "$iso: no such file"
command -v 7z >/dev/null || die "7z is needed to read the image"
repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
keyring=$repo_root/packaging/koemaos-keyring
image=koema-pacote:arch
uid="$(id -u):$(id -g)"
dir=$(cd "$(dirname "$iso")" && pwd -P)
name=$(basename "$iso")
case "$dir$name" in *:* | *,*) die "the path of the image must not contain : or ," ;; esac

# --- what the image is
echo "$name" | grep -Eq '^koemaos-[0-9]{4}\.[0-9]{2}\.[0-9]{2}-x86_64\.iso$' \
    || refuse "its name is not koemaos-YYYY.MM.DD-x86_64.iso (an old name, or a --serial image)"
label=$(dd if="$iso" bs=1 skip=32808 count=32 2>/dev/null | tr -d ' \0')
case "$label" in KOEMAOS_*) ;; *) refuse "its volume label is \"$label\", not KOEMAOS_..." ;; esac
sh "$repo_root/scripts/check-iso-keyring.sh" "$iso" || exit $?

cache="${XDG_CACHE_HOME:-$HOME/.cache}/koema/iso"
mkdir -p "$cache"
tmp=$(mktemp -d "$cache/entrega.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP
7z x -bso0 -bsp0 -o"$tmp" "$iso" arch/x86_64/airootfs.sfs || refuse "no root file system in it"
7z x -bso0 -bsp0 -o"$tmp/root" "$tmp/arch/x86_64/airootfs.sfs" usr/lib/os-release \
    'var/lib/pacman/local/brave*' 'etc/systemd/system/serial-getty@ttyS0.service.d' \
    || refuse "could not read its root file system"
grep -qx 'ID=koemaos' "$tmp/root/usr/lib/os-release" 2>/dev/null \
    && grep -qx 'NAME="KoemaOS"' "$tmp/root/usr/lib/os-release" \
    || refuse "its os-release does not say KoemaOS (the old name)"
[ -z "$(ls "$tmp/root/var/lib/pacman/local" 2>/dev/null)" ] || refuse "it carries the Brave package"
[ ! -e "$tmp/root/etc/systemd/system/serial-getty@ttyS0.service.d" ] \
    || refuse "it is a --serial image (root autologin on the serial port)"
rm -rf "$tmp/arch" "$tmp/root"

# --- the key (as build-repo.sh's real path)
expected=$(grep -v '^#' "$keyring/chave-de-assinatura" 2>/dev/null | tr -d ' \t\r\n' | tr a-f A-F || true)
case "$expected" in *[!0-9A-F]* | '') die "packaging/koemaos-keyring/chave-de-assinatura holds no fingerprint" ;; esac
[ "${#expected}" = 40 ] || die "the expected fingerprint must be 40 hex characters"
gnupghome=${KOEMA_GNUPGHOME:?set KOEMA_GNUPGHOME to the gpg home with the signing subkey}
[ -d "$gnupghome" ] || die "KOEMA_GNUPGHOME is not a folder"
gnupghome=$(cd "$gnupghome" && pwd -P)
case "$gnupghome" in *:* | *,*) die "KOEMA_GNUPGHOME must not contain : or ," ;; esac
case "$gnupghome/" in "$repo_root"/*) die "KOEMA_GNUPGHOME is inside the repository" ;; esac
[ -O "$gnupghome" ] && [ "$(stat -c %a "$gnupghome")" = 700 ] || die "KOEMA_GNUPGHOME must be yours and mode 700 (chmod 700)"
listing=$(docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges --ulimit core=0 \
    --user "$uid" --tmpfs /tmp:mode=1777,size=16m,noexec,nosuid -e HOME=/tmp -e GNUPGHOME=/tmp/gh \
    -v "$gnupghome:/gnupg-src:ro" "$image" sh -ec '
        mkdir -m 700 /tmp/gh
        cp -a /gnupg-src/private-keys-v1.d /gnupg-src/pubring.kbx /tmp/gh/
        gpg --batch --with-colons --list-secret-keys') || die "could not list the secret keys of $gnupghome"
key=$(printf '%s\n' "$listing" | awk -F: '$1=="sec" {s=1; next} s && $1=="fpr" {print $10; exit}')
if [ "$(printf '%s\n' "$listing" | grep -c '^sec:')" != 1 ] || [ "$key" != "$expected" ]; then
    die "KOEMA_GNUPGHOME does not hold the expected key: expected primary $expected, found ${key:-none}"
fi
[ "$(printf '%s\n' "$listing" | awk -F: '$1=="sec" {print $15; exit}')" = '#' ] \
    || die "the primary key's secret part is on this machine: it must stay offline (sec#)"
prim=$(printf '%s\n' "$listing" | awk -F: '$1=="sec" {print $2 ":" $12; exit}')
case "${prim%%:*}" in e | r | d | i) die "the primary key is expired, revoked or invalid" ;; esac
[ "$(printf %s "${prim#*:}" | tr -d 'A-Z')" = c ] || die "the primary key must be certify-only (found ${prim#*:})"
signers=$(printf '%s\n' "$listing" | awk -F: '
    $1=="ssb" {ok = ($2!="e" && $2!="r" && $2!="d" && $2!="i" && $12 ~ /s/ && $12 !~ /c/ && $15!="#"); next}
    $1=="fpr" && ok {print $10; ok=0}')
[ -n "$signers" ] || die "no valid secret signing subkey in KOEMA_GNUPGHOME"
[ "$(printf '%s\n' "$signers" | wc -l)" = 1 ] || die "more than one valid signing subkey in KOEMA_GNUPGHOME"
signer=$signers

# --- the sum and the signature
(cd "$dir" && sha256sum "$name" > "$name.sha256.novo")
rm -f "$dir/$name.sig.novo"
trap 'rm -rf "$tmp" "$dir/$name.sha256.novo" "$dir/$name.sig.novo"' EXIT
tty_flag=-i; [ ! -t 0 ] || tty_flag=-it
docker run --rm $tty_flag --network none --cap-drop ALL --security-opt no-new-privileges --ulimit core=0 \
    --user "$uid" --tmpfs /tmp:mode=1777,size=16m,noexec,nosuid -e HOME=/tmp -e GNUPGHOME=/tmp/gh \
    -e SPEC="$signer!" -e NAME="$name" -e TERM="${TERM:-xterm}" \
    -v "$gnupghome:/gnupg-src:ro" -v "$dir:/out" "$image" sh -ec '
        umask 022
        mkdir -m 700 /tmp/gh
        cp -a /gnupg-src/private-keys-v1.d /gnupg-src/pubring.kbx /tmp/gh/
        printf "pinentry-program /usr/bin/pinentry-curses\n" > /tmp/gh/gpg-agent.conf
        GPG_TTY=$(tty 2>/dev/null) || GPG_TTY=
        export GPG_TTY
        infocmp "$TERM" >/dev/null 2>&1 || export TERM=xterm-256color
        gpg --batch --yes --local-user "$SPEC" --detach-sign --no-armor --output "/out/$NAME.sig.novo" "/out/$NAME"
        gpgconf --kill gpg-agent' || die "the image was not signed"

# the check: only the committed public keys, as someone who downloads the image has them
docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges --user "$uid" \
    --tmpfs /tmp:mode=1777,size=16m,noexec,nosuid -e HOME=/tmp -e GNUPGHOME=/tmp/gh \
    -e SIGNER="$signer" -e PRIMARY="$expected" -e NAME="$name" \
    -v "$keyring:/kr:ro" -v "$dir:/out:ro" "$image" sh -ec '
        mkdir -m 700 /tmp/gh
        gpg --batch --quiet --import /kr/koemaos.gpg
        gpg --batch --status-fd 1 --verify "/out/$NAME.sig.novo" "/out/$NAME" 2>/dev/null \
            | awk -v s="$SIGNER" -v p="$PRIMARY" "/VALIDSIG/ {ok = (\$3==s && \$NF==p)} END {exit !ok}"' \
    || die "the signature does not verify with the committed keys: nothing was kept"
(cd "$dir" && sha256sum --status -c "$name.sha256.novo") || die "the image changed while it was being signed"
mv -f "$dir/$name.sha256.novo" "$dir/$name.sha256"
mv -f "$dir/$name.sig.novo" "$dir/$name.sig"
echo "ready in $dir:"
echo "  $name"
echo "  $name.sha256   $(cut -c1-64 "$dir/$name.sha256")"
echo "  $name.sig      signed by subkey $signer of primary $expected"
