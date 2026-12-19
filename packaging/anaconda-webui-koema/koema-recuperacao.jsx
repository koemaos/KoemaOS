// SPDX-License-Identifier: LGPL-2.1-or-later
// The recovery passphrase on the encryption screen: made by the page (koema-frase.js), shown once, and the person says
// they wrote it down before going on. Plain elements with PatternFly's classes: the page's stylesheet does the rest.
import cockpit from "cockpit";

import React from "react";

import { GRUPOS, POR_GRUPO } from "./koema-frase.js";

const _ = cockpit.gettext;

export const RecoveryPassphrase = ({ acknowledged, hidden, idPrefix, onAcknowledge, onNew, passphrase }) => {
    if (!passphrase) return null;

    const titulo = <h4 className="pf-v6-c-title pf-m-md">{_("Recovery passphrase")}</h4>;

    if (hidden) {
        return (
            <div className="koema-recuperacao" id={idPrefix + "-recovery"}>
                {titulo}
                <p>{_("The recovery passphrase was already shown and is not shown again. If you did not write it down, make a new one.")}</p>
                <button id={idPrefix + "-recovery-new"} type="button" className="pf-v6-c-button pf-m-secondary" onClick={onNew}>
                    {_("Make a new recovery passphrase")}
                </button>
            </div>
        );
    }

    const grupos = Array.from({ length: GRUPOS }, (_x, i) => passphrase.slice(i * POR_GRUPO, (i + 1) * POR_GRUPO));
    return (
        <div className="koema-recuperacao" id={idPrefix + "-recovery"}>
            {titulo}
            <p>{_("It opens the disk if you forget the passphrase above. Write it down now, on paper: it is shown only on this screen and never again.")}</p>
            <div className="koema-recuperacao-codigo" id={idPrefix + "-recovery-code"} aria-label={_("Recovery passphrase")} role="group">
                {grupos.map((g, i) => <span key={i} className="koema-recuperacao-grupo">{g}</span>)}
            </div>
            <p className="koema-recuperacao-aviso">{_("Type it all together, with no spaces. Anyone who has it can open the disk: keep it in a safe place.")}</p>
            <div className="pf-v6-c-check">
                <input
                  id={idPrefix + "-recovery-ack"}
                  className="pf-v6-c-check__input"
                  type="checkbox"
                  checked={acknowledged}
                  onChange={ev => onAcknowledge(ev.target.checked)}
                />
                <label className="pf-v6-c-check__label" htmlFor={idPrefix + "-recovery-ack"}>
                    {_("I wrote down the recovery passphrase")}
                </label>
            </div>
        </div>
    );
};
