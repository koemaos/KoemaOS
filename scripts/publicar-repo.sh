#!/bin/sh
# Usage: scripts/publicar-repo.sh [--enviar]
# Sends the repository of scripts/build-repo.sh (${XDG_CACHE_HOME:-~/.cache}/koema/repo/x86_64) to
# an S3-compatible bucket (Cloudflare R2), under x86_64/, so that a KoemaOS that reads
# Server = https://repo.koemaos.com.br/$arch never finds a database naming a package that is not
# there. Without --enviar it only SHOWS what it would do (the bucket is read, nothing is written).
# It never runs by itself: every sending is asked for by a person.
#
# The order:
#   1. packages and their signatures the bucket lacks (a package already there is never replaced:
#      a file of the same name with other bytes is REFUSED, because a client with the previous
#      database, or a cache, would get the wrong bytes; raise pkgrel and build it again);
#   2. the database: koemaos.db and koemaos.db.sig one after the other, then koemaos.files and its
#      signature (S3 has no links: they are sent as real objects; pacman asks for no other name).
#      Between those two objects a client may read the new database with the old signature, or the
#      reverse: pacman refuses it and the next try works. The window is one request long;
#   3. deletion of what is in the bucket and in neither repo nor repo.anterior: a client that still
#      has the previous database finds every file it names.
# Every object goes with Cache-Control: no-cache (Cloudflare caches .zst by extension for two hours
# when the origin says nothing, and never .sig or .db: a package and its signature must not come
# from different moments). Stopped at any point, the bucket is still whole for a client; run it
# again and it does only what is left.
# At the end (--enviar) a clean Arch container that trusts only the committed keyring reads the
# public address: pacman -Sy and the download of every package, signatures required.
#
# Only a repository marked real with the committed primary fingerprint is sent.
# The bucket and its key are read from a file outside this repository, yours and mode 600:
# KOEMA_R2_CONF (default ~/.config/koema/r2.conf), lines name=value:
#   conta=<Cloudflare account id>        bucket=<bucket name>
#   chave=<Access Key ID>                segredo=<Secret Access Key>
#   endpoint=<S3 address>   optional, default https://<conta>.r2.cloudflarestorage.com
#   publico=<public address> optional, default https://repo.koemaos.com.br
# The token: "Object Read & Write", limited to that one bucket (R2 has no write-only token). The
# key never goes in an argument or in the environment: curl reads it from its standard input.
# Needs curl (--aws-sigv4), python3 and docker. The test: scripts/testes/publicar-repo.sh.
set -eu

die() { echo "$*" >&2; exit 2; }
enviar=
case "${1:-}" in
    '') ;;
    --enviar) enviar=1 ;;
    *) die "usage: scripts/publicar-repo.sh [--enviar]" ;;
esac
repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
cache="${XDG_CACHE_HOME:-$HOME/.cache}/koema"
repo="$cache/repo"
dirx="$repo/x86_64"
keyring="$repo_root/packaging/koemaos-keyring"

# --- the repository: real, of the committed key, whole
expected=$(grep -v '^#' "$keyring/chave-de-assinatura" 2>/dev/null | tr -d ' \t\r\n' || true)
[ -n "$expected" ] || die "packaging/koemaos-keyring/chave-de-assinatura holds no fingerprint"
[ "$(head -n 1 "$repo/.kind" 2>/dev/null || true)" = "real $expected" ] \
    || die "$repo is not marked real with the committed key ($expected): only a real repository is sent"
dbs="koemaos.db koemaos.db.sig koemaos.files koemaos.files.sig"
for f in $dbs; do [ -f "$dirx/$f" ] || die "$dirx/$f is missing"; done
pkgs=$(cd "$dirx" && ls ./*.pkg.tar.zst | sed 's|^\./||')
for p in $pkgs; do [ -f "$dirx/$p.sig" ] || die "$dirx/$p.sig is missing"; done
# what repo.anterior still names stays in the bucket (only a real one counts)
anteriores=
case "$(head -n 1 "$cache/repo.anterior/.kind" 2>/dev/null || true)" in
    "real "*) anteriores=$(cd "$cache/repo.anterior/x86_64" && ls ./*.pkg.tar.zst ./*.pkg.tar.zst.sig 2>/dev/null | sed 's|^\./||') ;;
esac

# --- the bucket
conf=${KOEMA_R2_CONF:-$HOME/.config/koema/r2.conf}
[ -f "$conf" ] || die "no $conf (see the header of this script for its lines)"
conf=$(cd "$(dirname "$conf")" && pwd -P)/$(basename "$conf")
case "$conf" in "$repo_root"/*) die "$conf is inside the repository" ;; esac
[ -O "$conf" ] && [ "$(stat -c %a "$conf")" = 600 ] || die "$conf must be yours and mode 600 (chmod 600)"
get() { sed -n "s/^$1=//p" "$conf" | head -n 1 | tr -d '\r'; }
conta=$(get conta); bucket=$(get bucket); chave=$(get chave); segredo=$(get segredo)
endpoint=$(get endpoint); publico=$(get publico)
[ -n "$bucket" ] && [ -n "$chave" ] && [ -n "$segredo" ] || die "$conf: bucket, chave and segredo are needed"
[ -n "$endpoint" ] || { [ -n "$conta" ] || die "$conf: conta (or endpoint) is needed"; endpoint="https://$conta.r2.cloudflarestorage.com"; }
[ -n "$publico" ] || publico=https://repo.koemaos.com.br
case "$chave$segredo" in *'"'* | *'\'*) die "$conf: the key must not hold a quote or a backslash" ;; esac

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP
# s3 <curl arguments>: a signed request; the key goes to curl by its standard input (printf is a builtin)
s3() { printf 'user = "%s:%s"\n' "$chave" "$segredo" | curl -sS --fail-with-body -K - --aws-sigv4 "aws:amz:auto:s3" "$@"; }
# a key in a URL: every byte but the unreserved ones and / is percent-encoded (the : of an epoch)
enc() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe="/-._~"))' "$1"; }

# the listing: "<md5> <key>" for every object under x86_64/ (the ETag of a single upload is its md5)
: > "$tmp/bucket"; token=
while :; do
    url="$endpoint/$bucket?list-type=2&prefix=x86_64/"
    [ -z "$token" ] || url="$url&continuation-token=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$token")"
    s3 "$url" > "$tmp/list.xml" || { cat "$tmp/list.xml" >&2; die "could not list the bucket $bucket at $endpoint"; }
    token=$(python3 - "$tmp/list.xml" "$tmp/bucket" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
ns = root.tag[:root.tag.index("}") + 1] if root.tag.startswith("{") else ""
with open(sys.argv[2], "a") as out:
    for c in root.iter(ns + "Contents"):
        out.write("%s %s\n" % (c.findtext(ns + "ETag", "").strip('"'), c.findtext(ns + "Key")))
print(root.findtext(ns + "NextContinuationToken") or "")
PY
    )
    [ -n "$token" ] || break
done
etag_of() { awk -v k="x86_64/$1" '{e = $1; sub(/^[^ ]* /, "")} $0 == k {print e; exit}' "$tmp/bucket"; }

# --- the plan
: > "$tmp/send"; : > "$tmp/del"
for p in $pkgs; do
    have=$(etag_of "$p")
    if [ -z "$have" ]; then echo "$p" >> "$tmp/send"
    elif [ "$have" != "$(md5sum < "$dirx/$p" | cut -c1-32)" ]; then
        die "REFUSED: $p is already in the bucket with other bytes. A published file never changes under its name: raise pkgrel, build it again, run build-repo.sh"
    fi
    # the signature of a package already there is made again by every build-repo.sh: both are valid, the bucket's stays
    [ -n "$(etag_of "$p.sig")" ] && [ -n "$have" ] || echo "$p.sig" >> "$tmp/send"
done
keep=$(printf '%s\n' $pkgs $anteriores $dbs; for p in $pkgs; do echo "$p.sig"; done)
sed 's/^[^ ]* x86_64\///' "$tmp/bucket" | while IFS= read -r k; do
    printf '%s\n' "$keep" | grep -qxF -- "$k" || echo "$k" >> "$tmp/del"
done

echo "bucket $bucket at $endpoint: $(wc -l < "$tmp/bucket") objects under x86_64/"
echo "1. to send (packages and signatures): $(wc -l < "$tmp/send")"; sed 's/^/     /' "$tmp/send"
echo "2. then the database: $dbs"
echo "3. to delete (in neither repo nor repo.anterior): $(wc -l < "$tmp/del")"; sed 's/^/     /' "$tmp/del"
if [ -z "$enviar" ]; then echo "nothing was sent (this was the rehearsal; --enviar sends)"; exit 0; fi

put() { # put <file name in x86_64/>
    s3 -o /dev/null -T "$dirx/$1" -H 'Cache-Control: no-cache' -H 'Content-Type: application/octet-stream' \
        "$endpoint/$bucket/x86_64/$(enc "$1")" || die "could not send $1: run this again, it goes on from here"
    echo "sent $1"
}
while IFS= read -r f; do put "$f"; done < "$tmp/send"
[ -z "${KOEMA_PUBLICAR_PARAR_ANTES_DO_BANCO:-}" ] || die "stopped before the database (KOEMA_PUBLICAR_PARAR_ANTES_DO_BANCO, for the test)"
for f in $dbs; do put "$f"; done
[ -z "${KOEMA_PUBLICAR_PARAR_ANTES_DE_APAGAR:-}" ] || die "stopped before the deletion (KOEMA_PUBLICAR_PARAR_ANTES_DE_APAGAR, for the test)"
while IFS= read -r f; do
    s3 -o /dev/null -X DELETE "$endpoint/$bucket/x86_64/$(enc "$f")" || die "could not delete $f: run this again"
    echo "deleted $f"
done < "$tmp/del"

# --- the check, as a client: the public address, only the committed keyring
docker run --rm --network host -e PUBLICO="$publico" -v "$keyring:/kr:ro" archlinux:base sh -ec '
    pacman-key --init >/dev/null 2>&1
    cp /kr/koemaos.gpg /kr/koemaos-trusted /kr/koemaos-revoked /usr/share/pacman/keyrings/
    pacman-key --populate koemaos >/dev/null 2>&1
    printf "[options]\nArchitecture = auto\nSigLevel = Required DatabaseRequired\n[koemaos]\nServer = %s/\$arch\n" "$PUBLICO" > /tmp/pacman.conf
    mkdir /tmp/cache
    pacman --config /tmp/pacman.conf -Sy >/dev/null
    names=$(pacman --config /tmp/pacman.conf -Sl koemaos | awk "{print \$2}")
    pacman --config /tmp/pacman.conf --cachedir /tmp/cache -Swdd --noconfirm $names >/dev/null
    echo "verified at $PUBLICO: the database and $(echo $names | wc -w) packages, signatures required"' \
    || die "the public address does not serve what was sent: look at it before anyone updates"
