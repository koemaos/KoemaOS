/* global user_pref */
// Firefox profile of the KoemaOS installer window (derived from the "live" profile of anaconda-webui,
// LGPL-2.1-or-later): the page and nothing else. It is copied to a throwaway folder at every start.

// Let us use userChrome.css
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);

// We want to use :has()
user_pref("layout.css.has-selector.enabled", true);

// No developer tools, no about:config warning page
user_pref("devtools.policy.disabled", true);
user_pref("browser.aboutConfig.showWarning", false);

// The first load of the page is in the language of the live system (the installer's own is only known after
// it starts, and the page reloads itself in it): without this the first paint is in English
user_pref("intl.accept_languages", "pt-BR, pt, en-US, en");

// Don't have any startup page, nor first run and "what's new" pages
user_pref("browser.startup.page", 0);
user_pref("browser.startup.homepage", "about:blank");
user_pref("browser.startup.homepage_override.once", "");
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("startup.homepage_welcome_url", "");
user_pref("startup.homepage_welcome_url.additional", "");
user_pref("datareporting.policy.firstRunURL", "");
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("trailhead.firstrun.didSeeAboutWelcome", true);

// Closing the window asks to confirm even before the page was clicked on (the installer's page asks the
// browser to confirm leaving it: a window closed by mistake would end the installation)
user_pref("dom.require_user_interaction_for_beforeunload", false);

// Hide the bookmarks
user_pref("browser.toolbars.bookmarks.visibility", "never");

// Don't show anything special in the new tab page
user_pref("browser.newtabpage.activity-stream.default.sites", "");
user_pref("browser.newtabpage.activity-stream.showSponsored", false);
user_pref("browser.newtabpage.activity-stream.showSponsoredTopSites", false);

// Remove UI stuff
user_pref("browser.uiCustomization.state", "{\"placements\":{\"widget-overflow-fixed-list\":[],\"unified-extensions-area\":[],\"nav-bar\":[\"back-button\",\"forward-button\",\"stop-reload-button\",\"urlbar-container\",\"downloads-button\",\"unified-extensions-button\"],\"toolbar-menubar\":[\"menubar-items\"],\"TabsToolbar\":[\"tabbrowser-tabs\",\"alltabs-button\"],\"PersonalToolbar\":[\"personal-bookmarks\"]},\"seen\":[\"save-to-pocket-button\",\"developer-button\"],\"dirtyAreaCache\":[\"nav-bar\",\"TabsToolbar\",\"toolbar-menubar\",\"PersonalToolbar\"],\"currentVersion\":19,\"newElementCount\":3}");

// Don't set a placeholder for the tab before the page loads and sets title
user_pref("browser.urlbar.placeholderName", "");

// Turn off calling home
user_pref("app.normandy.enabled", false);
user_pref("browser.discovery.enabled", false);
user_pref("datareporting.healthreport.uploadEnabled", false);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("toolkit.telemetry.unified", false);

// Don't show `Allow this site to open the PROTOCOL link with APPLICATION` dialog
user_pref("network.protocol-handler.warn-external-default", false);
user_pref("network.protocol-handler.external.anaconda-gnome-control-center", true);
user_pref("network.protocol-handler.external.extlink", true);

// Don't show the `This site is trying to open a popup` dialog
user_pref("dom.disable_open_during_load", false);

// Disable password manager popups
user_pref("signon.showAutoCompleteFooter", false);
user_pref("signon.rememberSignons", false);

// Disable the translate popup
user_pref("browser.translations.enable", false);
