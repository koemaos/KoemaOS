#!/bin/sh
# Usage: scripts/pacotes-nvidia.sh <pacman.conf> <package list> <cache dir> <dest dir>
# Runs inside the container of scripts/build-iso.sh, after the package list of the image is final.
# Downloads, from the same repositories (the pinned Archive day) and unmodified, the package files
# that `koema-hw instalar` installs for NVIDIA's current branch (nvidia-open, nvidia-utils,
# libva-nvidia-driver) plus every dependency the image itself does not already carry, and puts them
# in <dest dir> with NVIDIA's license text (the driver may be redistributed only unmodified and with
# the license). Nothing is installed. It stops with an error if a package of the closure is missing
# or if the nvidia-open module is for another kernel than the image's `linux`: such a driver would
# be a black screen on the installed system.
# <package list>: the packages.x86_64 of the profile. <cache dir>: where pacman keeps its downloads
# (the same one mkarchiso uses, so nothing is fetched twice).
set -eu

conf=${1:?usage: pacotes-nvidia.sh <pacman.conf> <package list> <cache dir> <dest dir>}
list=${2:?}
cache=${3:?}
dest=${4:?}
# what koema-hw installs for NVIDIA's current branch: Driver::packages in crates/koema-hw/src/lib.rs.
# Not Driver::packages32 (lib32-nvidia-utils, 49 more packages, 211 MiB): they only serve Steam and Wine,
# which need the network to be installed anyway, and the image grows by their size for everybody. Without
# them in the folder `koema-hw instalar` still installs the driver offline, and brings them on a run with
# network; to carry them, add lib32-nvidia-utils below (the multilib repository is in iso/pacman.conf).
wanted="nvidia-open nvidia-utils libva-nvidia-driver"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/db" "$work/root" "$cache" "$dest"

# an empty root: pacman resolves everything as if nothing were installed. The keyring is the
# container's (already populated by the caller).
pm() {
    pacman --config "$conf" --dbpath "$work/db" --root "$work/root" --gpgdir /etc/pacman.d/gnupg \
        --cachedir "$cache" --noconfirm "$@"
}
pm -Sy >/dev/null

# names only: the image's own package set (with its dependencies) and then the one of the driver
# shell: word splitting of the list is wanted
# shellcheck disable=SC2046
pm -Sp --print-format '%n' $(grep -v '^[[:space:]]*\(#\|$\)' "$list") | sort -u >"$work/image"
[ -s "$work/image" ] || { echo "pacotes-nvidia: the package list of the image resolved to nothing" >&2; exit 1; }
# shellcheck disable=SC2086
pm -Sp --print-format '%n %f' $wanted >"$work/all"
# what the image does not have: the closure of the driver minus the image set, by name
awk 'NR == FNR { image[$1] = 1; next } !($1 in image)' "$work/image" "$work/all" >"$work/missing"
for package in $wanted; do
    grep -q "^$package " "$work/missing" \
        || { echo "pacotes-nvidia: $package is not among the packages to put aside (already in the image?)" >&2; exit 1; }
done

names=$(awk '{ print $1 }' "$work/missing")
# the linux package, to know which kernel the image has (it is needed by the build anyway)
# shellcheck disable=SC2086
pm -Sw --nodeps --nodeps $names linux >/dev/null
linux_file=$(pm -Sp --nodeps --nodeps --print-format '%f' linux)

# the modules directories a package file carries: usr/lib/modules/<release>/...
releases() { bsdtar -tf "$1" | sed -n 's|^usr/lib/modules/\([^/]*\)/.*|\1|p' | sort -u; }
ours=$(releases "$cache/$linux_file")
[ -n "$ours" ] || { echo "pacotes-nvidia: no kernel modules in $linux_file" >&2; exit 1; }
theirs=$(releases "$cache/$(awk '$1 == "nvidia-open" { print $2 }' "$work/missing")")
[ -n "$theirs" ] || { echo "pacotes-nvidia: no kernel module in the nvidia-open package" >&2; exit 1; }
for release in $theirs; do
    printf '%s\n' "$ours" | grep -qx "$release" \
        || { echo "pacotes-nvidia: nvidia-open is for kernel $release and the image has $ours" >&2; exit 1; }
done

rm -f "$dest"/*.pkg.tar.zst "$dest"/LICENSE-NVIDIA "$dest"/SHA256SUMS
while read -r name file; do
    [ -f "$cache/$file" ] || { echo "pacotes-nvidia: $name ($file) was not downloaded" >&2; exit 1; }
    cp "$cache/$file" "$dest/$file"
done <"$work/missing"
# the text of the license goes next to the packages (the packages carry it too)
bsdtar -xOf "$dest/$(awk '$1 == "nvidia-utils" { print $2 }' "$work/missing")" \
    usr/share/licenses/nvidia-utils/LICENSE >"$dest/LICENSE-NVIDIA"
[ -s "$dest/LICENSE-NVIDIA" ] || { echo "pacotes-nvidia: nvidia-utils carries no license text" >&2; exit 1; }
(cd "$dest" && sha256sum -- *.pkg.tar.zst LICENSE-NVIDIA >SHA256SUMS)

echo "pacotes-nvidia: kernel $ours; $(wc -l <"$work/missing") packages, $(du -sh "$dest" | cut -f1) in $dest:"
awk '{ print "  " $1 }' "$work/missing"
