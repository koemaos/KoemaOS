#!/bin/sh
# What must not be in the page of the installer, and what its own files must be: the effects are written for
# KoemaOS (no React Bits, no gsap, no library added), the page fetches nothing from outside, the cursor effect
# is an ornament. Checks our own sources and, when a built page is given, the built page too.
#   testes/pagina.sh [DIST]      DIST: the dist/ folder the PKGBUILD builds (the first run of the PKGBUILD makes it)
set -eu
cd "$(dirname "$0")/.."
DIST=${1:-}
nosso="koema-alvo.js koema-alvo-geometria.js koema-visual.scss koema-componentes.jsx koema-frase.js koema-saida.js koema-recuperacao.jsx"
fail() { echo "FAIL: $*" >&2; exit 1; }

# 1. nothing of React Bits or gsap in our files, our patches or the PKGBUILD's sources
for f in $nosso 00*.patch koema-img-*.svg firefox-user*.* webui-desktop; do
    if grep -qiE 'gsap|react-?bits|reactbits' "$f"; then
        # the PKGBUILD and the licence comments may SAY it; the code may not use it
        grep -iE 'gsap|react-?bits|reactbits' "$f" | grep -vE '^[ +]*(//|/\*|\*|#)' >/dev/null && fail "$f mentions gsap or react-bits outside a comment"
    fi
done
# 2. no new library: our code imports only each other, React and Cockpit
for f in koema-alvo.js koema-alvo-geometria.js koema-componentes.jsx koema-frase.js koema-saida.js koema-recuperacao.jsx; do
    grep -hE '(^import .*from |^\} from )"' "$f" | grep -vE 'from "(\./koema-[a-z-]+\.js|react|cockpit)"' && fail "$f imports something beyond React, Cockpit and our own files"
done
# 3. no address outside in our files (the namespace of SVG is the only http address)
for f in $nosso koema-img-*.svg; do
    grep -oE '(https?:)?//[A-Za-z0-9.-]+\.[a-z]{2,}[^ "'"'"')]*' "$f" | grep -vE '^http://www\.w3\.org/' && fail "$f has an address outside"
done
grep -qE '@import +url|url\(["'"'"']?(https?:)?//' koema-visual.scss && fail "the stylesheet fetches something from outside"
# 4. the cursor effect is an ornament: pointer-events none, aria-hidden, no layout properties per frame, one loop, an off switch
grep -q 'pointer-events: none' koema-visual.scss || fail "the effect's layer does not have pointer-events none"
grep -q 'aria-hidden' koema-alvo.js || fail "the effect's layer is not aria-hidden"
grep -q 'prefers-reduced-motion' koema-alvo.js || fail "the effect ignores reduced motion"
[ "$(grep -c 'requestAnimationFrame(' koema-alvo.js)" = 1 ] || fail "the effect must have exactly one requestAnimationFrame loop"
# a machine so slow that its frames take over half a second must also turn the effect off (the judge counts frames up to 2 s)
grep -q 'bruto < 2000' koema-alvo.js || fail "the effect does not judge frames slower than half a second"
# the shine never falls on the button that erases the disk (its variant is warning, not primary)
grep -q '^#installation-next-btn\.pf-m-primary:' koema-visual.scss || fail "the shine of the main button must be only on the primary variant"
# a checkbox or radio is hugged with its text: the block around it (its description, a whole form) is never a target
sed -n '/^const CLICAVEL/,/join/p' koema-alvo.js | grep -qE 'pf-v6-c-(check|radio)"' && fail "the block of a checkbox or radio is a target of the effect"
sed -n '/const quadro = /,/^    };/p;/const desenhar = /,/^    };/p' koema-alvo.js | grep -nE 'getBoundingClientRect|offsetWidth|offsetHeight|getComputedStyle|\.style\.(left|top|width|height)' && fail "layout work inside the frame"
# the editor's frame: the stylesheet Cockpit serves to its pages carries the same palette and token lines as the page's
# own, fetches nothing from outside, and the PKGBUILD installs it under the branding of the system's id
[ -f koema-storaged.css ] || fail "no stylesheet for the storage editor frame"
grep -q 'branding/koemaos/branding.css' PKGBUILD || fail "the PKGBUILD does not install the frame's stylesheet as the branding of koemaos"
grep -qE '@import|url\(' koema-storaged.css && fail "the frame's stylesheet fetches or imports something"
for v in $(grep -oE '^ *--k-[a-z0-9-]+: [^;]+;' koema-storaged.css | tr -s ' ' | tr ' ' '~' | sort -u); do
    grep -q -- "$(printf '%s' "$v" | tr '~' ' ' | sed 's/^ //')" koema-visual.scss || fail "the palette of the frame's stylesheet drifted from the page's: $v"
done
grep -E '^  --pf-t--[a-z0-9-]+: var\(--k-' koema-storaged.css | while IFS= read -r l; do
    grep -qF -- "$l" koema-visual.scss || fail "a token line of the frame's stylesheet is not in the page's: $l"
done
grep -q 'prefers-color-scheme: dark' koema-storaged.css || fail "the frame has no dark background before its script runs (a white flash)"
# the encrypted disk: a passphrase that is not ASCII is refused (not only warned about) and the page cannot go on without the recovery one
grep -q '^+    isError: true' 0013-frase-do-disco-so-ascii.patch || fail "the ASCII rule of the passphrase is only a warning"
grep -q 'recoveryAck' 0014-senha-de-recuperacao-do-disco.patch || fail "the encryption screen does not ask for the acknowledgement of the recovery passphrase"
grep -q 'recovery-passphrase' 0014-senha-de-recuperacao-do-disco.patch || fail "the recovery passphrase is not written to the partitioning request"
# closing the window: the page asks the browser to confirm only through the rule of koema-saida.js (the installation running)
grep -q '^+import { asksBeforeLeaving } from "../koema/koema-saida.js";' 0005-pergunta-de-sair-ao-fechar-a-janela.patch || fail "the handler of the window closing does not use the rule of koema-saida.js"
grep -q 'installationStatus === "running"' koema-saida.js || fail "the rule asks outside the installation running"
# 5. the font is the installed one: the page ships no font file and asks for none from outside
ls koema-img-*.svg >/dev/null
grep -q 'inter-font' PKGBUILD || fail "the PKGBUILD does not depend on inter-font"
grep -qE '@font-face' koema-visual.scss && fail "the stylesheet ships a font (Inter is the installed one)"

if [ -n "$DIST" ]; then
    [ -f "$DIST/index.html" ] || fail "no built page in $DIST"
    # the built page: nothing of gsap/react-bits, the font from the system, all addresses are namespaces or text
    if grep -rIlE 'gsap|react-?bits|reactbits' "$DIST" --include='*.html' --include='*.svg' --include='*.json' | grep -q .; then fail "gsap or react-bits in the built page"; fi
    # KoemaOS has no chrony: the page that asks for its servers ended the installer ("Cannot open config file")
    if zcat "$DIST/index.js.gz" | grep -q TimeServersFromConfig; then fail "the page asks for the servers of chrony"; fi
    for f in "$DIST"/index.js.gz "$DIST"/index.css.gz; do
        zcat "$f" | grep -qiE 'gsap|react-?bits|reactbits' && fail "gsap or react-bits in $f"
    done
    zcat "$DIST"/index.css.gz | grep -oE 'url\([^)]*\)' | grep -E 'https?:|//[a-z]' && fail "the built stylesheet fetches from outside"
    zcat "$DIST"/index.js.gz | grep -oE 'https?://[^"'"'"' )\\]+' | sort -u | grep -vE '^http://www\.w3\.org/|^https://reactjs\.org/docs/error-decoder|^https://github\.com/rhinstaller/anaconda$|^http://www\.gnu\.org' && fail "an address outside in the built script"
    grep -q 'koema/koema-instalador.svg' "$DIST/index.html" || fail "no favicon in the built page"
    for img in bia-ola bia-pronto bia-ajuda logo-horizontal-escuro koema-instalador; do [ -f "$DIST/koema/$img.svg" ] || fail "missing koema/$img.svg in the built page"; done
fi
echo "anaconda-webui-koema: page without gsap, react-bits or addresses outside, own effect an ornament${DIST:+, built page checked}: ok"
