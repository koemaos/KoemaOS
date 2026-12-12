#!/bin/sh
# O script de instalação do koemaos num system-auth com a parte password como o Arch a entrega
# (vista na VM em 2026-12-07):
# liga uma vez só, e desliga deixando o arquivo como era.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/etc/pam.d"
cat > "$dir/etc/pam.d/system-auth" <<'PAM'
#%PAM-1.0

auth       required                    pam_faillock.so      preauth
-auth      [success=2 default=ignore]  pam_systemd_home.so
auth       [success=1 default=bad]     pam_unix.so          try_first_pass nullok
auth       [default=die]               pam_faillock.so      authfail
auth       optional                    pam_permit.so
auth       required                    pam_env.so
auth       required                    pam_faillock.so      authsucc

-account   [success=1 default=ignore]  pam_systemd_home.so
account    required                    pam_unix.so
account    optional                    pam_permit.so
account    required                    pam_time.so

-password  [success=1 default=ignore]  pam_systemd_home.so
password   required                    pam_unix.so          try_first_pass nullok shadow
password   optional                    pam_permit.so

-session   optional                    pam_systemd_home.so
session    required                    pam_limits.so
session    required                    pam_unix.so
session    optional                    pam_permit.so
PAM
cp "$dir/etc/pam.d/system-auth" "$dir/original"
cd "$dir"
. "$here/koemaos.install"
post_install; post_upgrade
[ "$(grep -c pam_pwquality etc/pam.d/system-auth)" = 1 ]
# the rule comes right before the first password line, and pam_unix takes its password
grep -A1 pam_pwquality etc/pam.d/system-auth | tail -1 | grep -q '^-password.*pam_systemd_home'
grep -q '^password.*pam_unix.so use_authtok *try_first_pass nullok shadow' etc/pam.d/system-auth
[ "$(grep -c use_authtok etc/pam.d/system-auth)" = 1 ]
# The vault's password line, once, right after pam_unix in the password part
[ "$(grep -c pam_gnome_keyring etc/pam.d/system-auth)" = 1 ]
grep -A1 '^password.*pam_unix' etc/pam.d/system-auth | tail -1 | grep -q '^-password.*pam_gnome_keyring.so'
post_remove
cmp etc/pam.d/system-auth original
echo "pam da senha fraca: ok"
