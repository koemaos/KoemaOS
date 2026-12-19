# Tests of the zone, locale and keyboard steps (GPL-3.0-or-later), in a temporary root.
import gettext
import locale
import os
import subprocess
import tempfile
import unittest
from unittest import mock

from pyanaconda.core.configuration.anaconda import AnacondaConfiguration
from pyanaconda.localization import get_suggested_timezone
from pyanaconda.modules.localization import installation
from pyanaconda.modules.timezone.timezone import TimezoneService
from pyanaconda.modules.timezone.timezone_interface import TimezoneInterface
from pyanaconda.timezone import NTP_SERVICE


def _root():
    root = tempfile.mkdtemp()
    os.makedirs(root + "/etc")
    return root


class Zone(unittest.TestCase):
    def test_portuguese_of_brazil_suggests_sao_paulo(self):
        self.assertEqual(get_suggested_timezone("pt_BR.UTF-8"), "America/Sao_Paulo")

    def test_spanish_of_mexico_suggests_mexico_city_and_the_others_their_own(self):
        # langtable lists Tijuana first for es_MX
        self.assertEqual(get_suggested_timezone("es_MX.UTF-8"), "America/Mexico_City")
        self.assertEqual(get_suggested_timezone("es_ES.UTF-8"), "Europe/Madrid")
        self.assertEqual(get_suggested_timezone("es_CO.UTF-8"), "America/Bogota")

    def test_a_bad_locale_suggests_nothing(self):
        self.assertEqual(get_suggested_timezone("nao e locale"), "")

    def test_the_automatic_time_is_timesyncd(self):
        self.assertEqual(NTP_SERVICE, "systemd-timesyncd")

    def test_the_profile_has_no_geolocation(self):
        conf = AnacondaConfiguration.from_defaults()
        conf.read("/etc/anaconda/profile.d/koema.conf")
        self.assertEqual(conf.timezone.geolocation_provider, "")
        self.assertFalse(conf.localization.use_geolocation)


class ModuleZone(unittest.TestCase):
    """The Timezone module suggests the zone of the language whoever sets it: the text interface and
    the web page tell the modules their language through the Boss (SetLocale)."""

    def setUp(self):
        # the container has no generated locales: setlocale is not what is tried here
        patcher = mock.patch("pyanaconda.modules.common.base.base.setlocale")
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(os.environ.update, {"LANG": os.environ.get("LANG", "C")})
        self.module = TimezoneService()

    def test_the_default_is_not_what_the_language_says(self):
        self.assertEqual(self.module.timezone, "America/New_York")

    def test_each_language_suggests_its_own_zone(self):
        for locale, zone in (("pt_BR.UTF-8", "America/Sao_Paulo"), ("es_ES.UTF-8", "Europe/Madrid"),
                             ("en_US.UTF-8", "America/New_York")):
            self.module.set_locale(locale)
            self.assertEqual(self.module.timezone, zone, locale)

    def test_the_zone_follows_the_language_until_the_person_chooses_one(self):
        self.module.set_locale("pt_BR.UTF-8")
        self.assertEqual(self.module.timezone, "America/Sao_Paulo")
        self.module.set_locale("es_ES.UTF-8")
        self.assertEqual(self.module.timezone, "Europe/Madrid")
        self.module.set_timezone("Europe/Lisbon")
        self.module.set_locale("pt_BR.UTF-8")
        self.assertEqual(self.module.timezone, "Europe/Lisbon")

    def test_a_locale_that_has_no_zone_changes_nothing(self):
        self.module.set_locale("pt_BR.UTF-8")
        self.module.set_locale("nao e locale")
        self.assertEqual(self.module.timezone, "America/Sao_Paulo")

    def test_the_change_of_the_zone_by_the_language_is_announced_to_the_interfaces(self):
        # SetLocale does not emit PropertiesChanged by itself: the web page learns the zone from it
        interface = TimezoneInterface(self.module)
        announced = []
        interface.PropertiesChanged.connect(lambda name, changed, invalidated: announced.append(changed))
        self.module.set_locale("pt_BR.UTF-8")
        self.assertEqual(announced[-1]["Timezone"].get_string(), "America/Sao_Paulo")

    def test_the_zone_is_set_even_if_the_locale_is_not_generated(self):
        with mock.patch("pyanaconda.modules.common.base.base.setlocale", side_effect=locale.Error):
            with self.assertRaises(locale.Error):
                self.module.set_locale("es_ES.UTF-8")
        self.assertEqual(self.module.timezone, "Europe/Madrid")


class Locale(unittest.TestCase):
    def _run(self, lang):
        root = _root()
        task = installation.LanguageInstallationTask(root, lang)
        with mock.patch.object(installation, "execWithRedirect", return_value=0) as run:
            task._generate_locales()
        with open(root + "/etc/locale.gen") as fobj:
            return fobj.read(), run

    def test_the_chosen_locale_and_en_us_are_generated_in_the_target(self):
        text, run = self._run("pt_BR.UTF-8")
        self.assertEqual(text, "en_US.UTF-8 UTF-8\npt_BR.UTF-8 UTF-8\nes_MX.UTF-8 UTF-8\n")
        self.assertEqual(run.call_args[0][0], "locale-gen")
        self.assertIn("root", run.call_args[1])  # it runs inside the target

    def test_the_three_page_languages_are_listed_once_and_another_is_added(self):
        self.assertEqual(self._run("en_US.UTF-8")[0], "en_US.UTF-8 UTF-8\npt_BR.UTF-8 UTF-8\nes_MX.UTF-8 UTF-8\n")
        self.assertEqual(self._run("es_MX.UTF-8")[0], "en_US.UTF-8 UTF-8\npt_BR.UTF-8 UTF-8\nes_MX.UTF-8 UTF-8\n")
        self.assertEqual(self._run("es_AR.UTF-8")[0], "en_US.UTF-8 UTF-8\npt_BR.UTF-8 UTF-8\nes_MX.UTF-8 UTF-8\nes_AR.UTF-8 UTF-8\n")

    def test_a_locale_with_a_modifier_is_left_to_the_fallback(self):
        self.assertEqual(self._run("sr_RS@latin")[0], "en_US.UTF-8 UTF-8\npt_BR.UTF-8 UTF-8\nes_MX.UTF-8 UTF-8\n")


class Keyboard(unittest.TestCase):
    def test_layouts_go_to_etc_environment_for_koema_comp(self):
        root = _root()
        with open(root + "/etc/environment", "w") as fobj:
            fobj.write("EDITOR=vi\nXKB_DEFAULT_LAYOUT=us\n")
        installation.write_environment_layouts(["br", "cz (qwerty)"], ["grp:alt_shift_toggle"], root)
        with open(root + "/etc/environment") as fobj:
            self.assertEqual(
                fobj.read(),
                "EDITOR=vi\nXKB_DEFAULT_LAYOUT=br,cz\nXKB_DEFAULT_VARIANT=,qwerty\n"
                "XKB_DEFAULT_OPTIONS=grp:alt_shift_toggle\n",
            )

    def test_one_layout_without_variant(self):
        root = _root()
        installation.write_environment_layouts(["br"], [], root)
        with open(root + "/etc/environment") as fobj:
            self.assertEqual(fobj.read(), "XKB_DEFAULT_LAYOUT=br\n")


class Catalog(unittest.TestCase):
    # The Arch container image has NoExtract = usr/share/locale/*: the files are in the package but
    # not on disk there, so the listing is checked and the content only where it is extracted.
    def _catalog(self, domain, package, lang="pt_BR"):
        listed = subprocess.run(["pacman", "-Ql", package], capture_output=True, text=True).stdout
        path = "/usr/share/locale/%s/LC_MESSAGES/%s.mo" % (lang, domain)
        self.assertIn(path, listed)
        if not os.path.exists(path):
            self.skipTest("the container does not extract usr/share/locale")
        return gettext.translation(domain, languages=[lang])

    def test_the_installer_speaks_portuguese(self):
        tr = self._catalog("anaconda", "anaconda-koema")
        self.assertEqual(tr.gettext("Time settings"), "Configuração de Tempo")
        # our own strings, from koema-pt_BR.po
        self.assertTrue(tr.gettext("Nothing was erased. Choose the disk again to go on.")
                        .startswith("Nada foi apagado"))

    def test_the_installer_speaks_spanish(self):
        tr = self._catalog("anaconda", "anaconda-koema", "es")
        self.assertEqual(tr.gettext("Time settings"), "Ajustes de hora")
        # our own strings, from koema-es.po
        self.assertTrue(tr.gettext("Nothing was erased. Choose the disk again to go on.")
                        .startswith("No se borró nada"))

    def test_the_installer_offers_spanish_beside_portuguese(self):
        from pyanaconda.localization import get_available_translations
        langs = list(get_available_translations())
        # languages, not locales: pt_BR's catalog is offered as "pt" (get_language_id), its locales below it
        for lang in ("en", "pt", "es"):
            self.assertIn(lang, langs)

    def test_the_simpleline_prompt_is_translated(self):
        tr = self._catalog("python-simpleline", "python-simpleline")
        self.assertIn("Responda", tr.gettext("Please respond '%(yes)s' or '%(no)s'"))


if __name__ == "__main__":
    unittest.main()
