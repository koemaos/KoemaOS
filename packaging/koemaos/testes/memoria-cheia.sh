#!/bin/sh
# Swap compressed in memory (zram) on every machine: what the koemaos package ships for it, read from
# the files of the package, without building anything:
#  - the zram-generator drop-in has the size, the algorithm and the priority (the numbers live there);
#  - the udev rule has the kernel settings, switches zswap off and is valid for udev;
#  - the PKGBUILD depends on zram-generator, lists both files, installs them where the tools read
#    them, and every sha256 of its sources is the file's own (a wrong one only shows at the build);
#  - the services document has a line for the dependency;
#  - the cut: earlyoom's command line (what it spares, the thresholds), read by systemd, its preset
#    (earlyoom on, systemd-oomd off) and its place in the PKGBUILD.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
root=$(cd "$here/../.." && pwd)
pkgbuild=$here/PKGBUILD
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT

fail() { echo "memoria-cheia: $*" >&2; exit 1; }

# the words of a PKGBUILD array (name=( ... ), one or more lines, no comment inside)
array() {
    awk -v name="$1" '
        $0 ~ "^" name "=\\(" { on = 1; sub("^" name "=\\(", "") }
        on { line = $0; closed = (line ~ /\)/); sub(/\).*/, "", line)
             n = split(line, w, " "); for (i = 1; i <= n; i++) print w[i]
             if (closed) exit }' "$pkgbuild"
}

# 1. every source of the package is the file whose sha256 the PKGBUILD says
array source > "$dir/sources"
array sha256sums > "$dir/sums"
[ "$(wc -l < "$dir/sources")" = "$(wc -l < "$dir/sums")" ] || fail "source and sha256sums have different lengths"
paste "$dir/sources" "$dir/sums" | while read -r file sum; do
    [ -f "$here/$file" ] || fail "the PKGBUILD lists $file, which is not in packaging/koemaos"
    [ "$(sha256sum "$here/$file" | cut -d' ' -f1)" = "$sum" ] || fail "sha256 of $file is not the one in the PKGBUILD"
done

# 2. the zram-generator drop-in: the numbers are only here
conf=$here/koemaos-zram.conf
[ "$(grep -c '^\[zram0\]$' "$conf")" = 1 ] || fail "koemaos-zram.conf must have one [zram0]"
[ "$(grep -c '^\[' "$conf")" = 1 ] || fail "koemaos-zram.conf must have the [zram0] section only"
grep -qx 'zram-size = min(ram / 2, 16384)' "$conf" || fail "zram-size must be min(ram / 2, 16384)"
grep -qx 'compression-algorithm = zstd' "$conf" || fail "the algorithm must be zstd"
grep -qx 'swap-priority = 100' "$conf" || fail "the priority must be 100"

# 3. the udev rule: one rule, the four settings, zswap off, valid for udev
rules=$here/koemaos-zram.rules
[ "$(grep -c '^ACTION' "$rules")" = 1 ] || fail "koemaos-zram.rules must have one rule"
rule=$(grep '^ACTION' "$rules")
for want in 'KERNEL=="zram0"' 'ATTR{initstate}=="1"' 'SYSCTL{vm.swappiness}="180"' 'SYSCTL{vm.page-cluster}="0"' \
            'SYSCTL{vm.watermark_boost_factor}="0"' 'SYSCTL{vm.watermark_scale_factor}="125"' \
            "echo N > /sys/module/zswap/parameters/enabled"; do
    case $rule in *"$want"*) ;; *) fail "the rule lacks $want" ;; esac
done
if command -v udevadm > /dev/null 2>&1; then
    udevadm verify --no-style "$rules" > "$dir/verify" 2>&1 || { cat "$dir/verify" >&2; fail "udevadm verify refuses the rule"; }
fi

# 4. the PKGBUILD depends on the generator and installs both files where the tools read them
array depends | grep -qx zram-generator || fail "zram-generator is not in depends"
grep -qF 'install -Dm644 koemaos-zram.conf "$pkgdir/usr/lib/systemd/zram-generator.conf.d/10-koemaos.conf"' "$pkgbuild" \
    || fail "the PKGBUILD must install the drop-in in /usr/lib/systemd/zram-generator.conf.d/"
grep -qF 'install -Dm644 koemaos-zram.rules "$pkgdir/usr/lib/udev/rules.d/30-koemaos-zram.rules"' "$pkgbuild" \
    || fail "the PKGBUILD must install the rule in /usr/lib/udev/rules.d/"
# the image already gets the package by its depends: no second line in the list of the image
! grep -qx 'zram-generator' "$root/iso/packages.koema" || fail "zram-generator is in iso/packages.koema, the dependency brings it"

# 5. the services document has its line
grep -q '^- `zram-generator`:' "$here/servicos.md" || fail "servicos.md has no line for zram-generator"

# 6. the cut: earlyoom, enabled by the preset, with its command line in a drop-in
drop=$here/koemaos-earlyoom.conf
[ "$(grep -c '^ExecStart=$' "$drop")" = 1 ] || fail "the drop-in must clear the package's ExecStart= once"
[ "$(grep -c '^ExecStart=.' "$drop")" = 1 ] || fail "the drop-in must set one ExecStart="
line=$(grep '^ExecStart=.' "$drop")
for want in 'ExecStart=:/usr/bin/earlyoom ' ' -m 10,5 ' ' -s 10,5 ' ' -r 3600 ' ' --ignore '; do
    case $line in *"$want"*) ;; *) fail "the earlyoom command line lacks '$want'" ;; esac
done
# the pattern of --ignore, as earlyoom reads it (an extended regular expression on the process's comm):
# the session's own processes match, the programs that fill the memory do not
pattern=$(printf '%s\n' "$line" | sed "s/.*--ignore '\\(.*\\)'\$/\\1/")
for name in koema-comp koemawm koema-shell koema-login koema-lock greetd systemd systemd-logind dbus-daemon dbus-broker sshd; do
    printf '%s\n' "$name" | grep -Eq -- "$pattern" || fail "--ignore does not cover $name"
done
for name in firefox rustc cc1plus qemu-system-x86 java systemd-journal foot dockerd containerd gnome-keyring-d; do
    ! printf '%s\n' "$name" | grep -Eq -- "$pattern" || fail "--ignore covers $name, which may be the one to end"
done
# systemd reads the unit with the drop-in without complaint (the binary is not in the build's
# environment: a stand-in takes its place; a bad quote is only a line of output, with exit status 0)
if command -v systemd-analyze > /dev/null 2>&1; then
    mkdir -p "$dir/unit/earlyoom.service.d"
    printf '[Unit]\nDescription=stand-in\n[Service]\nExecStart=/usr/bin/true\n' > "$dir/unit/earlyoom.service"
    sed 's|ExecStart=:/usr/bin/earlyoom|ExecStart=:/usr/bin/true|' "$drop" > "$dir/unit/earlyoom.service.d/10-koemaos.conf"
    systemd-analyze verify --man=no "$dir/unit/earlyoom.service" > "$dir/analyze" 2>&1 || true
    [ ! -s "$dir/analyze" ] || { cat "$dir/analyze" >&2; fail "systemd does not read the drop-in clean"; }
fi
# the preset: earlyoom is enabled and systemd-oomd is not (offline, in a folder of its own: as the image does)
root_dir=$dir/root
mkdir -p "$root_dir/usr/lib/systemd/system" "$root_dir/usr/lib/systemd/system-preset" "$root_dir/etc/systemd/system"
for unit in earlyoom systemd-oomd; do
    printf '[Unit]\nDescription=%s\n[Service]\nExecStart=/usr/bin/true\n[Install]\nWantedBy=multi-user.target\n' "$unit" \
        > "$root_dir/usr/lib/systemd/system/$unit.service"
done
cp "$here/80-koemaos-system.preset" "$root_dir/usr/lib/systemd/system-preset/80-koemaos.preset"
echo 'disable *' > "$root_dir/usr/lib/systemd/system-preset/99-default.preset"
systemctl --root="$root_dir" preset-all > /dev/null 2>&1 || fail "systemctl preset-all failed in the test folder"
[ -L "$root_dir/etc/systemd/system/multi-user.target.wants/earlyoom.service" ] || fail "the preset does not enable earlyoom.service"
[ ! -e "$root_dir/etc/systemd/system/multi-user.target.wants/systemd-oomd.service" ] || fail "the preset enables systemd-oomd"
# the PKGBUILD brings the program and the drop-in, and the image already gets them through depends
array depends | grep -qx earlyoom || fail "earlyoom is not in depends"
grep -qF 'install -Dm644 koemaos-earlyoom.conf "$pkgdir/usr/lib/systemd/system/earlyoom.service.d/10-koemaos.conf"' "$pkgbuild" \
    || fail "the PKGBUILD must install the drop-in in earlyoom.service.d/"
! grep -qx 'earlyoom' "$root/iso/packages.koema" || fail "earlyoom is in iso/packages.koema, the dependency brings it"
grep -q '^- `earlyoom`:' "$here/servicos.md" || fail "servicos.md has no line for earlyoom"
echo "memoria-cheia: ok"
