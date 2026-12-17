// Tests of the pure part of the installer's cursor effect and of the contrast of the identity's colours.
// Run: node --test packaging/anaconda-webui-koema/testes/alvo-geometria.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { fileURLToPath } from "node:url";

import { BRACO, cantos, caixaDoAlvo, cotoveloDoCanto, devagar, emRepouso, suaviza, uniao } from "../koema-alvo-geometria.js";

const perto = (a, b, eps = 1e-9) => assert.ok(Math.abs(a - b) < eps, `${a} != ${b}`);

test("the four corners of an unturned square sit at its corners, each piece turned by 90 degrees", () => {
    const c = cantos({ cx: 100, cy: 100, hw: 20, hh: 20, braco: 10, angulo: 0 });
    assert.deepEqual(c.map(p => [Math.round(p.x), Math.round(p.y), p.rot]), [[85, 85, 0], [115, 85, 90], [115, 115, 180], [85, 115, 270]]);
});

test("turning the group keeps the pieces at the same distance from the centre and turns them with it", () => {
    for (const angulo of [0, 17, 45, 90, 133, 270, 359]) {
        const c = cantos({ cx: 50, cy: 70, hw: 20, hh: 20, braco: 10, angulo });
        c.forEach((p, i) => {
            perto(Math.hypot(p.x - 50, p.y - 70), Math.hypot(15, 15));
            perto(p.rot, angulo + 90 * i);
        });
    }
});

test("a half turn of the group puts each piece where the opposite piece was", () => {
    const a = cantos({ cx: 10, cy: 10, hw: 30, hh: 12, braco: 8, angulo: 0 });
    const b = cantos({ cx: 10, cy: 10, hw: 30, hh: 12, braco: 8, angulo: 180 });
    a.forEach((p, i) => { perto(p.x, b[(i + 2) % 4].x); perto(p.y, b[(i + 2) % 4].y); });
});

test("a box smaller than the piece does not turn the pieces inside out", () => {
    const c = cantos({ cx: 0, cy: 0, hw: 2, hh: 2, braco: 16, angulo: 0 });
    c.forEach(p => { perto(p.x, 0); perto(p.y, 0); });
});

test("hugging an element: a few px outside its box, leaning towards the pointer", () => {
    const rect = { left: 100, top: 200, width: 120, height: 40 };
    const centro = caixaDoAlvo(rect, { x: 160, y: 220 }, { margem: 5, inclina: 4 });
    assert.deepEqual([centro.cx, centro.cy, centro.hw, centro.hh, centro.angulo], [160, 220, 65, 25, 0]);
    const direita = caixaDoAlvo(rect, { x: 400, y: 220 }, { margem: 5, inclina: 4 });
    assert.equal(direita.cx, 164); // never leans more than `inclina`, however far the pointer is
    const acima = caixaDoAlvo(rect, { x: 160, y: 0 }, { margem: 5, inclina: 4 });
    assert.equal(acima.cy, 216);
    assert.ok(centro.hw * 2 - rect.width >= 10, "the box is bigger than the element on every side");
});

test("the elbow of each L follows the rounding of the element plus the margin, within the arm and the box", () => {
    assert.equal(cotoveloDoCanto(0), 5);
    assert.equal(cotoveloDoCanto(4, { largura: 200, altura: 40 }), 9);
    assert.equal(cotoveloDoCanto(999, { largura: 200, altura: 40 }), BRACO); // a pill: never more than the arm
    assert.equal(cotoveloDoCanto(999, { largura: 10, altura: 10 }), 10); // a tiny box: half of the side plus the margin
});

test("a checkbox is hugged with the text of its label, not with what has no size", () => {
    const caixa = { left: 10, top: 20, width: 14, height: 14 };
    const linha1 = { left: 32, top: 16, width: 120, height: 18 };
    const linha2 = { left: 32, top: 34, width: 60, height: 18 };
    assert.deepEqual(uniao([caixa, linha1, linha2]), { left: 10, top: 16, width: 142, height: 36 });
    assert.deepEqual(uniao([caixa, { left: 0, top: 0, width: 0, height: 0 }]), caixa);
    assert.equal(uniao([{ left: 5, top: 5, width: 0, height: 10 }]), null);
});

test("smoothing does not depend on the frame rate and reaches the target", () => {
    let a = 0;
    for (let i = 0; i < 30; i++) a = suaviza(a, 100, 14, 1 / 30);
    let b = 0;
    for (let i = 0; i < 60; i++) b = suaviza(b, 100, 14, 1 / 60);
    perto(a, b, 1e-6);
    assert.ok(a > 99.9);
});

test("it turns itself off when the frames are slow, and not for a few slow ones", () => {
    assert.equal(devagar(Array(40).fill(16)), false);
    assert.equal(devagar(Array(40).fill(80)), true);
    assert.equal(devagar(Array(10).fill(200)), false, "too few frames to judge");
    assert.equal(devagar([...Array(30).fill(16), 300, 300, 300, 16, 16]), false, "a few stalls do not count");
    assert.equal(devagar([...Array(10).fill(16), ...Array(24).fill(70)]), true);
});

test("it rests only when everything is at its target and nothing turns", () => {
    const t = { cx: 10, cy: 10, hw: 20, hh: 20, angulo: 0, esc: 1 };
    assert.equal(emRepouso({ ...t }, t, false), true);
    assert.equal(emRepouso({ ...t }, t, true), false);
    assert.equal(emRepouso({ ...t, cx: 12 }, t, false), false);
});

// ---- the contrast of every pair of text and ground of the identity (docs/MARCA.md), WCAG 2: at least 4.5:1
const lum = hex => {
    const [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255).map(v => v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const razao = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
const PARES = {
    "claro: texto sobre fundo": ["#1B1F24", "#F3F5F8"], "claro: texto sobre camada": ["#1B1F24", "#FFFFFF"],
    "claro: texto secundario sobre fundo": ["#5B6472", "#F3F5F8"], "claro: texto secundario sobre camada": ["#5B6472", "#FFFFFF"],
    "claro: acento sobre fundo": ["#1F5FA8", "#F3F5F8"], "claro: texto sobre acento": ["#FFFFFF", "#1F5FA8"],
    "claro: sucesso sobre camada": ["#1D7A57", "#FFFFFF"], "claro: aviso sobre camada": ["#8F5F07", "#FFFFFF"], "claro: erro sobre camada": ["#C0392B", "#FFFFFF"],
    "escuro: texto sobre fundo": ["#F1F4F8", "#1A1F27"], "escuro: texto sobre cartao": ["#F1F4F8", "#2A313C"],
    "escuro: texto secundario sobre fundo": ["#A9B2BF", "#1A1F27"], "escuro: texto secundario sobre cartao": ["#A9B2BF", "#2A313C"],
    "escuro: acento sobre fundo": ["#6AAEF0", "#1A1F27"], "escuro: texto sobre acento": ["#0B1E36", "#6AAEF0"],
    "escuro: sucesso sobre cartao": ["#4FC08D", "#2A313C"], "escuro: aviso sobre cartao": ["#E8B55A", "#2A313C"], "escuro: erro sobre cartao": ["#FF8F86", "#2A313C"],
    "barra lateral: nevoa sobre noite": ["#D8E8F7", "#0B1E36"], "barra lateral: atual, branco sobre azul Koema": ["#FFFFFF", "#1F5FA8"],
    "barra lateral: itens ainda sem uso (#9FB4CC) sobre noite": ["#9FB4CC", "#0B1E36"],
    "slides: texto sobre noite": ["#C9D7E6", "#0B1E36"], "slides: numero (azul-claro) sobre madrugada": ["#6AAEF0", "#12345A"],
};
for (const [nome, [a, b]] of Object.entries(PARES)) {
    test(`contrast >= 4.5: ${nome}`, () => assert.ok(razao(a, b) >= 4.5, `${nome}: ${razao(a, b).toFixed(2)}`));
}

test("the stylesheet uses exactly the colours of the identity for the side bar", () => {
    const css = readFileSync(fileURLToPath(new URL("../koema-visual.scss", import.meta.url)), "utf8");
    for (const hex of ["#0b1e36", "#d8e8f7", "#1f5fa8", "#6aaef0", "#c07a45", "#f3f5f8", "#1a1f27"]) assert.ok(css.includes(hex), hex);
});
