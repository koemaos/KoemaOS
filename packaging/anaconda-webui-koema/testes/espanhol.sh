#!/bin/sh
# Test (GPL-3.0-or-later): koema-es-pagina.po, laid over upstream's po/es.po the way prepare() does (msgcat
# --use-first, ours first), leaves every string we meant to translate translated and not fuzzy, and gives the page
# no untranslated string at all. Needs gettext. The source tarball is the one build-package.sh keeps:
# WEBUI_TAR, or ${XDG_CACHE_HOME:-~/.cache}/koema/fontes-webui/anaconda-webui-90.tar.xz (without it only ours is checked).
# Usage: sh packaging/anaconda-webui-koema/testes/espanhol.sh
set -eu
aqui=$(cd "$(dirname "$0")/.." && pwd)
ours=$aqui/koema-es-pagina.po
msgfmt -c -o /dev/null "$ours" 2>/dev/null
[ -z "$(msgattrib --untranslated --fuzzy "$ours" | grep '^msgid "."' || true)" ] || { echo "FAIL: ours has an empty or fuzzy string"; exit 1; }
tar=${WEBUI_TAR:-${XDG_CACHE_HOME:-$HOME/.cache}/koema/fontes-webui/anaconda-webui-90.tar.xz}
[ -f "$tar" ] || { echo "koema-es-pagina.po: no empty or fuzzy string (SKIP merge: no $tar)"; exit 0; }
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
tar -xf "$tar" -C "$w" --wildcards '*/po/es.po'
msgcat --use-first "$ours" "$w"/*/po/es.po -o "$w/merged.po"
# every string of ours is in the result, as ours, and not fuzzy
python3 -I - "$ours" "$w/merged.po" <<'PY'
import subprocess, sys, tempfile, os, gettext
def catalog(po):
    with tempfile.TemporaryDirectory() as d:
        mo = os.path.join(d, "x.mo")
        subprocess.run(["msgfmt", "-o", mo, po], check=True, stderr=subprocess.DEVNULL)  # msgfmt leaves fuzzy out
        with open(mo, "rb") as f:
            return {k: v for k, v in gettext.GNUTranslations(f)._catalog.items() if k}
ours, merged = catalog(sys.argv[1]), catalog(sys.argv[2])
bad = [k[:60] for k, v in ours.items() if merged.get(k) != v]
if bad:
    sys.exit("FAIL: not translated as ours (or fuzzy) in the merged catalogue: %s" % bad)
print("merged es.po: the %d strings of ours are translated and not fuzzy" % len(ours))
PY
