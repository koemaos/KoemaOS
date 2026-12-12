#!/bin/sh
# Usage: scripts/check-iso-keyring.sh <image.iso>
# Exit 0 only if the pacman keyring inside the image (usr/share/pacman/keyrings/koemaos* in its
# root file system, which the installer copies to the disk) is byte for byte the committed one of
# packaging/koemaos-keyring/. An image built from a test repository carries the test key and is
# refused: build-iso.sh --release refuses only at build time, and a build without it gives a file
# of the same name. Whatever hands an image out runs this first. Needs 7z (reads the ISO and the
# squashfs without root); the root file system is unpacked for a moment under the Koema cache.
set -eu

iso=${1:?usage: scripts/check-iso-keyring.sh <image.iso>}
[ -f "$iso" ] || { echo "$iso: no such file" >&2; exit 2; }
command -v 7z >/dev/null || { echo "7z is needed to read the image" >&2; exit 2; }
repo_root=$(cd "$(dirname "$0")/.." && pwd)
keyring=$repo_root/packaging/koemaos-keyring
files="koemaos.gpg koemaos-trusted koemaos-revoked"
for f in $files; do
    git -C "$repo_root" ls-files --error-unmatch "packaging/koemaos-keyring/$f" >/dev/null 2>&1 \
        || { echo "packaging/koemaos-keyring/$f is not committed" >&2; exit 2; }
done
[ -z "$(git -C "$repo_root" status --porcelain -- packaging/koemaos-keyring)" ] \
    || { echo "packaging/koemaos-keyring has uncommitted changes" >&2; exit 2; }

cache="${XDG_CACHE_HOME:-$HOME/.cache}/koema/iso"
mkdir -p "$cache"
tmp=$(mktemp -d "$cache/check.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP
7z x -bso0 -bsp0 -o"$tmp" "$iso" arch/x86_64/airootfs.sfs \
    || { echo "$iso: no root file system (arch/x86_64/airootfs.sfs) in it" >&2; exit 1; }
7z x -bso0 -bsp0 -o"$tmp/root" "$tmp/arch/x86_64/airootfs.sfs" 'usr/share/pacman/keyrings/koemaos*' \
    || { echo "$iso: could not read its root file system" >&2; exit 1; }
for f in $files; do
    cmp -s "$tmp/root/usr/share/pacman/keyrings/$f" "$keyring/$f" \
        || { echo "$iso: REFUSED: its $f is not the committed one (an image of a test key, or of another keyring)" >&2; exit 1; }
done
# nothing else named koemaos* rides along
[ "$(ls "$tmp/root/usr/share/pacman/keyrings" | grep -c '^koemaos')" = 3 ] \
    || { echo "$iso: REFUSED: more koemaos* keyring files than the three committed" >&2; exit 1; }
echo "$iso: the keyring is the committed one (primary $(tr -d ' \n' < "$keyring/chave-de-assinatura"))"
