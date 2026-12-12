#!/bin/sh
# Usage: scripts/testes/entregar-iso.sh
# Tries scripts/entregar-iso.sh and scripts/check-iso-keyring.sh with throwaway keys (no passphrase)
# and tiny stand-in images: an ISO (bsdtar) whose arch/x86_64/airootfs.sfs is a small ext4 file
# system (mkfs.ext4 -d; this machine may have no mksquashfs, and 7z reads both the same way).
# The scripts run from a copy of themselves in a throwaway git repository whose committed keyring
# is the throwaway one, so no test hook exists in them. Nothing of the real key or cache is used.
# Needs docker (image koema-pacote:arch), 7z, bsdtar, mkfs.ext4, git.
set -eu

repo_root=$(cd "$(dirname "$0")/../.." && pwd -P)
W=$(mktemp -d "${XDG_CACHE_HOME:-$HOME/.cache}/koema/teste-entrega.XXXXXX")
trap 'rm -rf "$W"' EXIT
ok=0; failed=0
check() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok + 1)); echo "ok   $d"; else failed=$((failed + 1)); echo "FAIL $d"; fi; }
# refuses <description> <exit code> <text of the message> <image> [key folder]
refuses() {
    d=$1; rc=$2; msg=$3; img=$4; home=${5:-$W/gh}
    set +e; out=$(XDG_CACHE_HOME="$W/xdg" KOEMA_GNUPGHOME="$home" sh "$W/root/scripts/entregar-iso.sh" "$img" 2>&1 </dev/null); got=$?; set -e
    if [ "$got" = "$rc" ] && printf '%s' "$out" | grep -q "$msg" && [ ! -e "$img.sig" ] && [ ! -e "$img.sha256" ] \
        && [ -z "$(ls "$(dirname "$img")" | grep novo || true)" ]; then
        ok=$((ok + 1)); echo "ok   $d"
    else
        failed=$((failed + 1)); echo "FAIL $d (exit $got): $out"
    fi
}

# --- keys: a certify-only primary with a signing subkey; gh holds only the subkey (sec#); outra is another key
mkdir -p "$W/k"
docker run --rm --network none --user "$(id -u):$(id -g)" --tmpfs /tmp:mode=1777 -e HOME=/tmp -v "$W:/w" koema-pacote:arch sh -euc '
g() { gpg --batch --pinentry-mode loopback --passphrase "" "$@" 2>/dev/null; }
export GNUPGHOME=/tmp/full; mkdir -m 700 $GNUPGHOME
g --quick-generate-key "entrega <entrega@koema.invalid>" ed25519 cert never
PRIM=$(gpg --with-colons --list-keys entrega@koema.invalid | awk -F: "/^fpr/ {print \$10; exit}")
g --quick-add-key "$PRIM" ed25519 sign 2y
gpg --armor --export "$PRIM" > /w/k/koemaos.gpg; echo "$PRIM:4:" > /w/k/koemaos-trusted; : > /w/k/koemaos-revoked
echo "$PRIM" > /w/k/chave-de-assinatura
mkdir -m 700 /w/gh /w/outra /w/completa
g --export-secret-subkeys "$PRIM" | GNUPGHOME=/w/gh gpg --batch --pinentry-mode loopback --passphrase "" --import 2>/dev/null
g --export-secret-keys "$PRIM" | GNUPGHOME=/w/completa gpg --batch --pinentry-mode loopback --passphrase "" --import 2>/dev/null
GNUPGHOME=/w/outra g --quick-generate-key "outra <outra@koema.invalid>" ed25519 cert never
O=$(GNUPGHOME=/w/outra gpg --with-colons --list-keys outra@koema.invalid | awk -F: "/^fpr/ {print \$10; exit}")
GNUPGHOME=/w/outra g --quick-add-key "$O" ed25519 sign 2y
mkdir /w/kteste; GNUPGHOME=/w/outra gpg --armor --export "$O" > /w/kteste/koemaos.gpg; echo "$O:4:" > /w/kteste/koemaos-trusted; : > /w/kteste/koemaos-revoked'

# --- the scripts, in a repository whose committed keyring is the throwaway one
mkdir -p "$W/root/scripts" "$W/root/packaging/koemaos-keyring"
cp "$repo_root/scripts/entregar-iso.sh" "$repo_root/scripts/check-iso-keyring.sh" "$W/root/scripts/"
cp "$W/k/"* "$W/root/packaging/koemaos-keyring/"
git -C "$W/root" init -q
git -C "$W/root" add -A
git -C "$W/root" -c user.name=t -c user.email=t@teste.invalid -c commit.gpgsign=false commit -qm t

# --- images: mkiso <file> <label> <keyring folder> <os-release ID> [brave] [serial]
mkiso() {
    f=$1; label=$2; kr=$3; id=$4; shift 4
    t="$W/t"; rm -rf "$t"; mkdir -p "$t/root/usr/share/pacman/keyrings" "$t/root/usr/lib" "$t/iso/arch/x86_64"
    cp "$kr/koemaos.gpg" "$kr/koemaos-trusted" "$kr/koemaos-revoked" "$t/root/usr/share/pacman/keyrings/"
    if [ "$id" = koemaos ]; then printf 'NAME="KoemaOS"\nPRETTY_NAME="KoemaOS"\nID=koemaos\nID_LIKE=arch\n' > "$t/root/usr/lib/os-release"
    else printf 'NAME="Arch Linux"\nID=arch\n' > "$t/root/usr/lib/os-release"; fi
    for extra in "$@"; do
        case "$extra" in
            brave) mkdir -p "$t/root/var/lib/pacman/local/brave-origin-1-1"; echo x > "$t/root/var/lib/pacman/local/brave-origin-1-1/desc" ;;
            serial) mkdir -p "$t/root/etc/systemd/system/serial-getty@ttyS0.service.d"; echo x > "$t/root/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf" ;;
        esac
    done
    truncate -s 8M "$t/iso/arch/x86_64/airootfs.sfs"
    mkfs.ext4 -q -d "$t/root" "$t/iso/arch/x86_64/airootfs.sfs"
    mkdir -p "$(dirname "$f")"
    bsdtar -cf "$f" --format iso9660 --options "volume-id=$label" -C "$t/iso" arch
}
N=koemaos-2026.12.12-x86_64.iso
mkiso "$W/boa/$N" KOEMAOS_202612 "$W/k" koemaos
mkiso "$W/nome/archlinux-2026.12.12-x86_64.iso" KOEMAOS_202612 "$W/k" koemaos
mkiso "$W/nomeserial/koemaos-serial-2026.12.12-x86_64.iso" KOEMAOS_202612 "$W/k" koemaos
mkiso "$W/rotulo/$N" ARCH_202612 "$W/k" koemaos
mkiso "$W/chave/$N" KOEMAOS_202612 "$W/kteste" koemaos
mkiso "$W/os/$N" KOEMAOS_202612 "$W/k" arch
mkiso "$W/brave/$N" KOEMAOS_202612 "$W/k" koemaos brave
mkiso "$W/serial/$N" KOEMAOS_202612 "$W/k" koemaos serial
mkiso "$W/chaves/$N" KOEMAOS_202612 "$W/k" koemaos
mkiso "$W/completa/$N" KOEMAOS_202612 "$W/k" koemaos

# --- check-iso-keyring.sh alone
check "check-iso-keyring: the image with the committed keyring passes" env XDG_CACHE_HOME="$W/xdg" sh "$W/root/scripts/check-iso-keyring.sh" "$W/boa/$N"
check "check-iso-keyring: the image with another keyring is refused" sh -c "! XDG_CACHE_HOME='$W/xdg' sh '$W/root/scripts/check-iso-keyring.sh' '$W/chave/$N'"

# --- the refusals: nothing is written beside the image
refuses "an old name (archlinux-...)" 1 "its name is not" "$W/nome/archlinux-2026.12.12-x86_64.iso"
refuses "the name of a --serial image" 1 "its name is not" "$W/nomeserial/koemaos-serial-2026.12.12-x86_64.iso"
refuses "the volume label of Arch" 1 "volume label" "$W/rotulo/$N"
refuses "the keyring of another key (a test key)" 1 "is not the committed one" "$W/chave/$N"
refuses "an os-release that does not say KoemaOS" 1 "os-release" "$W/os/$N"
refuses "the Brave package inside" 1 "Brave" "$W/brave/$N"
refuses "a --serial image under the normal name" 1 "serial" "$W/serial/$N"
refuses "a key folder with another key" 2 "does not hold the expected key" "$W/chaves/$N" "$W/outra"
refuses "a key folder with the primary's secret part" 2 "must stay offline" "$W/completa/$N" "$W/completa"
chmod 755 "$W/gh"
refuses "a key folder others can read" 2 "mode 700" "$W/chaves/$N"
chmod 700 "$W/gh"

# --- the good image
check "the good image is signed" env XDG_CACHE_HOME="$W/xdg" KOEMA_GNUPGHOME="$W/gh" sh "$W/root/scripts/entregar-iso.sh" "$W/boa/$N"
check "sha256sum -c passes beside the image, with the bare file name" sh -c "cd '$W/boa' && sha256sum -c '$N.sha256' && [ \"\$(cut -c67- '$N.sha256')\" = '$N' ]"
check "the signature verifies with only the committed public keys" docker run --rm --network none --user "$(id -u):$(id -g)" \
    --tmpfs /tmp:mode=1777 -e HOME=/tmp -v "$W:/w:ro" koema-pacote:arch sh -ec "
    gpg --batch --quiet --import /w/k/koemaos.gpg; gpg --batch --verify /w/boa/$N.sig /w/boa/$N"
check "nothing else is left beside the image or in the cache" sh -c "[ \"\$(ls '$W/boa' | wc -l)\" = 3 ] && [ -z \"\$(ls '$W/xdg/koema/iso')\" ]"
echo x >> "$W/boa/$N"
check "a changed image no longer matches the sum" sh -c "cd '$W/boa' && ! sha256sum -c '$N.sha256'"

echo "== $ok ok, $failed failed"
[ "$failed" = 0 ]
