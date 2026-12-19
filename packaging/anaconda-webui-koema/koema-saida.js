// When closing the installer's window must ask the browser to confirm. The installation running is the only
// time something is lost (the disk is half written); before it starts and after it ends the window closes at once.
// The page's own exit (the Quit button, "Exit to live desktop") and its own reloads (the language) never ask.
// installationStatus is the one the installer's Boss module reports: "not_started", "running", "succeeded" or "failed".
export const asksBeforeLeaving = ({ installationStatus, exiting, reloading }) =>
    installationStatus === "running" && !exiting && !reloading;

// Whether the language chosen on the first screen makes Firefox reopen: only when Firefox shows its own interface
// (the box that asks to confirm closing the window) in another one. Names are compared without the encoding
// ("es_MX.UTF-8" is "es_MX"); when either is not known nothing reopens.
const localeOf = (name) => String(name ?? "").trim().split(".")[0];
export const reopensFirefox = ({ chosen, firefoxLang }) =>
    localeOf(chosen) !== "" && localeOf(firefoxLang) !== "" && localeOf(chosen) !== localeOf(firefoxLang);
