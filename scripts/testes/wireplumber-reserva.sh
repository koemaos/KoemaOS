#!/bin/sh
# Usage: scripts/testes/wireplumber-reserva.sh
# The koemaos hook script that adds removeDevice(parent, id) to WirePlumber's release handler:
# 1. the expected handler gets the line once, with the indentation of the line after it;
# 2. a second run changes nothing;
# 3. a handler that is not the expected one, a file with no removeDevice and a missing file are left
#    as they are, and the script always exits 0 (it must never fail a pacman transaction).
# Nothing leaves the temporary folder.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
script="$root/packaging/koemaos/koemaos-wireplumber.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "wireplumber-reserva: $*" >&2; exit 1; }

# the shape of the handler in WirePlumber's monitors/alsa.lua
cat > "$dir/alsa.lua" <<'L'
function removeDevice(parent, id)
end

function prepareDevice(parent, id, obj_type, factory, properties)
    rd:connect("release-requested", function (rd)
        log:info("release requested")
        parent:store_managed_object(id, nil)
        rd:call("release")
    end)
end
L
cat > "$dir/expected.lua" <<'L'
function removeDevice(parent, id)
end

function prepareDevice(parent, id, obj_type, factory, properties)
    rd:connect("release-requested", function (rd)
        log:info("release requested")
        removeDevice(parent, id)
        parent:store_managed_object(id, nil)
        rd:call("release")
    end)
end
L

cp "$dir/alsa.lua" "$dir/orig.lua"

# 1. patched
out=$(sh "$script" "$dir/alsa.lua") || fail "the script failed on the expected handler"
[ -z "$out" ] || fail "the script said something on the expected handler: $out"
cmp -s "$dir/alsa.lua" "$dir/expected.lua" || fail "the handler is not patched as expected: $(diff "$dir/expected.lua" "$dir/alsa.lua")"
[ "$(stat -c %a "$dir/alsa.lua")" = 644 ] || fail "the patched file is not 644"
[ ! -e "$dir/alsa.lua.koemaos" ] || fail "the temporary file stayed"

# 2. a second run changes nothing
sh "$script" "$dir/alsa.lua" >/dev/null || fail "the second run failed"
cmp -s "$dir/alsa.lua" "$dir/expected.lua" || fail "the second run changed the file"

# 3. left as they are
sed 's/parent:store_managed_object(id, nil)/parent:store_managed_object(id, nil, true)/' "$dir/expected.lua" \
    | grep -v '^        removeDevice(parent, id)$' > "$dir/changed.lua"
cp "$dir/changed.lua" "$dir/changed.orig"
out=$(sh "$script" "$dir/changed.lua") || fail "the script failed on a changed handler"
cmp -s "$dir/changed.lua" "$dir/changed.orig" || fail "a changed handler was touched"
case $out in *"not the expected one"*) ;; *) fail "a changed handler gave no notice: $out" ;; esac

sed '/log:info("release requested")/p' "$dir/orig.lua" > "$dir/twice.lua"
cp "$dir/twice.lua" "$dir/twice.orig"
sh "$script" "$dir/twice.lua" >/dev/null || fail "the script failed on two handlers"
cmp -s "$dir/twice.lua" "$dir/twice.orig" || fail "a file with two release handlers was touched"

grep -v '^function removeDevice' "$dir/expected.lua" | grep -v 'removeDevice(parent, id)' > "$dir/none.lua"
cp "$dir/none.lua" "$dir/none.orig"
out=$(sh "$script" "$dir/none.lua") || fail "the script failed on a file with no removeDevice"
cmp -s "$dir/none.lua" "$dir/none.orig" || fail "a file with no removeDevice was touched"
case $out in *"no removeDevice"*) ;; *) fail "a file with no removeDevice gave no notice: $out" ;; esac

sh "$script" "$dir/missing.lua" >/dev/null || fail "the script failed on a missing file"
[ ! -e "$dir/missing.lua" ] || fail "the script made a missing file"

# the hook runs this script after WirePlumber's file and after koemaos itself
hook="$root/packaging/koemaos/koemaos-wireplumber.hook"
grep -qx 'Target = usr/share/wireplumber/scripts/monitors/alsa.lua' "$hook" || fail "the hook does not watch alsa.lua"
grep -qx 'Target = koemaos' "$hook" || fail "the hook does not run when koemaos is installed"
grep -qx 'Exec = /usr/share/libalpm/scripts/koemaos-wireplumber' "$hook" || fail "the hook runs another script"
echo "wireplumber-reserva: ok"
