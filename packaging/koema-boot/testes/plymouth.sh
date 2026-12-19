#!/bin/bash
# Tests of the boot animation part of koema-boot (GPL-3.0-or-later): the drop-in of the boot image puts
# `plymouth` after `systemd` in whatever HOOKS line it finds and nothing else, and every file the theme
# names is in the package folder. Usage: bash packaging/koema-boot/testes/plymouth.sh
set -u
aqui=$(cd "$(dirname "$0")/.." && pwd)
ok=0 falhas=0
check() { nome=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok + 1)); else falhas=$((falhas + 1)); echo "FAIL: $nome"; fi; }

hooks_com() { # hooks_com "<initial HOOKS>" [extra bash before]: prints the HOOKS after the drop-in
    bash -c "$2; HOOKS=($1); . '$aqui/55-koema-plymouth.conf'; echo \"\${HOOKS[*]}\""
}
check "plain Arch line: after systemd" test "$(hooks_com "base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck" :)" = "base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck"
check "encrypted line (50-koema-encrypt): before sd-encrypt" test "$(hooks_com "base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck" :)" = "base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck"
check "already there: once" test "$(hooks_com "base systemd plymouth autodetect" :)" = "base systemd plymouth autodetect"
check "no systemd hook (the live image, udev based): untouched" test "$(hooks_com "base udev microcode modconf kms memdisk archiso block filesystems keyboard" :)" = "base udev microcode modconf kms memdisk archiso block filesystems keyboard"
check "twice: the same as once" test "$(bash -c "HOOKS=(base systemd fsck); . '$aqui/55-koema-plymouth.conf'; . '$aqui/55-koema-plymouth.conf'; echo \"\${HOOKS[*]}\"")" = "base systemd plymouth fsck"
check "the drop-in leaves no variable behind" test -z "$(bash -c "HOOKS=(base systemd); . '$aqui/55-koema-plymouth.conf'; compgen -v | grep '^_koema'")"
check "MODULES of 60-koema-hw are not touched" test "$(bash -c "MODULES=(a b); HOOKS=(base systemd); . '$aqui/55-koema-plymouth.conf'; echo \"\${MODULES[*]}\"")" = "a b"

# the theme: monta-plymouth.sh makes one per language, and every file each names exists
t=$aqui/plymouth
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
check "monta-plymouth.sh" "$aqui/monta-plymouth.sh" "$w/temas"
check "the template names its three words" sh -c "grep -q '@SENHA@' '$t/koema.script.in' && grep -q '@RECUPERACAO@' '$t/koema.script.in' && grep -q '@ERRADA@' '$t/koema.script.in'"
for f in caixa.png ponto.png logo-2x.png; do check "$f" test -f "$t/$f"; done
for i in $(seq 1 60); do n=$(printf '%04d' "$i"); check "throbber-$n.png" test -f "$t/throbber-$n.png"; check "throbber-2x-$n.png" test -f "$t/throbber-2x-$n.png"; done
for l in koema koema-en koema-es; do
    check "$l: the .plymouth names its script" grep -q "^ScriptFile=/usr/share/plymouth/themes/$l/$l.script\$" "$w/temas/$l/$l.plymouth"
    check "$l: module is script, images are the ones of koema" sh -c "grep -q '^ModuleName=script\$' '$w/temas/$l/$l.plymouth' && grep -q '^ImageDir=/usr/share/plymouth/themes/koema\$' '$w/temas/$l/$l.plymouth'"
    check "$l: no placeholder is left in the script" sh -c "! grep -q '@[A-Z]*@' '$w/temas/$l/$l.script'"
    # every image the script loads by name exists in koema (the ring frames are built from a pattern, checked above)
    for f in $(sed -n 's/.*Image("\([^"]*\)").*/\1/p' "$w/temas/$l/$l.script"); do check "$l: the script's $f" test -f "$w/temas/koema/$f"; done
done
# the texts of the passphrase page follow the language
check "pt asks in Portuguese" grep -q 'Digite a senha do disco' "$w/temas/koema/koema.script"
check "pt tells a wrong one" grep -q 'Senha incorreta' "$w/temas/koema/koema.script"
check "en asks in English" grep -q '"Enter the disk password"' "$w/temas/koema-en/koema-en.script"
check "en tells a wrong one" grep -q 'Wrong password. Try again.' "$w/temas/koema-en/koema-en.script"
check "es asks in Spanish" grep -q 'Escribe la contraseña del disco' "$w/temas/koema-es/koema-es.script"
check "es tells a wrong one and the recovery one" sh -c "grep -q 'Contraseña incorrecta' '$w/temas/koema-es/koema-es.script' && grep -q 'recuperación del disco' '$w/temas/koema-es/koema-es.script'"
check "the scripts differ only in the words" sh -c "diff '$w/temas/koema/koema.script' '$w/temas/koema-en/koema-en.script' | grep '^[<>]' | grep -vc 'show_label' | grep -qx 0"
# the theme of the language of the system goes in plymouthd.conf (the installer's own environment is not it)
r=$w/raiz
for par in "pt_BR koema" "en_US koema-en" "es_ES koema-es" "de_DE koema-en"; do
    set -- $par
    rm -rf "$r"; mkdir -p "$r/etc" "$r/usr/share/plymouth/themes/$2"; touch "$r/usr/share/plymouth/themes/$2/$2.plymouth"
    echo "LANG=$1.UTF-8" > "$r/etc/locale.conf"
    check "plymouth-tema: $1 gets $2" sh -c "'$aqui/koema-boot' plymouth-tema --raiz '$r' && grep -qx 'Theme=$2' '$r/etc/plymouth/plymouthd.conf'"
done
printf '[Daemon]\nTheme=bgrt\nShowDelay=0\n' > "$r/etc/plymouth/plymouthd.conf"
check "an existing Theme= is replaced and the rest stays" sh -c "'$aqui/koema-boot' plymouth-tema --raiz '$r' && [ \"\$(cat '$r/etc/plymouth/plymouthd.conf')\" = \"\$(printf '[Daemon]\nTheme=koema-en\nShowDelay=0')\" ]"
printf '[Daemon]\n#Theme=fade-in\n' > "$r/etc/plymouth/plymouthd.conf"
check "a [Daemon] with no Theme= gets one" sh -c "'$aqui/koema-boot' plymouth-tema --raiz '$r' && grep -qx 'Theme=koema-en' '$r/etc/plymouth/plymouthd.conf'"
rm -rf "$r/usr"; rm -f "$r/etc/plymouth/plymouthd.conf"
check "without the theme in the root nothing is written" sh -c "'$aqui/koema-boot' plymouth-tema --raiz '$r' && [ ! -e '$r/etc/plymouth/plymouthd.conf' ]"
# the PKGBUILD installs what the tests above look at
for f in 55-koema-plymouth.conf koema-boot-plymouth.hook koema-boot.install plymouth/koema.plymouth monta-plymouth.sh; do check "PKGBUILD names $f" grep -q "$(basename "$f")" "$aqui/PKGBUILD"; done
check "the hook remakes the image only on an upgrade" sh -c "grep -q '^Operation = Upgrade' '$aqui/koema-boot-plymouth.hook' && ! grep -q 'Operation = Install' '$aqui/koema-boot-plymouth.hook'"

# the safe video and the trial boot never carry the animation
repo=$(cd "$aqui/../.." && pwd)
check "11_koema-video-seguro: the safe video turns plymouth off" grep -q 'plymouth.enable=0' "$repo/packaging/koema-hw/11_koema-video-seguro"
echo "koema-boot plymouth: $ok ok, $falhas failed"
[ "$falhas" = 0 ]
