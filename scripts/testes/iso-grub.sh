#!/bin/sh
# Tests of the GRUB menu of the image (GPL-3.0-or-later): the files in iso/grub, as mkarchiso fills them in,
# pass grub-script-check; the kernel options are the ones the UEFI menu of the image always had (word for word); the
# default entry and the 15 seconds stay; the theme lines are guarded; the build script switches the bootmode and
# stops when releng changes. Usage: sh scripts/testes/iso-grub.sh
set -u
repo=$(cd "$(dirname "$0")/../.." && pwd)
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
ok=0 falhas=0
check() { nome=$1; shift; if "$@" >"$w/saida" 2>&1; then ok=$((ok + 1)); else falhas=$((falhas + 1)); echo "FAIL: $nome"; head -n 5 "$w/saida" | sed 's/^/    /'; fi; }
params="module_blacklist=nouveau,nova_core,nova_drm cow_spacesize=2G"
for f in grub.cfg loopback.cfg koema-comum.cfg koema-resto.cfg; do
    sed "s|%ARCHISO_UUID%|UUID0|g; s|%INSTALL_DIR%|arch|g; s|%KERNEL_PARAMS%|$params|g; s|%ARCH%|x86_64|g" "$repo/iso/grub/$f" > "$w/$f"
    command -v grub-script-check >/dev/null && check "$f passes grub-script-check" grub-script-check "$w/$f"
    check "$f has no placeholder left" sh -c "! grep -q '%[A-Z_]*%' '$w/$f'"
    check "$f does not say Arch" sh -c "! grep -qi 'arch linux' '$w/$f'"
done
# the lines of the entries of systemd-boot (the old UEFI menu), word for word
check "grub.cfg: the first entry's options" grep -qF "linux /arch/boot/x86_64/vmlinuz-linux archisobasedir=arch archisosearchuuid=UUID0 $params" "$w/grub.cfg"
check "grub.cfg: the speech entry's options" grep -qF "linux /arch/boot/x86_64/vmlinuz-linux archisobasedir=arch archisosearchuuid=UUID0 accessibility=on $params" "$w/grub.cfg"
check "loopback.cfg: the first entry's options" grep -qF 'archisobasedir=arch img_dev=UUID=${archiso_img_dev_uuid} img_loop="${iso_path}" '"$params" "$w/loopback.cfg"
check "loopback.cfg: the speech entry's options" grep -qF 'img_loop="${iso_path}" accessibility=on '"$params" "$w/loopback.cfg"
for f in grub.cfg loopback.cfg; do
    check "$f: the entries keep their ids" sh -c "grep -q -e \"--id 'archlinux' {\" '$w/$f' && grep -q -e \"--id 'archlinux-accessibility' {\" '$w/$f'"
    check "$f: initrd of the image" grep -qF 'initrd /arch/boot/x86_64/initramfs-linux.img' "$w/$f"
    check "$f: reads the shared files" sh -c "grep -q '^source /boot/grub/koema-comum.cfg' '$w/$f' && grep -q '^source /boot/grub/koema-resto.cfg' '$w/$f'"
done
check "the default entry and the 15 s stay" sh -c "grep -q '^default=archlinux$' '$w/koema-comum.cfg' && grep -q '^timeout=15$' '$w/koema-comum.cfg'"
check "the theme lines are inside a test that the files are there" sh -c "awk '/^if \\[ -f \\/boot\\/grub\\/themes\\/koema\\/theme.txt/ {d=1} d && /set theme=/ {f=1} d && /^fi/ {exit} END {exit !f}' '$w/koema-comum.cfg'"
check "the memtest, the shell and the firmware entries stay" sh -c "grep -q 'memtest86' '$w/koema-resto.cfg' && grep -q 'chainloader /shell' '$w/koema-resto.cfg' && grep -q \"'uefi-firmware'\" '$w/koema-resto.cfg'"
check "titles in Portuguese" sh -c "grep -q 'instalar ou usar ao vivo, com leitor de tela' '$w/grub.cfg' && grep -q 'Configurações do firmware' '$w/koema-resto.cfg'"
# the BIOS menu (syslinux): entries in Portuguese, the same boot lines as the releng profile's, and text the font of the PC can draw
sl=$repo/iso/syslinux
check "syslinux: the entries are in Portuguese" sh -c "grep -q '^MENU LABEL KoemaOS: instalar ou usar ao vivo\$' '$sl/archiso_sys-linux.cfg' && grep -qF 'com ^leitor de tela' '$sl/archiso_sys-linux.cfg' && grep -qF '^Desligar' '$sl/archiso_tail.cfg' && grep -qF 'Re^iniciar' '$sl/archiso_tail.cfg'"
check "syslinux: no English entry left" sh -c "! grep -E 'MENU LABEL.*(Boot|Reboot|Power|Run |Hardware|install medium)' '$sl'/archiso_sys-linux.cfg '$sl'/archiso_tail.cfg"
check "syslinux: the labels and the kernel lines are the ones archiso's build reads" sh -c "grep -q '^LABEL arch\$' '$sl/archiso_sys-linux.cfg' && grep -q '^LABEL archspeech\$' '$sl/archiso_sys-linux.cfg' && [ \$(grep -c '^APPEND archisobasedir=%INSTALL_DIR% archisosearchuuid=%ARCHISO_UUID% .*%KERNEL_PARAMS%\$' '$sl/archiso_sys-linux.cfg') = 2 ] && grep -q 'accessibility=on %KERNEL_PARAMS%' '$sl/archiso_sys-linux.cfg'"
check "syslinux: every file becomes CP437 (the font of the PC has the accents used, and no more)" sh -c "for f in '$sl'/*.cfg; do iconv -f UTF-8 -t CP437 \"\$f\" >/dev/null || exit 1; done"
check "syslinux: hotkeys are different in the whole menu" sh -c "cat '$sl/archiso_sys-linux.cfg' '$sl/archiso_tail.cfg' | sed -n 's/^MENU LABEL .*\^\(.\).*/\1/p' | tr A-Z a-z | sort | uniq -d | grep -q . && exit 1; exit 0"
check "build-iso.sh stops if the boot lines of releng's syslinux files are not ours any more" sh -c "grep -q 'cmp -s - /tmp/releng-' '$repo/scripts/build-iso.sh' && awk '/cmp -s - \\/tmp\\/releng-/{a=NR} /cp -rf \\/iso\\/\\. \\/profile\\//{b=NR} END{exit !(a && b && a < b)}' '$repo/scripts/build-iso.sh'"
check "build-iso.sh checks and converts the syslinux files" sh -c "grep -q 'cmp -s /iso/syslinux/archiso_tail.cfg' '$repo/scripts/build-iso.sh' && grep -q 'iconv -f UTF-8 -t CP437' '$repo/scripts/build-iso.sh'"
check "the image asks for 1920x1080 first" grep -q '^    set gfxmode="1920x1080,auto"$' "$w/koema-comum.cfg"
# the build script
b=$repo/scripts/build-iso.sh
check "build-iso.sh switches the bootmode" grep -q 'sed -i "s/uefi.systemd-boot/uefi.grub/" /profile/profiledef.sh' "$b"
check "build-iso.sh stops if releng's line moved" grep -q '^        grep -q "^           .uefi.systemd-boot.)" /profile/profiledef.sh' "$b"
check "build-iso.sh makes the theme with monta-tema.sh" grep -q 'sh /koema-boot/monta-tema.sh /usr/share/fonts/inter/Inter.ttc /profile/grub/themes/koema' "$b"
check "build-iso.sh mounts packaging/koema-boot" grep -q 'packaging/koema-boot:/koema-boot:ro' "$b"
check "build-iso.sh checks the options in the new loopback.cfg too" grep -q '/profile/grub/loopback.cfg; do' "$b"
check "build-iso.sh: sh -n" sh -n "$b"
echo "iso-grub: $ok ok, $falhas failed"
[ "$falhas" = 0 ]
