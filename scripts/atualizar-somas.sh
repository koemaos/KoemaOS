#!/bin/sh
# Usage: scripts/atualizar-somas.sh <version of the KoemaDE release, e.g. 0.1.0>
# Points the seven packages that build KoemaDE's code at its release tarball (the tag v<version> of
# github.com/koemaos/KoemaDE): sets pkgver, goes back to pkgrel=1 and fills the checksum of the
# downloaded tarball (updpkgsums, from pacman-contrib). The tag must exist.
set -eu

version=${1:?usage: atualizar-somas.sh <KoemaDE version, e.g. 0.1.0>}
root=$(cd "$(dirname "$0")/.." && pwd)

for name in koema-comp koema-shell koema-painel koema-loja koema-login koema-lock koema-hw; do
    sed -i "s/^pkgver=.*/pkgver=$version/; s/^pkgrel=.*/pkgrel=1/" "$root/packaging/$name/PKGBUILD"
    (cd "$root/packaging/$name" && updpkgsums)
done
