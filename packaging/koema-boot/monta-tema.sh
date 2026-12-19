#!/bin/sh
# monta-tema.sh <Inter.ttc> <out folder> [scale ...]: the GRUB theme as it goes in the package. The Inter
# fonts become .pf2 here (GRUB reads only its own font format). A scale is a percentage: 100 is what a 1080-line
# screen needs (the default, and the only one the boot image uses), 133 is for 1440 lines and 200 for 2160. Each scale
# adds its own fonts (inter-<size>.pf2) and its own theme-<language>-<scale>.txt; theme.txt, theme-en.txt and
# theme-es.txt are the ones of the FIRST scale given. The PKGBUILD and the tests (testes/grub.sh) run this
# same script. (GPL-3.0-or-later)
set -eu
font=$1 out=$2; shift 2
[ $# -gt 0 ] || set -- 100
aqui=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/icons"
cp "$aqui"/grub/*.png "$out/"
cp "$aqui"/grub/icons/*.png "$out/icons/"
px() { echo $(( ($1 * $2 + 50) / 100 )); } # a size in pixels at scale $2 (rounded)
primeira=$1
for e in "$@"; do
    # index 0 of Inter.ttc is "Inter Regular"; the name inside the .pf2 is what theme.txt asks for
    for s in 14 16 20; do
        t=$(px "$s" "$e"); [ -f "$out/inter-$t.pf2" ] || grub-mkfont -i 0 -s "$t" -o "$out/inter-$t.pf2" "$font" 2>/dev/null
    done
    while IFS='|' read -r lang timeout help; do
        sed -e "s|@TIMEOUT@|$timeout|" -e "s|@HELP@|$help|" \
            -e "s|@F14@|$(px 14 "$e")|" -e "s|@F16@|$(px 16 "$e")|" -e "s|@F20@|$(px 20 "$e")|" \
            -e "s|@LOGO_L@|$(px 210 "$e")|" -e "s|@LOGO_W@|$(px 420 "$e")|" -e "s|@LOGO_H@|$(px 114 "$e")|" \
            -e "s|@MENU_L@|$(px 384 "$e")|" -e "s|@MENU_W@|$(px 768 "$e")|" \
            -e "s|@ITEM_H@|$(px 52 "$e")|" -e "s|@ITEM_P@|$(px 18 "$e")|" -e "s|@ITEM_S@|$(px 8 "$e")|" \
            -e "s|@ICON@|$(px 32 "$e")|" -e "s|@SCROLL@|$(px 6 "$e")|" -e "s|@SCROLL_P@|$(px 4 "$e")|" \
            "$aqui/grub/tema.txt.in" > "$out/theme-$lang-$e.txt"
        if [ "$e" = "$primeira" ]; then
            arq=theme-$lang.txt; [ "$lang" = pt ] && arq=theme.txt
            cp "$out/theme-$lang-$e.txt" "$out/$arq"
        fi
    done < "$aqui/grub/textos.txt"
done
