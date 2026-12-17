// SPDX-License-Identifier: LGPL-2.1-or-later
// Pure geometry and decisions of the installer's cursor effect (the four corners). No DOM here, so node can test it.
// Written for KoemaOS from the description of the effect, with no code of any other project.

export const BRACO = 16; // side of each piece (the L is its top-left corner), in px
export const ESCALA_PONTEIRO = 0.7; // the pieces are smaller around the pointer than around an element
export const LADO_PONTEIRO = 34; // side of the square that turns around the pointer, in px

// The four corners of a rectangle (half sizes hw x hh, centre cx,cy) turned by `angulo` degrees. Each corner is a
// square piece of side `braco` that shows an L; piece i is the top-left piece turned by 90*i, so after the whole
// group is turned by `angulo` the L's still look at the centre. Returns the centre of each piece and its rotation.
export function cantos({ cx, cy, hw, hh, braco, angulo }) {
    const r = (angulo * Math.PI) / 180;
    const cos = Math.cos(r);
    const sin = Math.sin(r);
    const ox = Math.max(hw - braco / 2, 0);
    const oy = Math.max(hh - braco / 2, 0);
    const base = [[-ox, -oy], [ox, -oy], [ox, oy], [-ox, oy]]; // top-left, top-right, bottom-right, bottom-left
    return base.map(([x, y], i) => ({
        x: cx + x * cos - y * sin,
        y: cy + x * sin + y * cos,
        rot: angulo + 90 * i,
    }));
}

// The box the corners take when they hug an element: a few px outside it, leaning towards the pointer.
// rect: {left, top, width, height}; ponteiro: {x, y}; returns the parameters for cantos().
export function caixaDoAlvo(rect, ponteiro, { margem = 5, inclina = 4 } = {}) {
    const mx = rect.left + rect.width / 2;
    const my = rect.top + rect.height / 2;
    const tx = Math.max(-1, Math.min(1, (ponteiro.x - mx) / Math.max(rect.width / 2, 1)));
    const ty = Math.max(-1, Math.min(1, (ponteiro.y - my) / Math.max(rect.height / 2, 1)));
    return {
        cx: mx + tx * inclina,
        cy: my + ty * inclina,
        hw: rect.width / 2 + margem,
        hh: rect.height / 2 + margem,
        angulo: 0,
    };
}

// The smallest box around all the rectangles that have a size; null when none has.
export function uniao(rects) {
    const rs = rects.filter(r => r.width > 0 && r.height > 0);
    if (rs.length === 0) return null;
    const left = Math.min(...rs.map(r => r.left));
    const top = Math.min(...rs.map(r => r.top));
    return {
        left, top,
        width: Math.max(...rs.map(r => r.left + r.width)) - left,
        height: Math.max(...rs.map(r => r.top + r.height)) - top,
    };
}

// Rounding of the elbow of each L for an element with border radius `raio`: it follows the element's rounding plus
// the margin, never more than the arm of the L nor than half of the smaller side of the box it hugs.
export function cotoveloDoCanto(raio, { margem = 5, braco = BRACO, largura = 40, altura = 40 } = {}) {
    const metade = Math.min(largura, altura) / 2 + margem;
    return Math.max(0, Math.min(raio + margem, braco, metade));
}

// Exponential smoothing independent of the frame rate: `vel` is the speed (1/s).
export function suaviza(atual, alvo, vel, dt) {
    return atual + (alvo - atual) * (1 - Math.exp(-vel * dt));
}

// Is the effect too slow to be worth having? dts: frame times in ms, only of frames drawn in a burst of activity.
// Slow = the median of the last `n` frames over `limite` ms (below about 20 fps).
export function devagar(dts, { n = 24, limite = 50 } = {}) {
    if (dts.length < n) return false;
    const ultimos = dts.slice(-n).sort((a, b) => a - b);
    return ultimos[n >> 1] > limite;
}

// Does the effect rest? Everything is at its target and nothing turns.
export function emRepouso(atual, alvo, girando, eps = 0.15) {
    if (girando) return false;
    return Object.keys(alvo).every(k => Math.abs(atual[k] - alvo[k]) < eps);
}
