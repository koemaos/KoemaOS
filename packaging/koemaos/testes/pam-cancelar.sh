#!/bin/sh
# Closing the password question three times must not lock the account, and a wrong password must
# still count: the auth part of system-auth as Arch delivers it, changed by the install script, run by
# PAM itself from a folder of the test, with pam_faillock's records there. No password is asked or
# given, and neither the system's files nor its records are touched.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/etc/pam.d" "$dir/conf" "$dir/marks"
cat > "$dir/etc/pam.d/system-auth" <<'PAM'
auth       required                    pam_faillock.so      preauth
auth       [success=1 default=bad]     pam_unix.so          try_first_pass nullok
auth       [default=die]               pam_faillock.so      authfail
auth       optional                    pam_permit.so
PAM
# service name -> the file as it is now, the records in the test's folder
keep() { sed "/pam_faillock/s|\$| dir=$dir/marks|" "$dir/etc/pam.d/system-auth" > "$dir/conf/$1"; }
keep before
cd "$dir"
. "$here/koemaos.install"
_cancel_on; _cancel_on
keep closed
# a wrong password, without giving one: the module that answers what it is told
keep wrong; sed -i 's/pam_unix\.so .*/pam_debug.so auth=auth_err/' conf/wrong
python3 -I - "$dir" <<'PY'
import ctypes, os, pwd, sys
root = sys.argv[1]
pam = ctypes.CDLL("libpam.so.0")
CONV = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)
class Conv(ctypes.Structure):
    _fields_ = [("conv", CONV), ("data", ctypes.c_void_p)]
closed = CONV(lambda *_: 19)  # PAM_CONV_ERR: whoever was asked went away
user = pwd.getpwuid(os.getuid()).pw_name.encode()

def marks(service):
    """How many failures pam_faillock wrote in three tries of `service` (a record is 64 bytes)."""
    for _ in range(3):
        handle, conv = ctypes.c_void_p(), Conv(closed, None)
        assert pam.pam_start_confdir(service, user, ctypes.byref(conv), f"{root}/conf".encode(), ctypes.byref(handle)) == 0
        pam.pam_set_item(handle, 10, None)  # PAM_FAIL_DELAY
        assert pam.pam_authenticate(handle, 0) != 0, "nobody is let in"
        pam.pam_end(handle, 0)
    path = os.path.join(root.encode(), b"marks", user)
    size = os.path.getsize(path) if os.path.exists(path) else 0
    if size:
        os.remove(path)
    return size // 64

assert marks(b"before") == 3, "the test sees the fault it is about"
assert marks(b"closed") == 0, "closing the question counted as a wrong password"
assert marks(b"wrong") == 3, "a wrong password has to count"
PY
echo "senha cancelada: ok"
