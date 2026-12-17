#!/bin/sh
# Usage: scripts/testes/pacotes-nvidia.sh
# Tries scripts/pacotes-nvidia.sh with a stand-in `pacman` (a shell script that answers -Sy, -Sp
# and -Sw from a few files) and tiny package files made by tar. The real pacman is never run, and
# nothing is downloaded. Needs bsdtar, zstd and a GNU tar.
set -eu

repo_root=$(cd "$(dirname "$0")/../.." && pwd -P)
W=$(mktemp -d "${TMPDIR:-/tmp}/teste-pacotes-nvidia.XXXXXX")
trap 'rm -rf "$W"' EXIT
ok=0; failed=0
check() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok + 1)); echo "ok   $d"; else failed=$((failed + 1)); echo "FAIL $d"; fi; }

# --- the stand-in repositories: what the image has, and what the driver needs
mkdir -p "$W/fake/pkgs" "$W/bin"
printf '%s\n' bash linux libglvnd mesa >"$W/fake/image"
# name file: the closure of the driver, as `pacman -Sp --print-format '%n %f'` says it
cat >"$W/fake/all" <<'EOF'
libglvnd libglvnd-1.7.0-3-x86_64.pkg.tar.zst
egl-gbm egl-gbm-1.1.4-1-x86_64.pkg.tar.zst
egl-wayland egl-wayland-4:1.1.24-1-x86_64.pkg.tar.zst
nvidia-utils nvidia-utils-620.85.02-1-x86_64.pkg.tar.zst
nvidia-open nvidia-open-620.85.02-1-x86_64.pkg.tar.zst
libva-nvidia-driver libva-nvidia-driver-0.0.18-1-x86_64.pkg.tar.zst
EOF
echo "linux linux-7.3.6.arch1-2-x86_64.pkg.tar.zst" >>"$W/fake/all"
# pkg <file> <path inside> [text]: a package file holding one file
pkg() {
    d=$(mktemp -d "$W/p.XXXXXX"); mkdir -p "$d/$(dirname "$2")"; printf '%s\n' "${3:-x}" >"$d/$2"
    tar --zstd -cf "$W/fake/pkgs/$1" -C "$d" usr; rm -rf "$d"
}
pkg libglvnd-1.7.0-3-x86_64.pkg.tar.zst usr/lib/libGL.so
pkg egl-gbm-1.1.4-1-x86_64.pkg.tar.zst usr/lib/libgbm.so
pkg egl-wayland-4:1.1.24-1-x86_64.pkg.tar.zst usr/lib/libw.so
pkg nvidia-utils-620.85.02-1-x86_64.pkg.tar.zst usr/share/licenses/nvidia-utils/LICENSE "NVIDIA Driver License Agreement"
pkg libva-nvidia-driver-0.0.18-1-x86_64.pkg.tar.zst usr/lib/dri/nvidia_drv_video.so
pkg linux-7.3.6.arch1-2-x86_64.pkg.tar.zst usr/lib/modules/7.3.6-arch1-1/vmlinuz
pkg nvidia-open-620.85.02-1-x86_64.pkg.tar.zst usr/lib/modules/7.3.6-arch1-1/extramodules/nvidia.ko.zst
pkg nvidia-open-wrong.pkg.tar.zst usr/lib/modules/7.3.8-arch1-1/extramodules/nvidia.ko.zst

cat >"$W/bin/pacman" <<'EOF'
#!/bin/sh
fmt= cache= mode= targets=
while [ $# -gt 0 ]; do
    case $1 in
        --print-format) fmt=$2; shift ;;
        --cachedir) cache=$2; shift ;;
        --config | --dbpath | --root | --gpgdir) shift ;;
        --noconfirm | --nodeps) ;;
        -Sy | -Sp | -Sw) mode=$1 ;;
        *) targets="$targets $1" ;;
    esac
    shift
done
case $mode in
    -Sy) ;;
    -Sp)
        case $fmt in
            '%n') cat "$FAKE/image" ;;
            '%n %f') cat "$FAKE/all" ;;
            '%f') awk '$1 == "linux" { print $2 }' "$FAKE/all" ;;
        esac ;;
    -Sw)
        for t in $targets; do
            case " $FAKE_SKIP " in *" $t "*) continue ;; esac
            f=$(awk -v t="$t" '$1 == t { print $2 }' "$FAKE/all")
            src=$FAKE/pkgs/$f
            # a driver built for another kernel
            [ "$t" = nvidia-open ] && [ -n "${FAKE_WRONG_KERNEL:-}" ] && src=$FAKE/pkgs/nvidia-open-wrong.pkg.tar.zst
            cp "$src" "$cache/$f"
        done ;;
esac
EOF
chmod +x "$W/bin/pacman"
: >"$W/conf"; printf '%s\n' '# a comment' bash linux >"$W/list"

run() { # <dest> [VAR=value ...]
    d=$1; shift
    env PATH="$W/bin:$PATH" FAKE="$W/fake" FAKE_SKIP="" "$@" sh "$repo_root/scripts/pacotes-nvidia.sh" "$W/conf" "$W/list" "$W/cache" "$d"
}
has() { [ -f "$1/$2" ]; }

run "$W/ok" >"$W/ok.log" 2>&1 || { cat "$W/ok.log"; echo "FAIL the good case did not pass"; exit 1; }
check "the driver and what the image lacks are kept" sh -c "
    [ -f '$W/ok/nvidia-open-620.85.02-1-x86_64.pkg.tar.zst' ] && [ -f '$W/ok/nvidia-utils-620.85.02-1-x86_64.pkg.tar.zst' ] &&
    [ -f '$W/ok/libva-nvidia-driver-0.0.18-1-x86_64.pkg.tar.zst' ] && [ -f '$W/ok/egl-gbm-1.1.4-1-x86_64.pkg.tar.zst' ] &&
    [ -f '$W/ok/egl-wayland-4:1.1.24-1-x86_64.pkg.tar.zst' ]"
check "a package the image already has is left out" sh -c "! [ -e '$W/ok/libglvnd-1.7.0-3-x86_64.pkg.tar.zst' ]"
check "the kernel's own package is not kept" sh -c "! ls '$W/ok'/linux-* 2>/dev/null"
check "the license text is next to them" grep -q "NVIDIA Driver License Agreement" "$W/ok/LICENSE-NVIDIA"
check "the files are byte for byte the downloaded ones" cmp "$W/ok/nvidia-utils-620.85.02-1-x86_64.pkg.tar.zst" "$W/fake/pkgs/nvidia-utils-620.85.02-1-x86_64.pkg.tar.zst"
check "the sums list the packages and the license" sh -c "cd '$W/ok' && sha256sum -c SHA256SUMS && grep -q LICENSE-NVIDIA SHA256SUMS"

refuses() { # <description> <text of the message> [VAR=value ...]
    d=$1; msg=$2; shift 2; rm -rf "$W/cache" "$W/no"
    if out=$(run "$W/no" "$@" 2>&1); then failed=$((failed + 1)); echo "FAIL $d (it passed)"
    elif printf '%s' "$out" | grep -q "$msg"; then ok=$((ok + 1)); echo "ok   $d"
    else failed=$((failed + 1)); echo "FAIL $d: $out"; fi
}
refuses "a module for another kernel stops it" "nvidia-open is for kernel 7.3.8-arch1-1" FAKE_WRONG_KERNEL=1
refuses "a package of the closure that was not downloaded stops it" "egl-gbm .* was not downloaded" "FAKE_SKIP=egl-gbm"

echo "$ok ok, $failed failed"
[ "$failed" -eq 0 ]
