#!/bin/sh
# The PAM service file of koema-lock: only auth lines, each well formed, the only one including
# system-auth (where pam_faillock lives).
set -eu
f=$(cd "$(dirname "$0")/.." && pwd)/koema-lock.pam
grep -qx '#%PAM-1.0' "$f"
body=$(grep -v '^[[:space:]]*\(#\|$\)' "$f")
[ "$(echo "$body" | wc -l)" = 1 ]
echo "$body" | awk '$1 == "auth" && $2 == "include" && $3 == "system-auth" && NF == 3 { ok = 1 } END { exit !ok }'
echo "pam do koema-lock: ok"
