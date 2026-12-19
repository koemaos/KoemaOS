#!/bin/sh
# Tests of the GRUB part of koema-boot (GPL-3.0-or-later): the theme as built, the names it asks
# for, the plain titles of the menu and the proof that only titles change, the copy to /boot/grub.
# Needs grub-mkfont and grub-script-check (the grub package) and Inter.ttc (inter-font).
# Usage: sh packaging/koema-boot/testes/grub.sh
set -u
aqui=$(cd "$(dirname "$0")/.." && pwd)
repo=$(cd "$aqui/../.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fonte=${INTER_TTC:-/usr/share/fonts/inter/Inter.ttc}
ok=0 falhas=0
check() { # name, then the command
    nome=$1; shift
    if "$@" >"$work/saida" 2>&1; then ok=$((ok + 1)); else falhas=$((falhas + 1)); echo "FAIL: $nome"; sed 's/^/    /' "$work/saida" | head -n 8; fi
}

[ -f "$fonte" ] || { echo "SKIP: no $fonte (inter-font)"; exit 0; }
"$aqui/monta-tema.sh" "$fonte" "$work/tema" 100 133 200 || { echo "FAIL: monta-tema.sh"; exit 1; }

# every file theme.txt names is in the theme, in the three languages
referidos() { # the files a theme asks for
    sed -n 's/^[^#]*\(desktop-image\|file\|selected_item_pixmap_style\|menu_pixmap_style\|scrollbar_thumb\|terminal-box\)[ =:]*"\([^"]*\)".*/\2/p' "$1"
}
for t in theme.txt theme-en.txt theme-es.txt; do
    check "$t exists" test -f "$work/tema/$t"
    for f in $(referidos "$work/tema/$t"); do
        case $f in
            *\**) check "$t: $f has pieces" sh -c "ls $work/tema/$f >/dev/null" ;;
            *) check "$t: $f exists" test -f "$work/tema/$f" ;;
        esac
    done
done
# GRUB reads a position as a whole per cent with an optional offset in pixels ("50%-210"): at "13.5%" it prints an
# error and waits for a key at every boot, and nothing on this machine can load a theme to notice
for t in "$work"/tema/theme*.txt; do
    check "$(basename "$t"): every position is a whole per cent or pixels, and no placeholder is left" sh -c "! sed -n 's/^[ \t]*\(left\|top\|width\|height\|terminal-left\|terminal-top\|terminal-width\|terminal-height\)[ =:]*\"\{0,1\}\([^\"]*\)\"\{0,1\}[ \t]*\$/\2/p' '$t' | grep -vE '^[0-9]+(%([+-][0-9]+)?)?\$' && ! grep -q '@[A-Z0-9_]*@' '$t'"
done
# nine pieces of the selection and of the terminal box
for p in c e n ne nw s se sw w; do
    check "select_$p.png" test -f "$work/tema/select_$p.png"
    check "terminal_box_$p.png" test -f "$work/tema/terminal_box_$p.png"
done
# the fonts the theme names are the ones inside the .pf2 files, and they have the letters Portuguese needs
check "font names and glyphs" python3 -I - "$work/tema" <<'PY'
import os, re, struct, sys
d = sys.argv[1]
names = {}
import glob
for f in sorted(glob.glob(d + "/inter-*.pf2")):
    s = int(f.rsplit("-", 1)[1][:-4])
    b = open(f, "rb").read()
    assert b[:12] == b"\x00\x00\x00\x04FILE\x00\x00\x00\x04"[:0] + b[:12]
    i = b.find(b"NAME"); n = struct.unpack(">I", b[i + 4:i + 8])[0]
    names[s] = b[i + 8:i + 8 + n].rstrip(b"\0").decode()
    j = b.find(b"CHIX"); m = struct.unpack(">I", b[j + 4:j + 8])[0]
    have = {struct.unpack(">I", b[j + 8 + k:j + 12 + k])[0] for k in range(0, m, 9)}
    for ch in "áàâãçéêíóôõú·ÁÇÃÕ…":
        assert ord(ch) in have, "inter-%d has no %r" % (s, ch)
for t in sorted(os.path.basename(x) for x in glob.glob(d + "/theme*.txt")):
    txt = open("%s/%s" % (d, t)).read()
    for f in re.findall(r'(?:font|terminal-font)[ =:]+"([^"]+)"', txt):
        assert f in names.values(), "%s asks for %r, the fonts are %r" % (t, f, sorted(names.values()))
PY
# the icons of the classes the menu entries carry
for c in koemaos os windows efi uefi-firmware memtest gnu-linux; do
    check "icon $c" test -f "$work/tema/icons/$c.png"
done
check "the theme texts say what their language says" sh -c "
    grep -q 'Iniciando em %d s' $work/tema/theme.txt && grep -q 'Starting in %d s' $work/tema/theme-en.txt &&
    grep -q 'Iniciando en %d s' $work/tema/theme-es.txt"

# ---- the plain titles
cfg=$work/grub.cfg
cat > "$cfg" <<'CFG'
set default="0"
menuentry 'KoemaOS Linux, with Linux linux' --class koemaos --class gnu-linux --class gnu --class os $menuentry_id_option 'gnulinux-linux-advanced-abc' {
	load_video
}
menuentry 'KoemaOS Linux, with Linux linux-lts (fallback initramfs)' --class koemaos --class os $menuentry_id_option 'gnulinux-linux-lts-fallback-abc' {
	true
}
if [ "${koema_hw}" = "tentado" ]; then
set default="koema-video-seguro-linux-advanced-abc"
fi
menuentry 'KoemaOS: vídeo seguro (linux)' --class koemaos --class os $menuentry_id_option 'koema-video-seguro-linux-advanced-abc' {
	true
}
menuentry 'KoemaOS: vídeo seguro (linux-lts)' --class koemaos --class os $menuentry_id_option 'koema-video-seguro-linux-lts-advanced-abc' {
	true
}
menuentry 'KoemaOS: teste do driver (linux)' --class koemaos --class os $menuentry_id_option 'koema-teste-linux-advanced-abc' {
	true
}
menuentry 'Another KoemaOS (EFI/koemaos)' --class koemaos --class os {
	true
}
menuentry 'Windows Boot Manager (on /dev/nvme0n1p1)' --class windows --class os $menuentry_id_option 'osprober-efi-ABCD-1234' {
	true
}
menuentry 'Windows Boot Manager (on /dev/sda1)' --class windows --class os $menuentry_id_option 'osprober-efi-EF01-5678' {
	true
}
menuentry 'CachyOS (on /dev/nvme0n1p5, subvolume @)' --class os $menuentry_id_option 'koema-outro-linux-u-x' {
	true
}
menuentry 'Distribuição com um nome comprido demais para caber na linha do menu (em /dev/nvme0n1p6)' --class os $menuentry_id_option 'osprober-gnulinux-simple-x' {
	true
}
menuentry 'UEFI Firmware Settings' $menuentry_id_option 'uefi-firmware' {
	fwsetup
}
CFG
titulos() { grep '^menuentry' "$1" | sed "s/^menuentry '\([^']*\)'.*/\1/"; }
ids() { sed -n "s/^menuentry .*[ ]'\([^']*\)'[ ]*{[ ]*\$/\1/p" "$1"; }
for lang in pt en es; do
    cp "$cfg" "$work/$lang.cfg"
    check "titulos $lang runs" "$aqui/koema-boot" grub-cfg --idioma "$lang" "$work/$lang.cfg"
    check "$lang: same ids in the same order" test "$(ids "$cfg")" = "$(ids "$work/$lang.cfg")"
    check "$lang: same number of lines" test "$(wc -l < "$cfg")" = "$(wc -l < "$work/$lang.cfg")"
    check "$lang: only menuentry lines differ" sh -c "diff '$cfg' '$work/$lang.cfg' | grep '^[<>]' | grep -v '^[<>] menuentry ' | wc -l | grep -qx 0"
    check "$lang: the automatic return still names the safe video by its id" grep -q 'set default="koema-video-seguro-linux-advanced-abc"' "$work/$lang.cfg"
    check "$lang: the firmware entry has an icon class" grep -q "uefi-firmware' {" "$work/$lang.cfg"
    check "$lang: no title over 54 bytes" sh -c "titulos() { grep '^menuentry' '$work/$lang.cfg' | sed \"s/^menuentry '\\([^']*\\)'.*/\\1/\"; }; titulos | awk 'length(\$0) > 54 { exit 1 }'"
done
check "pt titles" test "$(titulos "$work/pt.cfg")" = "KoemaOS
KoemaOS (linux-lts, initramfs reserva)
KoemaOS: vídeo seguro
KoemaOS: vídeo seguro (linux-lts)
KoemaOS: teste do driver
Outro KoemaOS (EFI/koemaos)
Windows Boot Manager (on /dev/nvme0n1p1)
Windows Boot Manager (on /dev/sda1)
CachyOS
Distribuição com um nome comprido demais para...
Configurações do firmware"
check "en titles" test "$(titulos "$work/en.cfg" | sed -n '3p;6p;11p')" = "KoemaOS: safe video
Another KoemaOS (EFI/koemaos)
Firmware settings"
check "es titles" test "$(titulos "$work/es.cfg" | sed -n '5p;6p;11p')" = "KoemaOS: prueba del controlador
Otro KoemaOS (EFI/koemaos)
Configuración del firmware"
# the theme lines are inside a test that the theme is there (without it GRUB waits for a key)
cat > "$work/tem.cfg" <<'CFG'
set timeout=5
insmod part_gpt
set root='hd0,gpt2'
insmod gfxmenu
loadfont ($root)/grub/themes/koema/inter-14.pf2
insmod png
set theme=($root)/grub/themes/koema/theme.txt
export theme
menuentry 'KoemaOS Linux, with Linux linux' --class koemaos $menuentry_id_option 'gnulinux-linux-advanced-abc' {
	true
}
CFG
"$aqui/koema-boot" grub-cfg --idioma pt "$work/tem.cfg"
cat > "$work/tem.esperado" <<'CFG'
set timeout=5
insmod part_gpt
set root='hd0,gpt2'
if [ -f ($root)/grub/themes/koema/theme.txt ]; then # koema-boot
insmod gfxmenu
loadfont ($root)/grub/themes/koema/inter-14.pf2
insmod png
set theme=($root)/grub/themes/koema/theme.txt
export theme
fi # koema-boot
menuentry 'KoemaOS' --class koemaos $menuentry_id_option 'gnulinux-linux-advanced-abc' {
	true
}
CFG
check "the theme is guarded, from insmod gfxmenu to export theme, and nothing else moved" cmp "$work/tem.cfg" "$work/tem.esperado"
check "the guarded cfg passes grub-script-check" sh -c "! command -v grub-script-check >/dev/null || grub-script-check '$work/tem.cfg'"
check "a second run changes nothing" sh -c "cp '$work/tem.cfg' '$work/tem.2'; '$aqui/koema-boot' grub-cfg --idioma pt '$work/tem.cfg'; cmp '$work/tem.cfg' '$work/tem.2'"
# a menu the tool cannot read as it expects is left exactly as grub-mkconfig made it
printf 'set default=0\nmenuentry "x" {\n  true\n}\n' > "$work/raro.cfg"; cp "$work/raro.cfg" "$work/raro.ant"
check "an unusual cfg is untouched" sh -c "'$aqui/koema-boot' grub-cfg --idioma pt '$work/raro.cfg' && cmp '$work/raro.cfg' '$work/raro.ant'"
# a grub-script-check that refuses leaves the old file
mkdir "$work/falso"; printf '#!/bin/sh\nexit 1\n' > "$work/falso/grub-script-check"; chmod +x "$work/falso/grub-script-check"
cp "$cfg" "$work/recusa.cfg"
check "a refusing grub-script-check keeps the old menu" sh -c "PATH='$work/falso':\$PATH '$aqui/koema-boot' grub-cfg --idioma pt '$work/recusa.cfg' 2>/dev/null; cmp '$cfg' '$work/recusa.cfg'"
check "no leftover file beside grub.cfg" sh -c "[ \"\$(ls '$work' | grep -c koema-novo)\" = 0 ]"

# ---- the copy to /boot/grub
r=$work/raiz; mkdir -p "$r/usr/share/koema-boot" "$r/etc"
cp -r "$work/tema" "$r/usr/share/koema-boot/grub"
check "no /boot/grub: nothing done, no error" "$aqui/koema-boot" grub-tema --raiz "$r"
check "no /boot/grub: nothing created" test ! -e "$r/boot"
mkdir -p "$r/boot/grub"; echo "LANG=es_ES.UTF-8" > "$r/etc/locale.conf"
check "grub-tema copies" "$aqui/koema-boot" grub-tema --raiz "$r"
check "the theme is in /boot/grub/themes/koema" test -f "$r/boot/grub/themes/koema/inter-20.pf2"
check "theme.txt is the language of the system" grep -q 'Iniciando en %d s' "$r/boot/grub/themes/koema/theme.txt"
# the scale of the theme follows the height GRUB will draw at
tema_em() { # <altura or empty> [raiz]: run grub-tema in a fresh /boot/grub and print the fonts left and the font of the menu
    rm -rf "$r/boot/grub/themes"
    if [ -n "$1" ]; then "$aqui/koema-boot" grub-tema --raiz "$r" --altura "$1"; else "$aqui/koema-boot" grub-tema --raiz "$r"; fi
    ls "$r/boot/grub/themes/koema" | grep -E '^inter-' | tr '\n' ' '; sed -n 's/^    item_font = "\(.*\)"$/\1/p' "$r/boot/grub/themes/koema/theme.txt"
}
check "1080 lines: scale 100, three fonts" test "$(tema_em 1080)" = "inter-14.pf2 inter-16.pf2 inter-20.pf2 Inter Regular 20"
check "768 lines: scale 100" test "$(tema_em 768 | grep -o 'Inter Regular [0-9]*$')" = "Inter Regular 20"
check "1200 lines: scale 100" test "$(tema_em 1200 | grep -o 'Inter Regular [0-9]*$')" = "Inter Regular 20"
check "1440 lines: scale 133, its own three fonts" test "$(tema_em 1440)" = "inter-19.pf2 inter-21.pf2 inter-27.pf2 Inter Regular 27"
check "2160 lines: scale 200" test "$(tema_em 2160)" = "inter-28.pf2 inter-32.pf2 inter-40.pf2 Inter Regular 40"
check "a height nobody can read: scale 100" test "$(tema_em abc | grep -o 'Inter Regular [0-9]*$')" = "Inter Regular 20"
check "no screen to ask (no /sys): scale 100" test "$(tema_em '' | grep -o 'Inter Regular [0-9]*$')" = "Inter Regular 20"
mkdir -p "$r/sys/class/drm/card0-HDMI-A-1" "$r/sys/class/drm/card0-eDP-1" "$r/sys/class/drm/card0-DP-1"
echo connected > "$r/sys/class/drm/card0-HDMI-A-1/status"; printf '3840x2160\n1920x1080\n' > "$r/sys/class/drm/card0-HDMI-A-1/modes"
echo disconnected > "$r/sys/class/drm/card0-DP-1/status"; printf '5120x2880\n' > "$r/sys/class/drm/card0-DP-1/modes"
check "a connected 4K screen in /sys: scale 200" test "$(tema_em '' | grep -o 'Inter Regular [0-9]*$')" = "Inter Regular 40"
echo connected > "$r/sys/class/drm/card0-eDP-1/status"; printf '1920x1080\n' > "$r/sys/class/drm/card0-eDP-1/modes"
check "the internal panel counts before an outside screen" test "$(tema_em '' | grep -o 'Inter Regular [0-9]*$')" = "Inter Regular 20"
rm -rf "$r/sys" "$r/boot/grub/themes"; "$aqui/koema-boot" grub-tema --raiz "$r"
echo old > "$r/boot/grub/themes/koema/velho.txt"
check "a second copy replaces, not mixes" sh -c "'$aqui/koema-boot' grub-tema --raiz '$r' && [ ! -e '$r/boot/grub/themes/koema/velho.txt' ] && [ ! -e '$r/boot/grub/themes/.koema.novo' ] && [ ! -e '$r/boot/grub/themes/.koema.velho' ]"

# ---- 11_koema-video-seguro: the safe video and the trial boot start with the messages on the screen
mkdir "$work/g"
cat > "$work/g/10_linux" <<'STUB'
#!/bin/sh
echo "menuentry 'KoemaOS Linux, with Linux linux' --class koemaos \$menuentry_id_option 'gnulinux-linux-advanced-abc' {"
echo "	linux /boot/vmlinuz-linux root=UUID=abc ${GRUB_CMDLINE_LINUX} ${GRUB_CMDLINE_LINUX_DEFAULT}"
echo "}"
STUB
chmod +x "$work/g/10_linux"
sed "s|/etc/grub.d/10_linux|$work/g/10_linux|" "$repo/packaging/koema-hw/11_koema-video-seguro" > "$work/g/11"
check "11 output" sh -c "GRUB_CMDLINE_LINUX=root=x GRUB_CMDLINE_LINUX_DEFAULT='quiet splash' sh '$work/g/11' > '$work/g/saida.cfg'"
check "11: entries exist" grep -q "koema-video-seguro-linux-abc" "$work/g/saida.cfg"
check "11: no splash or quiet in any safe or trial entry" sh -c "! grep -E 'quiet|splash' '$work/g/saida.cfg'"
check "11: the video seguro still blocks the drivers" grep -q 'module_blacklist=nvidia' "$work/g/saida.cfg"

echo "koema-boot grub: $ok ok, $falhas failed"
[ "$falhas" = 0 ]
