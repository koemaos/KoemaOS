/*
 * SPDX-License-Identifier: LGPL-2.1-or-later
 * The pieces of the KoemaOS look that need markup: Biá, the moving ground of Boas-vindas, the slides of the
 * installation. Written for KoemaOS. The drawings come from the identity (koema/*.svg, shipped with the page).
 */
import cockpit from "cockpit";

import React, { useEffect, useRef, useState } from "react";

const _ = cockpit.gettext;
const N_ = cockpit.noop;

// the slides of MARCA.md section 10, as text (translatable) with their drawing; only what KoemaOS does today
const SLIDES = [
    { img: "bia-ola", title: N_("Welcome to your new system"), text: N_("While the installation goes on, meet what already comes with it.") },
    { img: "koema-store", title: N_("The Store"), text: N_("Find, install and remove apps in one place.") },
    { img: "koema-dispositivos", title: N_("Your hardware, recognized"), text: N_("If your computer asks for a driver of its own, like NVIDIA's or the Broadcom Wi-Fi, KoemaOS helps you install it.") },
    { img: "koema-configuracoes", title: N_("Light or dark, your way"), text: N_("Switch the theme whenever you like, in the appearance settings.") },
    { img: "bia-padrao", title: N_("Almost there"), text: N_("When it finishes, restart the computer and remove the USB stick.") },
];
const SLIDE_MS = 9000;

// Biá, decorative: the sentence next to her says everything
export const Bia = ({ className, pose }) => <img alt="" aria-hidden="true" className={className} src={`koema/bia-${pose}.svg`} />;

// the ground of Boas-vindas: translucent feathers that open slowly (CSS only; still with reduced motion)
export const Plumagem = () => {
    const ref = useRef(null);

    useEffect(() => {
        if (window.matchMedia?.("(prefers-reduced-motion: reduce)").matches) return undefined;
        const t0 = Date.now();
        // one step a second, a triangle wave of 32 s: no animation for the browser to draw at every frame
        const tick = () => {
            const x = ((Date.now() - t0) / 16000) % 2;
            ref.current?.style.setProperty("--t", (x < 1 ? x * 2 - 1 : 3 - x * 2).toFixed(3));
        };
        const timer = setInterval(tick, 1000);
        return () => clearInterval(timer);
    }, []);

    return (
        <div aria-hidden="true" className="koema-plumagem" ref={ref}>
            {[0, 1, 2, 3, 4, 5, 6, 7].map(n => <i key={n} style={{ "--n": n }} />)}
        </div>
    );
};

export const BoasVindas = () => (
    <div className="koema-boas-vindas-bia">
        <Bia className="koema-bia-ola" pose="ola" />
        <p className="koema-acolhida">{_("Glad to have you here. Pick your language and keyboard; we do the rest together, step by step.")}</p>
    </div>
);

export const SlidesDaInstalacao = () => {
    const [atual, setAtual] = useState(0);
    const [pausado, setPausado] = useState(false);

    useEffect(() => {
        if (pausado) return undefined;
        const t = setInterval(() => setAtual(i => (i + 1) % SLIDES.length), SLIDE_MS);
        return () => clearInterval(t);
    }, [pausado]);

    const s = SLIDES[atual];
    return (
        <section aria-label={_("While you wait")} className="koema-slides" id="koema-slides">
            <div className="koema-slide" key={atual}>
                <div className="koema-slide-texto">
                    <div className="koema-slide-n">{cockpit.format(_("$0 of $1"), atual + 1, SLIDES.length)}</div>
                    <h3>{_(s.title)}</h3>
                    <p>{_(s.text)}</p>
                </div>
                <img alt="" aria-hidden="true" src={`koema/${s.img}.svg`} />
            </div>
            <div className="koema-slides-controle">
                <span aria-hidden="true" className="koema-pontos">
                    {SLIDES.map((_s, i) => <i className={i === atual ? "koema-ponto-atual" : ""} key={i} />)}
                </span>
                <button className="koema-pausa" onClick={() => setPausado(p => !p)} type="button">
                    {pausado ? _("Resume the slides") : _("Pause the slides")}
                </button>
            </div>
        </section>
    );
};
