#!/bin/sh
# Usage: scripts/testes/publicar-repo.sh
# Tries scripts/publicar-repo.sh against a local S3-compatible server (rclone serve s3, in a
# container) with throwaway keys and tiny packages, one of them with an epoch (a : in its file
# name). The "public address" is a plain web server over the bucket's folder, and the client is a
# clean Arch container with pacman that trusts only the throwaway keyring. The script runs from a
# copy of itself beside a keyring folder of the throwaway key, so it has no test key of its own.
# What this cannot show: the cache of Cloudflare and the custom domain.
# Needs docker (koema-pacote:arch, archlinux:base, rclone/rclone), curl, python3.
set -eu

repo_root=$(cd "$(dirname "$0")/../.." && pwd -P)
W=$(mktemp -d "${XDG_CACHE_HOME:-$HOME/.cache}/koema/teste-publicar.XXXXXX")
S3PORT=18333; WEBPORT=18334; cname="koema-teste-s3-$$"; web=
cleanup() { [ -z "${MANTER:-}" ] || { echo "kept: $W"; return; }; docker rm -f "$cname" >/dev/null 2>&1 || true; [ -z "$web" ] || kill "$web" 2>/dev/null || true; rm -rf "$W"; }
trap cleanup EXIT
ok=0; failed=0
check() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok=$((ok + 1)); echo "ok   $d"; else failed=$((failed + 1)); echo "FAIL $d"; fi; }

# --- keys, packages and three repositories (v1, v2, v3), all in one container without network
docker run --rm --network none --user "$(id -u):$(id -g)" --tmpfs /tmp:mode=1777,exec -e HOME=/tmp -v "$W:/w" koema-pacote:arch sh -euc '
g() { gpg --batch --pinentry-mode loopback --passphrase "" "$@" 2>/dev/null; }
export GNUPGHOME=/tmp/g; mkdir -m 700 $GNUPGHOME
g --quick-generate-key "publicar <publicar@koema.invalid>" ed25519 cert never
PRIM=$(gpg --with-colons --list-keys publicar@koema.invalid | awk -F: "/^fpr/ {print \$10; exit}")
g --quick-add-key "$PRIM" ed25519 sign 2y
S=$(gpg --with-colons --list-keys "$PRIM" | awk -F: "\$1==\"sub\" {t=1} \$1==\"fpr\"&&t {print \$10; t=0}")
mkdir -p /w/kr /w/pkgs
gpg --armor --export "$PRIM" > /w/kr/koemaos.gpg; echo "$PRIM:4:" > /w/kr/koemaos-trusted; : > /w/kr/koemaos-revoked; echo "$PRIM" > /w/kr/chave-de-assinatura
mk() { # mk <name> <version> [epoch] [text]
    d=/tmp/p-$1-$2-${4:-x}; mkdir -p $d
    { printf "pkgname=%s\npkgver=%s\npkgrel=1\n" "$1" "$2"; [ -z "${3:-}" ] || echo "epoch=$3"
      printf "arch=(any)\npackage() { mkdir -p \"\$pkgdir/usr/share/%s\"; echo %s > \"\$pkgdir/usr/share/%s/v\"; }\n" "$1" "${4:-$2}" "$1"; } > $d/PKGBUILD
    (cd $d && PKGDEST=${5:-/w/pkgs} BUILDDIR=/tmp/b makepkg --nodeps >/dev/null 2>&1)
}
mk prova-a 1; mk prova-a 2; mk prova-a 3; mk prova-b 1; mk epoca 1 1
mkdir /w/outro; mk prova-b 1 "" outro /w/outro
repo() { # repo <folder> <package file>...
    dir=$1; shift; mkdir -p "$dir"
    for p in "$@"; do cp "$p" "$dir/"; g --detach-sign --no-armor --local-user "$S!" "$dir/$(basename "$p")"; done
    (cd "$dir" && repo-add --sign --key "$S!" koemaos.db.tar.gz ./*.pkg.tar.zst >/dev/null 2>&1)
}
B=/w/pkgs/prova-b-1-1-any.pkg.tar.zst; E=$(ls /w/pkgs/epoca-*)
repo /w/v1 /w/pkgs/prova-a-1-1-any.pkg.tar.zst $B "$E"
repo /w/v2 /w/pkgs/prova-a-2-1-any.pkg.tar.zst $B "$E"
repo /w/v3 /w/pkgs/prova-a-3-1-any.pkg.tar.zst $B "$E"
repo /w/v4 /w/pkgs/prova-a-3-1-any.pkg.tar.zst /w/outro/prova-b-1-1-any.pkg.tar.zst "$E"'
fpr=$(cat "$W/kr/chave-de-assinatura")
ls "$W/v1" | grep -q ':' || { echo "the package with an epoch has no : in its name" >&2; exit 1; }

# --- the script beside the throwaway keyring; the cache; the bucket
mkdir -p "$W/root/scripts" "$W/root/packaging/koemaos-keyring" "$W/xdg/koema" "$W/s3/koemaos"
cp "$repo_root/scripts/publicar-repo.sh" "$W/root/scripts/"
cp "$W/kr/"* "$W/root/packaging/koemaos-keyring/"
docker run -d --name "$cname" --network host --user "$(id -u):$(id -g)" -v "$W/s3:/data" rclone/rclone:latest \
    serve s3 --addr "127.0.0.1:$S3PORT" --auth-key "CHAVEDETESTE,SEGREDODETESTE" /data >/dev/null
python3 -m http.server "$WEBPORT" --bind 127.0.0.1 --directory "$W/s3/koemaos" >/dev/null 2>&1 &
web=$!
printf 'bucket=koemaos\nchave=CHAVEDETESTE\nsegredo=SEGREDODETESTE\nendpoint=http://127.0.0.1:%s\npublico=http://127.0.0.1:%s\n' "$S3PORT" "$WEBPORT" > "$W/r2.conf"
chmod 600 "$W/r2.conf"
for _ in $(seq 30); do curl -s -o /dev/null "http://127.0.0.1:$S3PORT/" && break; sleep 0.5; done

usar() { # usar <version> [previous version]: that repository becomes repo (and the previous one repo.anterior)
    rm -rf "$W/xdg/koema/repo" "$W/xdg/koema/repo.anterior"
    mkdir -p "$W/xdg/koema/repo"; cp -a "$W/$1" "$W/xdg/koema/repo/x86_64"; echo "real $fpr" > "$W/xdg/koema/repo/.kind"
    [ -z "${2:-}" ] || { mkdir -p "$W/xdg/koema/repo.anterior"; cp -a "$W/$2" "$W/xdg/koema/repo.anterior/x86_64"; echo "real $fpr" > "$W/xdg/koema/repo.anterior/.kind"; }
}
pub() { XDG_CACHE_HOME="$W/xdg" KOEMA_R2_CONF="$W/r2.conf" sh "$W/root/scripts/publicar-repo.sh" "$@" > "$W/out.log" 2>&1; }
no_bucket() { ls "$W/s3/koemaos/x86_64" 2>/dev/null | sort | tr '\n' ' '; }
# cliente <version of prova-a expected>: a clean pacman syncs, downloads every package it is told of, and sees that version
cliente() {
    docker run --rm --network host -e V="$1" -e URL="http://127.0.0.1:$WEBPORT" -v "$W/kr:/kr:ro" archlinux:base sh -ec '
        pacman-key --init >/dev/null 2>&1
        cp /kr/koemaos.gpg /kr/koemaos-trusted /kr/koemaos-revoked /usr/share/pacman/keyrings/
        pacman-key --populate koemaos >/dev/null 2>&1
        printf "[options]\nArchitecture = auto\nSigLevel = Required DatabaseRequired\n[koemaos]\nServer = %s/\$arch\n" "$URL" > /tmp/p.conf
        mkdir /tmp/c; pacman --config /tmp/p.conf -Sy >/dev/null
        pacman --config /tmp/p.conf --cachedir /tmp/c -Swdd --noconfirm $(pacman --config /tmp/p.conf -Sl koemaos | awk "{print \$2}") >/dev/null
        pacman --config /tmp/p.conf -Si prova-a | grep -q "^Vers.* $V-1\$"
        ls /tmp/c | grep -q "^epoca-1:1-1-any.pkg.tar.zst\$"'
}

# --- refusals and the rehearsal
usar v1
echo "test x" > "$W/xdg/koema/repo/.kind"
check "a repository not marked real: refused" sh -c "! XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q . || XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q 'not marked real'"
usar v1
chmod 644 "$W/r2.conf"
check "a key file others can read: refused" sh -c "XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' 2>&1 | grep -q 'mode 600'"
chmod 600 "$W/r2.conf"
check "the rehearsal runs" pub
check "the rehearsal names what it would send and says nothing was sent" sh -c "grep -q 'prova-a-1-1-any.pkg.tar.zst' '$W/out.log' && grep -q 'nothing was sent' '$W/out.log'"
check "the rehearsal wrote nothing in the bucket" test -z "$(no_bucket)"

# --- the first sending
check "v1 is sent and the public address verifies" sh -c "XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q '^verified at'"
check "a client gets v1 (the package with an epoch too)" cliente 1
check "the bucket has the database as real objects and no .tar.gz" sh -c "cd '$W/s3/koemaos/x86_64' && [ -f koemaos.db ] && [ ! -L koemaos.db ] && [ -f koemaos.db.sig ] && ! ls | grep -q 'tar.gz'"
check "sending again changes nothing" sh -c "XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q 'to send (packages and signatures): 0'"

# --- v2, stopped at each boundary: a client always finds a whole repository
usar v2 v1
check "v2 stopped before the database: the run says so" sh -c "! KOEMA_PUBLICAR_PARAR_ANTES_DO_BANCO=1 XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar >/dev/null 2>&1"
check "  the new package is there, and a client still gets v1, whole" sh -c "[ -f '$W/s3/koemaos/x86_64/prova-a-2-1-any.pkg.tar.zst' ]"
check "  (client)" cliente 1
check "v2 run again, stopped before the deletion" sh -c "! KOEMA_PUBLICAR_PARAR_ANTES_DE_APAGAR=1 XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar >/dev/null 2>&1"
check "  a client gets v2" cliente 2
check "v2 run to the end" sh -c "XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q '^verified at'"
check "  the package of the previous repository (v1) is kept" test -f "$W/s3/koemaos/x86_64/prova-a-1-1-any.pkg.tar.zst"

# --- v3: what is in neither repo nor repo.anterior goes
usar v3 v2
check "v3 is sent" sh -c "XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q '^verified at'"
check "  prova-a 1 and its signature were deleted, prova-a 2 kept" sh -c "cd '$W/s3/koemaos/x86_64' && [ ! -e prova-a-1-1-any.pkg.tar.zst ] && [ ! -e prova-a-1-1-any.pkg.tar.zst.sig ] && [ -f prova-a-2-1-any.pkg.tar.zst ]"
check "  a client gets v3" cliente 3

# --- the same name with other bytes
usar v4 v3
antes=$(no_bucket; md5sum "$W/s3/koemaos/x86_64/koemaos.db" | cut -c1-32)
check "a package of the same name with other bytes: refused" sh -c "XDG_CACHE_HOME='$W/xdg' KOEMA_R2_CONF='$W/r2.conf' sh '$W/root/scripts/publicar-repo.sh' --enviar 2>&1 | grep -q 'REFUSED: prova-b-1-1-any.pkg.tar.zst'"
check "  and the bucket is as it was" test "$antes" = "$(no_bucket; md5sum "$W/s3/koemaos/x86_64/koemaos.db" | cut -c1-32)"
check "  a client still gets v3" cliente 3

echo "== $ok ok, $failed failed"
[ "$failed" = 0 ]
