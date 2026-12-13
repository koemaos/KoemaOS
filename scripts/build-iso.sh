#!/bin/sh
# Usage: scripts/build-iso.sh [--serial] [--release]
# --release: only a repository marked real by scripts/build-repo.sh (a real signing key); without it
# any repository is taken, and the script says which kind it is (test key or real key).
# --serial: the ISO for tests in a VM with no screen to read: console=ttyS0,115200 on every boot
# entry, plus the root autologin on that port (iso/airootfs/etc/systemd/system/serial-getty@ttyS0.service.d,
# which a normal build removes), and the file is named koemaos-serial-*.iso so scripts/boot-iso.sh
# finds it and nothing else takes it for the ISO to give out. The installed system never inherits
# the console (preserved_arguments in anaconda-koema's koema.conf).
# Builds the Koema ISO with mkarchiso in a privileged Arch container (archiso needs loop and
# mount). The profile is archiso's own releng (copied from the archiso package inside the
# container) with iso/ laid over it. The package set comes from the Arch Linux Archive
# date in iso/mirrorlist-archive. Work dir: ${XDG_CACHE_HOME:-~/.cache}/koema/iso/work, emptied
# at the end; the ISO is left in .../koema/iso/out/. Nothing is installed on this machine. Docker.
# The Koema packages come from the signed repository of scripts/build-repo.sh: KOEMA_REPO_DIR
# (default ${XDG_CACHE_HOME:-~/.cache}/koema/repo, holding x86_64/ and koemaos.gpg). Its key is
# trusted inside the build container only. The image carries the keyring package of that
# repository, and the installer copies it to the disk: an image to give out is built with --release
# and checked afterwards with scripts/check-iso-keyring.sh, which reads the keyring out of the file.
set -eu

serial=
release=
for arg in "$@"; do
    case "$arg" in
        --serial) serial=1 ;;
        --release) release=1 ;;
        *) echo "usage: scripts/build-iso.sh [--serial] [--release]" >&2; exit 2 ;;
    esac
done
repo_root=$(cd "$(dirname "$0")/.." && pwd)
cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/koema/iso"
mkdir -p "$cache_dir/out" "$cache_dir/pacman" "$cache_dir/work"
repo_dir=${KOEMA_REPO_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/koema/repo}
[ -f "$repo_dir/koemaos.gpg" ] && [ -f "$repo_dir/x86_64/koemaos.db" ] \
    || { echo "no signed repository in $repo_dir (run scripts/build-repo.sh)" >&2; exit 1; }
# a repository without the marker (made by an old build-repo.sh) counts as a test one
kind=$(head -n 1 "$repo_dir/.kind" 2>/dev/null || true)
case "$kind" in
    "real "*) echo "repository: REAL key ${kind#real }" ;;
    *) echo "repository: TEST key (${kind:-no marker}): not for release" ;;
esac
if [ -n "$release" ]; then
    case "$kind" in "real "*) ;; *) echo "--release: $repo_dir is not marked real" >&2; exit 1 ;; esac
fi
# A package rebuilt under the same file name no longer matches its cached copy (checksum error):
# drop from the cache every file the local repository also has, with its .sig. Never Arch's own.
for f in "$repo_dir"/x86_64/*.pkg.tar.zst; do
    rm -f "$cache_dir/pacman/$(basename "$f")" "$cache_dir/pacman/$(basename "$f").sig"
done
start=$(date +%s)

# the container is root: it also cleans its own files and hands the ISO to the invoking user
docker run --rm --privileged -e SERIAL="$serial" \
    -e UID_GID="$(id -u):$(id -g)" \
    -v "$cache_dir:/cache" -v "$cache_dir/pacman:/var/cache/pacman/pkg" \
    -v "$repo_root/iso:/iso:ro" -v "$repo_dir:/koemarepo:ro" \
    archlinux:base sh -ec '
        pacman -Syu --noconfirm --needed archiso
        cp -r /usr/share/archiso/configs/releng /profile
        # releng links resolv.conf to systemd-resolved, which the Koema presets switch off
        rm -f /profile/airootfs/etc/resolv.conf
        cp -rf /iso/. /profile/
        # the name of the image: file koemaos-DATE-x86_64.iso, volume label, publisher; the boot menus say
        # KoemaOS and lose the Arch splash picture. install_dir stays arch: it is only the folder
        # inside the image, and the boot entries and the archiso hook read it together
        sed -i "s/^iso_name=.*/iso_name=\"koemaos\"/; s/^iso_label=\"ARCH_/iso_label=\"KOEMAOS_/; s|^iso_publisher=.*|iso_publisher=\"KoemaOS <https://koemaos.com.br>\"|; s|^iso_application=.*|iso_application=\"KoemaOS Live/Install\"|" /profile/profiledef.sh
        grep -rlZ "Arch Linux" /profile/syslinux /profile/grub /profile/efiboot | xargs -r0 sed -i "s/Arch Linux/KoemaOS/g"
        sed -i "/^MENU BACKGROUND/d" /profile/syslinux/archiso_head.cfg
        # a pattern that stopped matching releng must not leave an image named after Arch
        grep -q "^iso_name=\"koemaos\"" /profile/profiledef.sh
        grep -q "^iso_label=\"KOEMAOS_" /profile/profiledef.sh
        if grep -rq "Arch Linux" /profile/syslinux /profile/grub /profile/efiboot; then exit 1; fi
        # iwd: the Koema system has wpa_supplicant through NetworkManager
        # lftp, openconnect (and its stoken, "Software Token"): rescue tools of the releng list that
        # only add launchers to the Menu Iniciar of the installed system
        sed -i "/^\(iwd\|lftp\|openconnect\)\$/d" /profile/packages.x86_64
        cat /profile/packages.koema >> /profile/packages.x86_64
        sed -i "s|^file_permissions=(|&\n  [\"/etc/sudoers.d/05-liveuser\"]=\"0:0:440\"|" /profile/profiledef.sh
        # pacman here must trust the Koema key to read the [koemaos] repository (SigLevel Required)
        pacman-key --init
        pacman-key --populate archlinux
        pacman-key --add /koemarepo/koemaos.gpg
        pacman-key --lsign-key "$(gpg --with-colons --show-keys /koemarepo/koemaos.gpg | awk -F: "/^fpr/ {print \$10; exit}")"
        if [ -n "$SERIAL" ]; then
            # serial console next to the screen, on the kernel line of every boot loader
            sed -i "s/%KERNEL_PARAMS%/console=ttyS0,115200 console=tty0 %KERNEL_PARAMS%/" \
                /profile/efiboot/loader/entries/0[12]-*.conf /profile/syslinux/archiso_sys-linux.cfg \
                /profile/grub/grub.cfg
            sed -i "s/^iso_name=.*/iso_name=\"koemaos-serial\"/" /profile/profiledef.sh
        else
            rm -rf /profile/airootfs/etc/systemd/system/serial-getty@ttyS0.service.d
        fi
        # Under the work dir mkarchiso mounts the /dev and the firmware variables of the MACHINE (in a
        # privileged container a devtmpfs and an efivarfs are the host ones). A delete that walks
        # into them empties the host /dev and erases its boot entries: it happened, when a build
        # was stopped half way. So nothing is deleted while something is still mounted under the
        # work dir, and the delete never crosses to another file system. What a stopped build
        # leaves, the next one deletes here, in a new container, where none of it is mounted.
        empty_work() {
            if grep -q " /cache/work/" /proc/self/mountinfo; then
                echo "build-iso: something is still mounted under the work dir, nothing deleted" >&2
            else
                rm -rf --one-file-system /cache/work/*
            fi
        }
        empty_work
        trap "empty_work; chown -R $UID_GID /cache/out" EXIT
        nice -n 10 mkarchiso -v -w /cache/work -o /cache/out /profile'

echo "built in $(( $(date +%s) - start )) s:"
ls -l "$cache_dir"/out/*.iso
