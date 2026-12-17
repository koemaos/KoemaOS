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

# the theme: every file it names exists
t=$aqui/plymouth
check "koema.plymouth names the script" grep -q '^ScriptFile=/usr/share/plymouth/themes/koema/koema.script$' "$t/koema.plymouth"
check "koema.plymouth module is script" grep -q '^ModuleName=script$' "$t/koema.plymouth"
for f in koema.script caixa.png ponto.png logo-2x.png; do check "$f" test -f "$t/$f"; done
for i in $(seq 1 60); do n=$(printf '%04d' "$i"); check "throbber-$n.png" test -f "$t/throbber-$n.png"; check "throbber-2x-$n.png" test -f "$t/throbber-2x-$n.png"; done
# every image the script loads by name exists (the ring frames are built from a pattern, checked above)
for f in $(sed -n 's/.*Image("\([^"]*\)").*/\1/p' "$t/koema.script"); do check "the script's $f" test -f "$t/$f"; done
# the texts of the passphrase page are Portuguese
check "the passphrase page asks in Portuguese" grep -q 'Digite a senha do disco' "$t/koema.script"
check "and tells a wrong one" grep -q 'Senha incorreta' "$t/koema.script"
# the PKGBUILD installs what the tests above look at
for f in 55-koema-plymouth.conf koema-boot-plymouth.hook koema-boot.install plymouth/koema.plymouth plymouth/koema.script; do check "PKGBUILD names $f" grep -q "$(basename "$f")" "$aqui/PKGBUILD"; done
check "the hook remakes the image only on an upgrade" sh -c "grep -q '^Operation = Upgrade' '$aqui/koema-boot-plymouth.hook' && ! grep -q 'Operation = Install' '$aqui/koema-boot-plymouth.hook'"

# the safe video and the trial boot never carry the animation
repo=$(cd "$aqui/../.." && pwd)
check "11_koema-video-seguro: the safe video turns plymouth off" grep -q 'plymouth.enable=0' "$repo/packaging/koema-hw/11_koema-video-seguro"
echo "koema-boot plymouth: $ok ok, $falhas failed"
[ "$falhas" = 0 ]
