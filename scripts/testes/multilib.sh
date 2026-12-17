#!/bin/sh
# Usage: scripts/testes/multilib.sh
# The 32-bit repository is on, in the image and on the installed system:
# 1. iso/pacman.conf (what the build reads): [koemaos], [core], [extra], [multilib] in this order, and
#    the three Arch repositories read the same pinned mirror line.
# 2. the block of customize_airootfs.sh on the pacman.conf of the pacman package, after koemaos.install
#    ran (the order of a build): [multilib] is on with its SigLevel, [multilib-testing] stays off, and a
#    later run of koemaos.install (an upgrade of that package) changes nothing.
# Nothing is built and nothing leaves the temporary folder.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "multilib: $*" >&2; exit 1; }

# 1. the build's pacman.conf
conf="$root/iso/pacman.conf"
order=$(grep -E '^\[[a-z]+\]$' "$conf" | tr -d '[]' | tr '\n' ' ')
[ "$order" = "options koemaos core extra multilib " ] || fail "iso/pacman.conf has the sections: $order"
for repo in core extra multilib; do
    [ "$(grep -A1 -x "\\[$repo\\]" "$conf" | tail -n 1)" = "Include = /profile/mirrorlist-archive" ] \
        || fail "[$repo] of iso/pacman.conf does not read /profile/mirrorlist-archive"
done
[ "$(grep -c '^Server' "$root/iso/mirrorlist-archive")" = 1 ] || fail "iso/mirrorlist-archive must have one Server line"
grep -q '^Server = .*/\$repo/os/\$arch$' "$root/iso/mirrorlist-archive" || fail "the mirror line must say \$repo"

# 2. the installed system: the stock file of the pacman package (the repository sections of Arch's
#    pacman.conf, as the packaging repository has them)
mkdir -p "$dir/etc"
cat > "$dir/etc/pacman.conf" <<'C'
[options]
HoldPkg     = pacman glibc
Architecture = auto
SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Optional

#[core-testing]
#Include = /etc/pacman.d/mirrorlist

[core]
Include = /etc/pacman.d/mirrorlist

#[extra-testing]
#Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

# If you want to run 32 bit applications on your x86_64 system,
# enable the multilib repositories as required here.

#[multilib-testing]
#Include = /etc/pacman.d/mirrorlist

#[multilib]
#Include = /etc/pacman.d/mirrorlist
C
cd "$dir"
# the install script first (it ran when the packages went in), then the block of the image
( . "$root/packaging/koemaos/koemaos.install"; _arch_sigs )
sed -n '/^# multilib: begin$/,/^# multilib: end$/p' "$root/iso/airootfs/root/customize_airootfs.sh" \
    | sed 's|^conf=.*|conf=etc/pacman.conf|' > block.sh
[ -s block.sh ] || fail "no multilib block in customize_airootfs.sh"
sh -eu block.sh

section() { awk -v h="[$1]" '$0 == h { on = 1; print; next } /^\[|^#\[/ { on = 0 } on && NF' etc/pacman.conf; }
for repo in core extra multilib; do
    [ "$(section "$repo" | grep -c '^SigLevel = Required DatabaseOptional$')" = 1 ] || fail "[$repo] must have the Arch SigLevel once"
    [ "$(section "$repo" | grep -c '^Include = /etc/pacman.d/mirrorlist$')" = 1 ] || fail "[$repo] must have its Include"
done
grep -qx '#\[multilib-testing\]' etc/pacman.conf || fail "[multilib-testing] must stay off"
[ "$(grep -c '^\[multilib\]' etc/pacman.conf)" = 1 ] || fail "[multilib] must be there once"
cp etc/pacman.conf before
( . "$root/packaging/koemaos/koemaos.install"; _arch_sigs )
cmp -s before etc/pacman.conf || fail "an upgrade of koemaos changed the file again"
echo "multilib: ok"
