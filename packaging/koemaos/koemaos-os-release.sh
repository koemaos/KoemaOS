#!/bin/sh
# The name of the system. /usr/lib/os-release belongs to Arch's filesystem package, which puts its
# own back on every upgrade of it (the hook runs after that too); a package cannot own a file
# another one owns, so the koemaos package keeps its copy in /usr/share/koemaos and this puts it
# in place. /etc/os-release is the symlink to /usr/lib/os-release, and the console login
# (/etc/issue) takes the name from it.
install -m644 /usr/share/koemaos/os-release /usr/lib/os-release.new &&
    mv -f /usr/lib/os-release.new /usr/lib/os-release
