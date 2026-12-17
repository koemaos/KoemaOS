#!/bin/sh
# monta-tema.sh <Inter.ttc> <pasta de saída>: the GRUB theme as it goes in the package. The Inter
# fonts become .pf2 here (GRUB reads only its own font format), in the sizes theme.txt asks for.
# The PKGBUILD and the tests (testes/grub.sh) run this same script. (GPL-3.0-or-later)
set -eu
font=$1 out=$2
aqui=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/icons"
cp "$aqui"/grub/*.png "$out/"
cp "$aqui"/grub/icons/*.png "$out/icons/"
for s in 14 16 20; do
    # index 0 of Inter.ttc is "Inter Regular"; the name inside the .pf2 is what theme.txt asks for
    grub-mkfont -i 0 -s "$s" -o "$out/inter-$s.pf2" "$font" 2>/dev/null
done
while IFS='|' read -r lang timeout help; do
    arq=theme-$lang.txt; [ "$lang" = pt ] && arq=theme.txt
    sed -e "s|@TIMEOUT@|$timeout|" -e "s|@HELP@|$help|" "$aqui/grub/tema.txt.in" > "$out/$arq"
done < "$aqui/grub/textos.txt"
