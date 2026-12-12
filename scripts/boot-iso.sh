#!/bin/sh
# Usage: scripts/boot-iso.sh uefi|bios
# Boots the newest ISO from scripts/build-iso.sh --serial (the normal one has no serial console) in a headless QEMU (no disk, serial console in
# a log file) until the live environment's root autologin shows on the serial console, then powers
# the VM off. Exit 0 if the prompt appeared. Uses only ${XDG_CACHE_HOME:-~/.cache}/koema/iso/vm/.
# Needs qemu and the OVMF files on the host (read only); if VirtualBox holds KVM, stop it first.
set -eu

mode=${1:?usage: boot-iso.sh uefi|bios}
dir="${XDG_CACHE_HOME:-$HOME/.cache}/koema/iso"
# archlinux-serial-* is the name before the image was renamed: an old cached image still boots
iso=$(ls -t "$dir"/out/koemaos-serial-*.iso "$dir"/out/archlinux-serial-*.iso 2>/dev/null | head -1)
[ -n "$iso" ] || { echo "no serial ISO in $dir/out (run scripts/build-iso.sh --serial)" >&2; exit 1; }
mkdir -p "$dir/vm"
log="$dir/vm/serial-$mode.log"
: > "$log"

fw=
if [ "$mode" = uefi ]; then
    cp /usr/share/edk2/x64/OVMF_VARS.4m.fd "$dir/vm/vars.fd"
    fw="-drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.4m.fd
        -drive if=pflash,format=raw,file=$dir/vm/vars.fd"
fi

# shellcheck disable=SC2086
taskset -c 0-15 nice -n 10 qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 3072 \
    -display none -no-reboot $fw -cdrom "$iso" -boot d \
    -serial "file:$log" -qmp "unix:$dir/vm/qmp-$mode.sock,server,nowait" &
qemu=$!

ok=1
for _ in $(seq 120); do
    # the autologin line is in the language of the live system ("root (automatic login)", "root (início de sessão automático)")
    if grep -q 'login: root (' "$log" 2>/dev/null; then ok=0; break; fi
    sleep 2
done
# power off: QMP quit (the VM has no disk to protect)
python3 -c "
import socket,sys
s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.recv(4096)
s.send(b'{\"execute\":\"qmp_capabilities\"}'); s.recv(4096)
s.send(b'{\"execute\":\"quit\"}')" "$dir/vm/qmp-$mode.sock" || kill "$qemu"
wait "$qemu" || true
rm -f "$dir/vm/qmp-$mode.sock"
echo "$mode: $([ $ok = 0 ] && echo 'root prompt reached' || echo 'NO root prompt')"
grep -a 'archiso\|KoemaOS\|Arch Linux' "$log" | tr -d '\033' | tail -n 5
exit $ok
