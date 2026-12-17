#!/bin/sh
# The anaconda-webui-koema PKGBUILD builds the page from source with no network and applies our
# patches: every source has a fixed sum, every 000N-*.patch of the folder is listed with its own
# sha256, the frozen node_modules is the project's own archive, and prepare/build/package fetch nothing.
set -eu
cd "$(dirname "$0")/.."
grep -q SKIP PKGBUILD && { echo "a source has no sha256 (SKIP)" >&2; exit 1; }
for patch in 00*.patch; do
    sum=$(sha256sum "$patch" | cut -d" " -f1)
    grep -q "^ *$patch\$" PKGBUILD || { echo "PKGBUILD does not list $patch" >&2; exit 1; }
    grep -q "$sum" PKGBUILD || { echo "sha256 of $patch is stale in PKGBUILD" >&2; exit 1; }
done
grep -q 'patch -Np1 -F0 -i' PKGBUILD || { echo "prepare() does not apply the patches" >&2; exit 1; }
grep -q 'anaconda-webui-node-' PKGBUILD || { echo "the frozen node_modules of the project is not a source" >&2; exit 1; }
grep -q 'NODE_ENV=production' PKGBUILD || { echo "build() is not a production build" >&2; exit 1; }
# the functions of the PKGBUILD (from prepare() on) reach for nothing on the network
if sed -n '/^prepare()/,$p' PKGBUILD | grep -v '^ *#' | grep -E '(^|[^a-z-])(npm|npx|yarn|pnpm|curl|wget|pip|git +(clone|fetch|pull))( |$)'; then
    echo "prepare/build/package fetch something" >&2; exit 1
fi
echo "anaconda-webui-koema: patches listed and checksummed, sources fixed, no fetch while building: ok"
