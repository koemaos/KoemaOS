#!/bin/sh
# The koemaos install script says the Arch SigLevel in [core], [extra] and [multilib] (once only),
# on the pacman.conf the installer leaves ([koemaos] before [core]); a SigLevel already there stays.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/etc"
cat > "$dir/etc/pacman.conf" <<'C'
[options]
SigLevel    = Required DatabaseOptional

[koemaos]
SigLevel = Required
Server = https://repo.koemaos.com.br/$arch

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
SigLevel = Optional
Include = /etc/pacman.d/mirrorlist

#[multilib-testing]
#Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
C
cd "$dir"
. "$here/koemaos.install"
_arch_sigs; _arch_sigs
[ "$(grep -c '^SigLevel' etc/pacman.conf)" = 5 ]
grep -A1 '^\[core\]' etc/pacman.conf | tail -1 | grep -qx 'SigLevel = Required DatabaseOptional'
grep -A1 '^\[extra\]' etc/pacman.conf | tail -1 | grep -qx 'SigLevel = Optional'
grep -A1 '^\[multilib\]' etc/pacman.conf | tail -1 | grep -qx 'SigLevel = Required DatabaseOptional'
grep -A1 '^\[koemaos\]' etc/pacman.conf | tail -1 | grep -qx 'SigLevel = Required'
echo "pacman sigs: ok"
