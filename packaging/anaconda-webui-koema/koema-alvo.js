// SPDX-License-Identifier: LGPL-2.1-or-later
// The installer's cursor effect, written for KoemaOS from the description of the effect (no code of any other
// project, no library): a dot takes the pointer's place and four corner brackets turn slowly around it; over
// something that can be clicked or filled, the corners travel to the corners of that element and hug it.
//
// It is an ornament: pointer-events none, aria-hidden, transforms only in the frame, one requestAnimationFrame loop
// that sleeps when nothing moves. The system pointer is hidden only while the effect really runs. It turns itself
// off for good when it is slow, and rests (pointer back) with reduced motion, touch, or when the window loses focus.
// Nothing here may break the page: any error turns the effect off.
import {
    BRACO, ESCALA_PONTEIRO, LADO_PONTEIRO, cantos, caixaDoAlvo, cotoveloDoCanto, devagar, emRepouso, suaviza, uniao
} from "./koema-alvo-geometria.js";

const CLICAVEL = [
    "button", "a[href]", "select", "summary", "label", "[role=slider]", "[role=button]", "[role=radio]", "[role=checkbox]", "[role=switch]",
    "[role=tab]", "[role=menuitem]", "[role=option]", "[role=link]",
    "input:not([type=hidden])", "textarea", "[contenteditable=true]",
    ".pf-v6-c-card.pf-m-selectable", ".pf-v6-c-card.pf-m-clickable",
    ".pf-v6-c-form-control", ".pf-v6-c-menu__item", ".pf-v6-c-wizard__nav-link", ".pf-v6-c-table__tr.pf-m-clickable",
].join(",");
const ESCOLHA = "input[type=checkbox], input[type=radio]";
const CHAVE = ".pf-v6-c-switch"; // a label whose input is invisible
const DESABILITADO = ":disabled, [aria-disabled=true], .pf-m-disabled, .pf-m-aria-disabled";
const CAMPO = "input:not([type=checkbox],[type=radio],[type=button],[type=submit],[type=range],[type=color],[type=file]), textarea, [contenteditable=true]";
const NOITE = ".pf-v6-c-wizard__toggle, .pf-v6-c-wizard__nav, .koema-cabecalho, .pf-v6-c-page__main-group > .pf-v6-c-page__main-section:first-child";

const GIRO_GRAUS_POR_S = 60; // one turn in six seconds
const GIRA_ATE_PARAR_MS = 4000; // it turns only while the pointer moved in the last seconds
const MARGEM = 5;
const PRESSIONA = 3; // px the box shrinks on each side when pressed

export function iniciarAlvo({ doc = document, janela = window } = {}) {
    const html = doc.documentElement;
    const reduzir = janela.matchMedia?.("(prefers-reduced-motion: reduce)");
    const semMouse = janela.matchMedia?.("(hover: none), (pointer: coarse)");
    if (!janela.requestAnimationFrame || (semMouse && semMouse.matches)) {
        html.dataset.koemaAlvo = "desligado";
        return () => {};
    }

    let raiz = null;
    let ponto = null;
    let pecas = [];
    let ligado = false; // elements exist and the system pointer is hidden
    let parado = false; // off for good
    let rodando = false;
    let pedido = 0; // the frame asked for, so a pause leaves no second loop behind
    let vigia = 0;
    let ultimoQuadro = 0;
    let ultimoMovimento = -1e9;
    let ultimaMedida = 0;
    let dts = [];
    let aquecimento = 0;
    let alvo = null; // the element hugged, and its box
    let caixa = null;
    let cotovelo = 0;
    let pressionado = false;
    let p = { x: 0, y: 0 };
    let cur = null;
    let tgt = null;

    const marcar = (estado) => { html.dataset.koemaAlvo = estado; };

    const criar = () => {
        raiz = doc.createElement("div");
        raiz.className = "koema-alvo";
        raiz.setAttribute("aria-hidden", "true");
        ponto = doc.createElement("i");
        ponto.className = "koema-alvo-ponto";
        raiz.appendChild(ponto);
        pecas = [0, 1, 2, 3].map(() => {
            const c = doc.createElement("i");
            c.className = "koema-alvo-canto";
            raiz.appendChild(c);
            return c;
        });
        doc.body.appendChild(raiz);
    };

    const parametrosNoPonteiro = (angulo) => ({
        cx: p.x, cy: p.y, hw: LADO_PONTEIRO / 2, hh: LADO_PONTEIRO / 2, angulo, esc: ESCALA_PONTEIRO,
    });

    const calcularAlvo = (t) => {
        if (alvo && caixa) {
            const b = caixaDoAlvo(caixa, p, { margem: MARGEM, inclina: 4 });
            const menos = pressionado ? PRESSIONA : 0;
            return { ...b, hw: b.hw - menos, hh: b.hh - menos, angulo: Math.round(cur.angulo / 180) * 180, esc: 1 };
        }
        const gira = t - ultimoMovimento < GIRA_ATE_PARAR_MS;
        const angulo = cur.angulo + (gira ? GIRO_GRAUS_POR_S * ((t - ultimoQuadro) / 1000) : 0);
        const q = parametrosNoPonteiro(angulo);
        if (pressionado) { q.hw -= PRESSIONA; q.hh -= PRESSIONA; }
        return q;
    };

    const quadro = (t) => {
        rodando = false;
        if (!ligado || parado) return;
        try {
            const dt = Math.min((t - ultimoQuadro) / 1000, 0.05);
            const bruto = t - ultimoQuadro;
            const girando = !alvo && t - ultimoMovimento < GIRA_ATE_PARAR_MS;
            tgt = calcularAlvo(t);
            const hugging = !!alvo;
            // while turning the angle simply follows; the other numbers ease towards their target
            const vPos = hugging ? 16 : 40;
            const vForma = hugging ? 14 : 18;
            cur.cx = suaviza(cur.cx, tgt.cx, vPos, dt);
            cur.cy = suaviza(cur.cy, tgt.cy, vPos, dt);
            cur.hw = suaviza(cur.hw, tgt.hw, vForma, dt);
            cur.hh = suaviza(cur.hh, tgt.hh, vForma, dt);
            cur.esc = suaviza(cur.esc, tgt.esc, vForma, dt);
            cur.angulo = hugging ? suaviza(cur.angulo, tgt.angulo, vForma, dt) : tgt.angulo;
            desenhar();
            if (bruto < 2000 && aquecimento++ > 6) { // a frame longer than that is a hidden window coming back, not a slow machine
                dts.push(bruto);
                if (dts.length > 60) dts.shift();
                if (devagar(dts)) { desligarParaSempre(); return; }
            }
            ultimoQuadro = t;
            if (!emRepouso(cur, tgt, girando, 0.2)) pedir();
            else marcar("parado");
        } catch (e) {
            desligarParaSempre();
        }
    };

    const desenhar = () => {
        // the dot is exactly under the pointer; the pieces use transforms only
        ponto.style.transform = `translate3d(${p.x - 3}px,${p.y - 3}px,0)`;
        const braco = BRACO * cur.esc;
        const c = cantos({ cx: cur.cx, cy: cur.cy, hw: cur.hw, hh: cur.hh, braco, angulo: cur.angulo });
        for (let i = 0; i < 4; i++) {
            pecas[i].style.transform = `translate3d(${c[i].x - BRACO / 2}px,${c[i].y - BRACO / 2}px,0) rotate(${c[i].rot}deg) scale(${cur.esc})`;
        }
    };

    const pedir = () => {
        if (rodando || !ligado || parado) return;
        rodando = true;
        marcar("ativo");
        pedido = janela.requestAnimationFrame(quadro);
    };

    const acordar = () => {
        if (!rodando) { ultimoQuadro = janela.performance.now(); aquecimento = 0; }
        pedir();
    };

    const ligar = () => {
        if (ligado || parado) return;
        if (reduzir && reduzir.matches) return;
        if (!raiz) criar();
        cur = { ...parametrosNoPonteiro(0) };
        raiz.hidden = false;
        html.classList.add("koema-alvo-ativo");
        ligado = true;
        vigia = janela.setInterval(reolhar, 250);
        ultimoQuadro = janela.performance.now();
        pedir();
    };

    const pausar = () => {
        ligado = false;
        rodando = false;
        janela.cancelAnimationFrame(pedido);
        janela.clearInterval(vigia);
        html.classList.remove("koema-alvo-ativo", "koema-alvo-campo");
        if (raiz) raiz.hidden = true;
        marcar("pausado");
    };

    function desligarParaSempre() {
        parado = true;
        soltar();
        pausar();
        raiz?.remove();
        for (const [alvoEv, tipo, fn, opt] of ouvintes) alvoEv.removeEventListener(tipo, fn, opt);
        marcar("desligado");
    }

    const elementoDe = (el) => {
        let e = el?.closest?.(CLICAVEL);
        const chave = e?.closest(CHAVE);
        if (chave) return chave.querySelector(DESABILITADO) ? null : chave;
        // a label is worth what it switches: the checkbox or radio; the one of a text field is not a target
        if (e?.matches("label")) e = e.control?.matches(ESCOLHA) ? e.control : null;
        if (!e || e.matches(DESABILITADO) || e.closest("[aria-hidden=true]")) return null;
        if (e.matches("input, textarea") && !e.matches(ESCOLHA)) return e.closest(".pf-v6-c-form-control") || e;
        return e;
    };

    const textoDe = (el) => {
        const linhas = [];
        const textos = doc.createTreeWalker(el, 4); // 4: the text nodes
        while (textos.nextNode()) {
            const trecho = doc.createRange();
            trecho.selectNodeContents(textos.currentNode);
            linhas.push(...trecho.getClientRects());
        }
        return linhas;
    };

    // of a checkbox or radio, its box and the text of its label: never the block around them, which is as wide as the
    // page and also holds the description, or a whole form
    const retangulo = (el) => {
        const r = el.getBoundingClientRect();
        return el.matches(ESCOLHA) ? uniao([r, ...[...(el.labels || [])].flatMap(textoDe)]) || r : r;
    };

    const medir = () => {
        if (!alvo) return;
        if (!alvo.isConnected) { soltar(); return; }
        const r = retangulo(alvo);
        caixa = { left: r.left, top: r.top, width: r.width, height: r.height };
        ultimaMedida = janela.performance.now();
    };

    const prender = (el) => {
        alvo = el;
        medir();
        if (!alvo) return;
        const raio = el.matches(ESCOLHA) ? 4 : parseFloat(janela.getComputedStyle(el).borderTopLeftRadius) || 0;
        const k = cotoveloDoCanto(raio, { margem: MARGEM, braco: BRACO, largura: caixa.width, altura: caixa.height });
        if (k !== cotovelo) {
            cotovelo = k;
            raiz.style.setProperty("--koema-alvo-cotovelo", k + "px");
        }
    };

    function soltar() {
        alvo = null;
        caixa = null;
        raiz?.style.setProperty("--koema-alvo-cotovelo", "0px");
        cotovelo = 0;
    }

    const mirar = (sob) => {
        const el = elementoDe(sob);
        if (el !== alvo) { el ? prender(el) : soltar(); }
        else if (alvo && janela.performance.now() - ultimaMedida > 120) medir();
        html.classList.toggle("koema-alvo-campo", !!sob?.closest?.(CAMPO));
        raiz.classList.toggle("koema-alvo-noite", !!sob?.closest?.(NOITE));
    };

    // with the pointer still, the page changes under it: another step comes, a button goes off and on, a label grows
    const reolhar = () => {
        if (!ligado || raiz.hidden) return;
        try {
            const antes = JSON.stringify(caixa);
            mirar(doc.elementFromPoint(p.x, p.y));
            if (JSON.stringify(caixa) !== antes) acordar();
        } catch (e) {
            desligarParaSempre();
        }
    };

    const aoMover = (ev) => {
        try {
            if (ev.pointerType && ev.pointerType !== "mouse") return;
            p = { x: ev.clientX, y: ev.clientY };
            ultimoMovimento = janela.performance.now();
            if (!ligado) ligar();
            if (!ligado) return;
            mirar(ev.target);
            acordar();
        } catch (e) {
            desligarParaSempre();
        }
    };
    const aoApertar = (ev) => { if (ev.button === 0 && ligado) { pressionado = true; raiz.classList.add("koema-alvo-pressionado"); acordar(); } };
    const aoSoltar = () => { if (pressionado) { pressionado = false; raiz?.classList.remove("koema-alvo-pressionado"); acordar(); } };
    const aoSair = (ev) => { if (!ev.relatedTarget && ligado) { raiz.hidden = true; html.classList.remove("koema-alvo-campo"); } };
    // inside a frame (the storage editor) the pointer is that page's: no news of it comes here
    const aoEntrar = (ev) => { if (ligado && raiz) raiz.hidden = ev.target.tagName === "IFRAME"; };
    const aoRolar = () => { if (alvo) { medir(); acordar(); } };
    const aoPerderFoco = () => { pressionado = false; soltar(); pausar(); };
    const aoMudarMovimento = () => { if (reduzir.matches) { soltar(); pausar(); } };

    const ouvintes = [
        [doc, "pointermove", aoMover, { passive: true }],
        [doc, "pointerdown", aoApertar, { passive: true }],
        [doc, "pointerup", aoSoltar, { passive: true }],
        [doc, "pointercancel", aoSoltar, { passive: true }],
        [doc, "pointerout", aoSair, { passive: true }],
        [doc, "pointerover", aoEntrar, { passive: true }],
        [doc, "scroll", aoRolar, { passive: true, capture: true }],
        [janela, "resize", aoRolar, { passive: true }],
        [janela, "blur", aoPerderFoco, undefined],
    ];
    for (const [alvoEv, tipo, fn, opt] of ouvintes) alvoEv.addEventListener(tipo, fn, opt);
    reduzir?.addEventListener?.("change", aoMudarMovimento);
    marcar("espera");
    return desligarParaSempre;
}
