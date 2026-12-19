#!/bin/sh
# monta-plymouth.sh <out folder>: the boot animation as it goes in the package, one theme per language. koema (Portuguese)
# has the images; koema-en and koema-es have only their own script and .plymouth, and draw with the images of koema
# (ImageDir). The only difference is the words of the passphrase page (plymouth/textos.txt); koema-boot
# plymouth-tema picks the theme of the language of the system. The PKGBUILD and the tests run this same script.
# (GPL-3.0-or-later)
set -eu
out=$1
aqui=$(cd "$(dirname "$0")" && pwd)/plymouth
mkdir -p "$out/koema"
cp "$aqui"/caixa.png "$aqui"/ponto.png "$aqui"/logo-2x.png "$aqui"/throbber-*.png "$out/koema/"
while IFS='|' read -r lang senha recuperacao errada; do
    nome=koema; [ "$lang" = pt ] || nome=koema-$lang
    mkdir -p "$out/$nome"
    sed -e "s|@SENHA@|$senha|" -e "s|@RECUPERACAO@|$recuperacao|" -e "s|@ERRADA@|$errada|" "$aqui/koema.script.in" > "$out/$nome/$nome.script"
    sed -e "s|^Name=.*|Name=KoemaOS ($lang)|" \
        -e "s|^ScriptFile=.*|ScriptFile=/usr/share/plymouth/themes/$nome/$nome.script|" "$aqui/koema.plymouth" > "$out/$nome/$nome.plymouth"
done < "$aqui/textos.txt"
