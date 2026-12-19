// When closing the installer's window asks the browser to confirm: only while the installation runs.
import test from "node:test";
import assert from "node:assert/strict";

import { asksBeforeLeaving, reopensFirefox } from "../koema-saida.js";

const asks = (installationStatus, extra = {}) => asksBeforeLeaving({ exiting: false, installationStatus, reloading: false, ...extra });

test("it asks while the installation runs", () => {
    assert.equal(asks("running"), true);
});

test("it does not ask before the installation starts, nor after it ended, nor before the status is known", () => {
    for (const status of ["not_started", "succeeded", "failed", null, undefined]) {
        assert.equal(asks(status), false, String(status));
    }
});

test("the page's own reload and its own exit never ask, even while the installation runs", () => {
    assert.equal(asks("running", { reloading: true }), false);
    assert.equal(asks("running", { exiting: true }), false);
});

test("Firefox reopens only when the chosen language is not the one it shows its own interface in", () => {
    assert.equal(reopensFirefox({ chosen: "es_MX.UTF-8", firefoxLang: "pt_BR.UTF-8" }), true);
    assert.equal(reopensFirefox({ chosen: "en_US.UTF-8", firefoxLang: "es_MX.UTF-8\n" }), true);
    assert.equal(reopensFirefox({ chosen: "pt_BR.UTF-8", firefoxLang: "pt_BR.UTF-8\n" }), false);
    assert.equal(reopensFirefox({ chosen: "pt_BR", firefoxLang: "pt_BR.UTF-8" }), false, "the encoding does not count");
});
test("Firefox does not reopen when the language it runs in, or the chosen one, is not known", () => {
    for (const firefoxLang of [null, undefined, "", "\n"]) {
        assert.equal(reopensFirefox({ chosen: "es_MX.UTF-8", firefoxLang }), false, String(firefoxLang));
    }
    assert.equal(reopensFirefox({ chosen: "", firefoxLang: "pt_BR.UTF-8" }), false);
    assert.equal(reopensFirefox({ chosen: undefined, firefoxLang: "pt_BR.UTF-8" }), false);
});
