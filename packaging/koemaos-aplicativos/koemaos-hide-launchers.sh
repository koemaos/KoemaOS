#!/bin/sh
# Launchers of dependencies that are noise in the Menu Iniciar; the shell hides
# what has NoDisplay=true. Foot's "Foot Client" and "Foot Server" (foot itself stays); v4l-utils'
# two Qt tools (the package comes with gstreamer, nobody asked for them); Vim (kept as a terminal
# editor, its entry is not needed); the web page CUPS opens (the Impressoras page of the Painel replaces
# it; avahi's Arch package has no launcher); hwloc's lstopo (a diagnostic tool, not an application). Run after every install or upgrade of those packages, since the
# package brings the files back as upstream wrote them (the hook's Targets are this same list).
# NoDisplay goes right under [Desktop Entry]: at the end of the file a [Desktop Action] group
# could take the key.
for f in footclient foot-server qv4l2 qvidcap vim cups lstopo; do
    file=/usr/share/applications/$f.desktop
    [ -f "$file" ] || continue
    grep -q '^NoDisplay=true' "$file" || sed -i 's/^\[Desktop Entry\]$/&\nNoDisplay=true/' "$file"
done
