#!/bin/bash
# Tests of the checksums of the local sources of the PKGBUILDs this work touched (GPL-3.0-or-later):
# koema-hw (11_koema-video-seguro), anaconda-koema (patch 0047) and koema-boot (git source, SKIP).
# Usage: bash packaging/koema-boot/testes/somas.sh
set -u
repo=$(cd "$(dirname "$0")/../../.." && pwd)
ok=0 falhas=0
for pk in koema-hw anaconda-koema koema-boot; do
    dir=$repo/packaging/$pk
    out=$(cd "$dir" && bash -c 'KOEMA_REPO=/x; source ./PKGBUILD >/dev/null 2>&1; for i in "${!source[@]}"; do printf "%s\t%s\n" "${source[$i]}" "${sha256sums[$i]:-NONE}"; done')
    while IFS=$'\t' read -r src sum; do
        [ -n "$src" ] || continue
        case $src in *::*|*://*) continue ;; esac
        if [ "$sum" = SKIP ]; then continue; fi
        real=$(sha256sum "$dir/${src##*/}" 2>/dev/null | cut -d' ' -f1)
        if [ "$real" = "$sum" ]; then ok=$((ok + 1)); else falhas=$((falhas + 1)); echo "FAIL: $pk: sum of $src is $real, PKGBUILD says $sum"; fi
    done <<< "$out"
done
# the counts of sources and sums agree
for pk in koema-hw anaconda-koema koema-boot; do
    n=$(cd "$repo/packaging/$pk" && bash -c 'KOEMA_REPO=/x; source ./PKGBUILD >/dev/null 2>&1; echo "${#source[@]} ${#sha256sums[@]}"')
    set -- $n
    if [ "$1" = "$2" ]; then ok=$((ok + 1)); else falhas=$((falhas + 1)); echo "FAIL: $pk: $1 sources, $2 sums"; fi
done
echo "somas: $ok ok, $falhas failed"
[ "$falhas" = 0 ]
