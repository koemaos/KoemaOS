#!/bin/sh
# Test (GPL-3.0-or-later): koema-pt_BR-pagina.po, laid over upstream's po/pt_BR.po the way prepare() does (msgcat
# --use-first, ours first, after the patches that add lines to it), gives the page "senha" and never "frase secreta".
# Needs gettext, patch and python3. The source tarball is the one build-package.sh keeps: WEBUI_TAR, or
# ${XDG_CACHE_HOME:-~/.cache}/koema/fontes-webui/anaconda-webui-90.tar.xz (without it only ours is checked).
# Usage: sh packaging/anaconda-webui-koema/testes/portugues.sh
set -eu
aqui=$(cd "$(dirname "$0")/.." && pwd)
ours=$aqui/koema-pt_BR-pagina.po
msgfmt -c -o /dev/null "$ours"
[ -z "$(msgattrib --untranslated --fuzzy "$ours" | grep '^msgid "."' || true)" ] || { echo "FAIL: ours has an empty or fuzzy string"; exit 1; }
tar=${WEBUI_TAR:-${XDG_CACHE_HOME:-$HOME/.cache}/koema/fontes-webui/anaconda-webui-90.tar.xz}
[ -f "$tar" ] || { echo "koema-pt_BR-pagina.po: no empty or fuzzy string (SKIP merge: no $tar)"; exit 0; }
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
tar -xf "$tar" -C "$w"
cd "$w/anaconda-webui"
mkdir -p src/koema
# every patch as prepare() applies it: no fuzz, no offset, no reject
for p in "$aqui"/00*.patch; do patch -Np1 -F0 -s -i "$p"; done
[ -z "$(find . -name '*.rej' -o -name '*.orig')" ] || { echo "FAIL: a patch left a .rej or .orig"; exit 1; }
msgcat --use-first "$ours" po/pt_BR.po -o po/pt_BR.po.new
msgfmt -c -o /dev/null po/pt_BR.po.new
python3 -I - po/pt_BR.po.new <<'PY'
import gettext, os, subprocess, sys, tempfile
with tempfile.TemporaryDirectory() as d:
    mo = os.path.join(d, "x.mo")
    subprocess.run(["msgfmt", "-o", mo, sys.argv[1]], check=True)
    cat = {k: v for k, v in gettext.GNUTranslations(open(mo, "rb"))._catalog.items() if k}
want = {"Passphrase": "Defina a senha", "Confirm passphrase": "Confirme a senha", "Show passphrase": "Mostrar senha",
        "Hide passphrase": "Ocultar senha", "Disk passphrase": "Senha do disco"}
for k, v in want.items():
    assert cat.get(k) == v, (k, cat.get(k))
bad = [k[:50] for k, v in cat.items() if "frase secreta" in v.lower()]
assert not bad, "frase secreta is still in: %s" % bad
print("merged pt_BR.po: the new lines are there and no \"frase secreta\" is left")
PY
