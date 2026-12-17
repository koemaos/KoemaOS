# Test of anaconda-webui-koema (GPL-3.0-or-later): what the package installs is where the installer and
# Cockpit look for it on Arch, and nothing of the remote mode is there.
import gzip
import os
import re
import subprocess
import unittest

PAGE = "/usr/share/cockpit/anaconda-webui"


def read(name):
    # the page ships most files compressed (cockpit-ws serves the .gz as the file itself)
    path = os.path.join(PAGE, name)
    return (gzip.open(path) if name.endswith(".gz") else open(path, "rb")).read()


class Package(unittest.TestCase):
    def test_the_page_and_the_arch_paths_are_there(self):
        for path in ("/usr/share/cockpit/anaconda-webui/index.html",  # anaconda.is_webui_supported looks for the folder
                     "/usr/share/anaconda/firefox-theme/koemaos/user.js",
                     "/usr/libexec/anaconda/webui-desktop",  # pyanaconda/ui/webui runs this one
                     "/usr/libexec/anaconda/cockpit-coproc-wrapper.sh",
                     "/usr/lib/systemd/system/webui-cockpit-ws.service",
                     "/etc/anaconda/cockpit/cockpit.conf",
                     "/usr/lib/cockpit/cockpit-ws",  # what the wrapper runs: Arch's paths, not Fedora's
                     "/usr/bin/cockpit-bridge"):
            self.assertTrue(os.path.exists(path), path)

    def test_the_scripts_have_valid_syntax(self):
        for script in ("webui-desktop", "cockpit-coproc-wrapper.sh"):
            subprocess.run(["bash", "-n", "/usr/libexec/anaconda/" + script], check=True)

    def test_the_web_service_listens_only_on_localhost_and_there_is_no_remote_mode(self):
        wrapper = open("/usr/libexec/anaconda/cockpit-coproc-wrapper.sh").read()
        self.assertIn("-a 127.0.0.1", wrapper)
        for text in (wrapper, open("/usr/libexec/anaconda/webui-desktop").read()):
            self.assertNotIn("0.0.0.0", text)
            self.assertNotIn("for-tls-proxy", text)
        for path in ("/usr/libexec/anaconda/webui-tls-proxy", "/usr/libexec/anaconda/cockpit-pin-auth",
                     "/usr/share/anaconda/cockpit/conf.d/50-remote-auth.conf"):
            self.assertFalse(os.path.exists(path), path)

    def test_cockpit_ws_knows_the_options_the_wrapper_passes(self):
        out = subprocess.run(["/usr/lib/cockpit/cockpit-ws", "--help"], capture_output=True, text=True)
        for option in ("--local-session", "--address", "--port"):
            self.assertIn(option, out.stdout + out.stderr)

    def test_the_installer_launcher_is_in_the_installer_package(self):
        import pyanaconda.ui.webui as webui
        self.assertTrue(hasattr(webui, "CockpitUserInterface"))

    def test_the_page_is_the_one_built_here_not_the_ready_made_one(self):
        # the ready-made page has the Fedora feedback QR code and forum link (patch 0001 takes them out)
        self.assertFalse(os.path.exists(PAGE + "/qr-code-feedback.svg"))
        for name in sorted(os.listdir(PAGE)):
            self.assertNotIn(b"discussion.fedoraproject.org", read(name), name)
        # a production build: minified, so a few hundred lines, not the many thousands of a development one
        self.assertLess(read("index.js.gz").count(b"\n"), 2000)
        self.assertEqual(read("VERSION.txt").strip(), b"90")

    def test_there_are_no_source_maps(self):
        self.assertEqual([n for n in os.listdir(PAGE) if n.endswith(".map")], [])

    def test_the_entry_files_and_the_licence_texts_of_the_bundled_libraries_are_there(self):
        for name in ("index.html", "login.html", "manifest.json", "index.js.gz", "index.css.gz", "anacondaLogin.js",
                     "anacondaLogin.css", "index.js.LEGAL.txt", "anacondaLogin.js.LEGAL.txt"):
            self.assertTrue(os.path.exists(os.path.join(PAGE, name)), name)

    def test_the_licence_text_of_every_bundled_npm_library_is_installed(self):
        base = "/usr/share/licenses/anaconda-webui-koema"
        for name in ("react", "@patternfly/react-core", "lodash", "source-map", "tslib"):
            self.assertTrue(any(f.startswith("LICENSE") for f in os.listdir(os.path.join(base, "npm", name))), name)

    def test_the_window_shows_the_page_and_nothing_else(self):
        theme = "/usr/share/anaconda/firefox-theme/koemaos"
        css = open(theme + "/chrome/userChrome.css").read()
        # the whole toolbox is hidden whatever the number of tabs: no :has(tab:only-of-type) condition
        self.assertIn("#navigator-toolbox", css)
        self.assertIn("visibility: collapse !important", css)
        self.assertNotIn("only-of-type", css)
        prefs = open(theme + "/user.js").read()
        self.assertIn('user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);', prefs)
        self.assertIn('user_pref("devtools.policy.disabled", true);', prefs)
        self.assertIn('user_pref("dom.require_user_interaction_for_beforeunload", false);', prefs)
        self.assertIn('user_pref("intl.accept_languages", "pt-BR, pt, en-US, en");', prefs)
        self.assertIn('"sizemode":"maximized"', open(theme + "/xulstore.json").read())
        # the upstream profiles of Fedora's live and installer are not installed
        for other in ("live", "default", "extlink"):
            self.assertFalse(os.path.exists(os.path.join("/usr/share/anaconda/firefox-theme", other)), other)

    def test_the_window_has_the_application_id_of_the_installer_shortcut_and_the_service_stops_with_it(self):
        script = open("/usr/libexec/anaconda/webui-desktop").read()
        self.assertIn("APP_ID=koemaos-instalar", script)
        self.assertIn('--name "$APP_ID" --class "$APP_ID"', script)
        # whatever the way out (the window closed, SIGTERM from the page's Quit), the web service stops
        self.assertIn("systemctl stop webui-cockpit-ws", script)
        self.assertRegex(script, r"trap cleanup EXIT")
        self.assertRegex(script, r"trap 'exit 143' INT QUIT PIPE TERM HUP")
        # the browser opens after the installer wrote its configuration, which the page reads once
        self.assertLess(script.index("/run/anaconda/anaconda.conf"), script.index("firefox --new-instance"))
        # no remote mode
        self.assertNotIn("getopts t:r", script)
        self.assertEqual(subprocess.run(["/usr/libexec/anaconda/webui-desktop", "-r", "1"],
                                        capture_output=True).returncode, 1)

    def test_the_page_says_koemaos_and_not_fedora_nor_bugzilla(self):
        index = open(PAGE + "/index.html").read()
        self.assertIn("<title translate>Install KoemaOS</title>", index)
        self.assertNotIn("Anaconda Web UI", index)
        pt = read("po.pt_BR.js.gz")
        es = read("po.es.js.gz")
        for catalog, text in ((pt, "Instalar o KoemaOS"), (es, "Instalar KoemaOS")):
            self.assertRegex(catalog.decode(), r'"Install KoemaOS":\s*\[\s*null,\s*"%s"' % text)
        js = read("index.js.gz")
        for gone in (b"bugzilla.redhat.com", b"Reinstall Fedora", b"Welcome to Fedora Linux",
                     b"Fedora linux requires", b"REDHAT_BUGZILLA_PRODUCT", b"fedora_contrib_private"):
            self.assertNotIn(gone, js, gone)
        # the report goes to the address of the system's os-release
        self.assertIn(b"BUG_REPORT_URL", js)
        self.assertIn(b"Report this problem at $0.", js)
        self.assertEqual([n for n in os.listdir(PAGE) if "bugzilla" in n.lower()], [])

    def test_closing_the_window_asks_to_confirm_and_a_reload_of_the_page_does_not(self):
        js = read("index.js.gz").decode()
        # the handler cancels the event (Firefox asks only then) unless the page is reloading itself...
        self.assertRegex(js, r'=>\{if\(!\w+\(\)\)return \w+\.preventDefault\(\),""\};window\.addEventListener\("beforeunload"')
        # ...and the page's own reloads (the language) go through a function that says so first
        self.assertRegex(js, r"=>\{\w+=!0,window\.location\.reload\(!0\)\}")

    def test_portuguese_and_spanish_are_translated(self):
        pt = read("po.pt_BR.js.gz")
        self.assertIn(b'"language": "pt_BR"', pt)
        self.assertIn("Bem-vindo. Vamos instalar o $0 agora.".encode(), pt)
        es = read("po.es.js.gz")
        self.assertIn(b'"language": "es"', es)
        self.assertIn("Le damos la bienvenida. Ahora instalemos $0.".encode(), es)
        self.assertTrue(os.path.exists(PAGE + "/po.manifest.pt_BR.js.gz"))
        self.assertTrue(os.path.exists(PAGE + "/po.manifest.es.js.gz"))


if __name__ == "__main__":
    unittest.main()
