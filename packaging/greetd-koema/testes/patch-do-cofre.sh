#!/bin/sh
# The greetd-koema PKGBUILD carries the patch that gives pam_gnome_keyring a runtime
# directory, and its sha256 is the file's (a stale one fails makepkg far from here).
set -eu
cd "$(dirname "$0")/.."
patch=0002-give-the-keyring-a-runtime-dir-for-the-password-change.patch
sum=$(sha256sum "$patch" | cut -d" " -f1)
grep -q "$patch" PKGBUILD || { echo "PKGBUILD does not list $patch" >&2; exit 1; }
grep -q "$sum" PKGBUILD || { echo "sha256 of $patch is stale in PKGBUILD" >&2; exit 1; }
grep -q "patch -Np1 -i ../$patch" PKGBUILD || { echo "prepare() does not apply $patch" >&2; exit 1; }
grep -q "XDG_RUNTIME_DIR=" "$patch" || { echo "$patch no longer sets XDG_RUNTIME_DIR" >&2; exit 1; }
echo "greetd-koema: patch 0002 listed, checksummed and applied: ok"
