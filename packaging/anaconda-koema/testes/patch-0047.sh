#!/bin/sh
# Test (GPL-3.0-or-later): patch 0047 applies with no fuzz on the source with 0001..0046 on it.
# The source tarball is the one build-package.sh keeps: ANACONDA_TAR, or ${XDG_CACHE_HOME:-~/.cache}/koema/pacotes/srcdest/.
# Usage: sh packaging/anaconda-koema/testes/patch-0047.sh
set -eu
aqui=$(cd "$(dirname "$0")/.." && pwd)
tar=${ANACONDA_TAR:-${XDG_CACHE_HOME:-$HOME/.cache}/koema/pacotes/srcdest/anaconda-koema-45.30.tar.gz}
[ -f "$tar" ] || { echo "SKIP: no $tar"; exit 0; }
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
tar xzf "$tar" -C "$w"; cd "$w"/anaconda-*
for p in "$aqui"/00*.patch; do
    case $p in *0047*|*0048*) continue ;; esac
    patch -Np1 -s -i "$p" >/dev/null
done
patch -Np1 -F0 -s -i "$aqui"/0047-*.patch
patch -Np1 -F0 -s -i "$aqui"/0048-*.patch
grep -q 'GRUB_THEME=' pyanaconda/modules/storage/bootloader/grub2.py
grep -q '"koema-boot", \["grub-tema"\]' pyanaconda/modules/storage/bootloader/grub2.py
grep -q "quiet splash" pyanaconda/modules/storage/bootloader/grub2.py
echo "patches 0047 and 0048: apply with -F0"
