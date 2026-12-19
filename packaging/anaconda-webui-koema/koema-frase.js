// SPDX-License-Identifier: LGPL-2.1-or-later
// The passphrases of the encrypted disk: what the boot can be asked for, and the recovery one the installer makes.
// Both are typed when the computer starts, before any keyboard layout is loaded, so they are printable ASCII.

export const isAscii = senha => /^[\x20-\x7E]*$/.test(senha);

// 31 symbols: no 0, o, 1, i, l (the ones mistaken for one another when copied by hand)
export const ALFABETO = "abcdefghjkmnpqrstuvwxyz23456789";
export const GRUPOS = 6;
export const POR_GRUPO = 4;

// 24 symbols, about 118 bits, from a source of random bytes; bytes above the last full multiple of the alphabet are
// thrown away so that no symbol is likelier than another
export const newRecoveryPassphrase = (aleatorio = n => crypto.getRandomValues(new Uint8Array(n))) => {
    const limite = 256 - (256 % ALFABETO.length);
    let senha = "";
    while (senha.length < GRUPOS * POR_GRUPO) {
        for (const byte of aleatorio(32)) {
            if (byte < limite && senha.length < GRUPOS * POR_GRUPO) senha += ALFABETO[byte % ALFABETO.length];
        }
    }
    return senha;
};
