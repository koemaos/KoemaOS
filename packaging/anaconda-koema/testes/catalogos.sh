#!/bin/sh
# Test (GPL-3.0-or-later): our own installer strings are in every language we ship, and only there.
# koema-pt_BR.po and koema-es.po have the same msgids, every one translated, with the same placeholders,
# so a string added to one never ships in one language only. Needs gettext and python.
# Usage: sh packaging/anaconda-koema/testes/catalogos.sh
set -eu
aqui=$(cd "$(dirname "$0")/.." && pwd)
for f in "$aqui"/koema-*.po; do
    msgfmt -c --check-format -o /dev/null "$f" 2>/dev/null
    [ -z "$(msgattrib --untranslated --fuzzy "$f" | grep '^msgid "."' || true)" ] || { echo "FAIL: $f has untranslated or fuzzy strings"; exit 1; }
done
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
for f in "$aqui"/koema-*.po; do msgfmt -o "$w/$(basename "$f" .po).mo" "$f"; done
python3 -I - "$w"/*.mo <<'PY'
import gettext, re, sys
ph = lambda s: sorted(re.findall(r"%\([a-z]+\)[sd]|%[sd]|\{\}", s))
catalogs = {}
for f in sys.argv[1:]:
    with open(f, "rb") as fobj:
        pairs = {k: v for k, v in gettext.GNUTranslations(fobj)._catalog.items() if k}
    for msgid, msgstr in pairs.items():
        if ph(msgid) != ph(msgstr):
            sys.exit("FAIL: placeholders differ in %s: %s" % (f, msgid[:60]))
    catalogs[f] = pairs
first = next(iter(catalogs))
for f, pairs in catalogs.items():
    if set(pairs) != set(catalogs[first]):
        only = set(pairs) ^ set(catalogs[first])
        sys.exit("FAIL: %s and %s do not have the same msgids, e.g. %s" % (f, first, sorted(only)[0][:60]))
print("koema-*.po: %d files, %d msgids each, all translated, same placeholders" % (len(catalogs), len(catalogs[first])))
PY
