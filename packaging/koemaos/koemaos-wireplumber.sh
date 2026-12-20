#!/bin/sh
# Usage: koemaos-wireplumber [FILE]   (FILE defaults to WirePlumber's ALSA monitor script)
# When another program asks for a sound card (the ReserveDevice1 release request), WirePlumber's
# ALSA monitor lets the card go without giving back the names of its outputs; when the card comes
# back its outputs get a new name (".2", ".3"...), the output the person chose is no longer found,
# and the system sound stays on another card until WirePlumber restarts. The busy state does give
# the names back, but it comes too late when the other program holds the card only briefly.
# This adds the missing line, removeDevice(parent, id), at the top of that handler, in place, after
# every install or upgrade of WirePlumber or of koemaos. Nothing is touched when the handler is not
# exactly the expected one (WirePlumber changed or fixed it): the hook never fails a transaction,
# and the line already there is left as it is. Takes effect at the next login.
f=${1:-/usr/share/wireplumber/scripts/monitors/alsa.lua}
[ -f "$f" ] || exit 0
grep -q '^function removeDevice *(parent, id)' "$f" || {
    echo "koemaos: $f has no removeDevice(parent, id); left as it is"
    exit 0
}
awk '
    { line[NR] = $0 }
    /^[ \t]*log:info *\("release requested"\)[ \t]*$/ { found++; at = NR }
    END {
        if (found != 1) exit 2
        if (line[at + 1] ~ /^[ \t]*removeDevice\(parent, id\)[ \t]*$/) exit 3
        if (line[at + 1] !~ /^[ \t]*parent:store_managed_object\(id, nil\)[ \t]*$/) exit 2
        indent = line[at + 1]; sub(/[^ \t].*$/, "", indent)
        for (i = 1; i <= NR; i++) {
            print line[i]
            if (i == at) print indent "removeDevice(parent, id)"
        }
    }' "$f" > "$f.koemaos"
case $? in
    0) chmod 644 "$f.koemaos" && mv -f "$f.koemaos" "$f" ;;
    3) rm -f "$f.koemaos" ;;
    *) rm -f "$f.koemaos"; echo "koemaos: the release handler of $f is not the expected one; left as it is" ;;
esac
exit 0
