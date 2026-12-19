// The passphrases of the encrypted disk: the ASCII rule and the recovery passphrase the installer makes.
import test from "node:test";
import assert from "node:assert/strict";

import { ALFABETO, GRUPOS, POR_GRUPO, isAscii, newRecoveryPassphrase } from "../koema-frase.js";

test("a passphrase is printable ASCII or it is refused", () => {
    assert.equal(isAscii("correct horse 42!~"), true);
    assert.equal(isAscii(""), true);
    for (const ruim of ["a\u00e7\u00e3o", "senha\u00e9", "\u00fcber", "x\u20ac", "tab\tkey", "del\x7f", "emoji\u{1F600}"]) {
        assert.equal(isAscii(ruim), false, ruim);
    }
});

test("the recovery passphrase has 24 symbols of the alphabet, all ASCII", () => {
    for (let i = 0; i < 200; i++) {
        const s = newRecoveryPassphrase();
        assert.equal(s.length, GRUPOS * POR_GRUPO);
        assert.ok([...s].every(c => ALFABETO.includes(c)), s);
        assert.equal(isAscii(s), true);
    }
    assert.ok(!/[01oil]/.test(ALFABETO));
});

test("it does not repeat and is not biased (31 symbols, bytes over 247 thrown away)", () => {
    const vistos = new Set();
    const contagem = {};
    for (let i = 0; i < 4000; i++) {
        const s = newRecoveryPassphrase();
        vistos.add(s);
        for (const c of s) contagem[c] = (contagem[c] ?? 0) + 1;
    }
    assert.equal(vistos.size, 4000);
    const media = 4000 * 24 / ALFABETO.length;
    for (const c of ALFABETO) assert.ok(Math.abs(contagem[c] - media) < media * 0.15, `${c}: ${contagem[c]} against ${media}`);
});

test("bytes above the last full multiple of the alphabet are never used", () => {
    // 248..255 would favour the first symbols: a source that gives only those must still end with nothing but fresh bytes
    let chamadas = 0;
    const fonte = n => { chamadas++; return new Uint8Array(n).fill(chamadas < 3 ? 255 : 5); };
    const s = newRecoveryPassphrase(fonte);
    assert.equal(s, ALFABETO[5].repeat(24));
    assert.ok(chamadas >= 3);
});
