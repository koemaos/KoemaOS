#!/bin/sh
# Usage: scripts/conferir-versoes-nvidia.sh
# Run on an installed KoemaOS with the proprietary NVIDIA driver, after `pacman -Syu` (for example in the
# proof of a kernel update): the driver's 64-bit utilities, its kernel module package and its 32-bit
# libraries must be the same upstream version (the part of the version before the release number).
# pacman keeps them together by itself (the 32-bit package asks for the utilities of its own version);
# this says it out loud, and fails for a 32-bit package that is missing, which pacman never complains about.
# Exit status: 0 all the same, 1 a different version or a missing 32-bit package, 2 no NVIDIA driver installed.
set -eu

# the version of an installed package without epoch and release; nothing when it is not installed
version() {
    pacman -Q "$1" 2>/dev/null | awk '{ v = $2; sub(/-[^-]*$/, "", v); sub(/^[0-9]+:/, "", v); print v }'
}

found=0
bad=0
# <64-bit utilities> <32-bit libraries> <kernel module package>, one line per driver branch
while read -r utils lib32 module; do
    base=$(version "$utils")
    [ -n "$base" ] || continue
    found=1
    line="$utils $base"
    for other in "$lib32" "$module"; do
        have=$(version "$other")
        if [ -z "$have" ]; then
            # the module package may be another one (nvidia-open-lts, a DKMS one): only the 32-bit libraries are required
            [ "$other" = "$lib32" ] && { echo "missing: $other (the 32-bit libraries of $utils $base)"; bad=1; }
            continue
        fi
        line="$line, $other $have"
        [ "$have" = "$base" ] || { echo "different: $other $have, $utils $base"; bad=1; }
    done
    echo "$line"
done <<'LIST'
nvidia-utils lib32-nvidia-utils nvidia-open
nvidia-580xx-utils lib32-nvidia-580xx-utils nvidia-580xx-dkms
LIST

[ "$found" = 1 ] || { echo "no NVIDIA driver installed"; exit 2; }
exit "$bad"
