#!/bin/sh
# 42_koema-outro-linux: the entries it writes for a directory standing in for the mounted top level of
# a btrfs (no root, no mount), and its silence when os-prober is turned off.
# shellcheck disable=SC2016 # single quotes on purpose: the fixtures are literal text
set -eu
script=$(cd "$(dirname "$0")/.." && pwd)/42_koema-outro-linux
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
KOEMA_OUTRO_LINUX_TESTE=1
export KOEMA_OUTRO_LINUX_TESTE
# shellcheck disable=SC1090
. "$script"

fail() { echo "FAIL: $1" >&2; exit 1; }
uuid=aaaa-1111
# sv NAME [OS-RELEASE LINE]: a subvolume with a menu, and optionally an os-release
sv() {
    mkdir -p "$top/$1/boot/grub"
    echo "set timeout=1" > "$top/$1/boot/grub/grub.cfg"
    if [ $# -gt 1 ]; then mkdir -p "$top/$1/etc"; printf '%s\n' "$2" > "$top/$1/etc/os-release"; fi
}
run() { entries "$top" /dev/sda5 "$uuid" "${1:-}"; }
fresh() { top=$t/$1; mkdir -p "$top"; }

# none: no subvolume, and one without a menu
fresh nenhum
mkdir -p "$top/@home/etc"
[ -z "$(run)" ] || fail "nothing to list must print nothing"

# one, with its name from os-release (quoted value, extra fields around it)
fresh um
sv @ 'PRETTY_NAME="CachyOS Linux"'
out=$(run)
echo "$out" | grep -qF "menuentry 'CachyOS Linux (on /dev/sda5, subvolume @)'" || fail "title: $out"
echo "$out" | grep -qF "search --no-floppy --fs-uuid --set=root $uuid" || fail "search: $out"
echo "$out" | grep -qF 'configfile "/@/boot/grub/grub.cfg"' || fail "configfile: $out"
[ "$(echo "$out" | grep -c '^menuentry')" = 1 ] || fail "one entry expected"

# two, with different ids
fresh dois
sv @ 'PRETTY_NAME="One"'
sv @arch 'PRETTY_NAME=Two'
out=$(run)
[ "$(echo "$out" | grep -c '^menuentry')" = 2 ] || fail "two entries expected: $out"
echo "$out" | grep -qF "menuentry 'Two (on /dev/sda5, subvolume @arch)'" || fail "unquoted value: $out"
[ "$(echo "$out" | grep -o "'koema-outro-linux-[^']*'" | sort -u | wc -l)" = 2 ] || fail "ids must differ"

# spaces in the subvolume, quotes and a backslash in the name: the entry stays well formed
fresh espaco
sv 'my root' 'PRETTY_NAME="It'"'"'s \"odd\" $(x)"'
out=$(run)
echo "$out" | grep -qF 'configfile "/my root/boot/grub/grub.cfg"' || fail "space: $out"
echo "$out" | grep -q "^menuentry '[^']*' --class" || fail "title with a quote: $out"
echo "$out" | grep -qF "'koema-outro-linux-$uuid-my_root'" || fail "id: $out"

# a subvolume name GRUB cannot carry safely is skipped
fresh perigoso
sv 'a"b'
sv 'a$b'
[ -z "$(run)" ] || fail "unsafe names must be skipped"

# no os-release: the subvolume's name is the title; a symlink'd subvolume is not followed
fresh sem-osrelease
sv @
ln -s @ "$top/@link"
out=$(run)
echo "$out" | grep -qF "menuentry '@ (on /dev/sda5, subvolume @)'" || fail "fallback title: $out"
[ "$(echo "$out" | grep -c '^menuentry')" = 1 ] || fail "symlink must be skipped"

# os-release is text, never run
fresh nao-executa
sv @ 'PRETTY_NAME=x; touch '"$t"'/executou'
run > /dev/null
[ ! -e "$t/executou" ] || fail "os-release was executed"

# a system os-prober already listed is not listed again; another one is
fresh conhecido
sv @ 'PRETTY_NAME=Known'
sv @b 'PRETTY_NAME=New'
out=$(run '/dev/sda5@/@:Known:Linux:btrfs')
echo "$out" | grep -qF 'subvolume @)' && fail "already listed: $out"
echo "$out" | grep -qF 'subvolume @b)' || fail "the other one is missing: $out"

# a script of /etc/default/grub with os-prober off: nothing, success, even run as a program
out=$(GRUB_DISABLE_OS_PROBER=true KOEMA_OUTRO_LINUX_TESTE='' sh "$script")
[ -z "$out" ] || fail "os-prober off must print nothing"

echo "outro linux do grub: ok"
