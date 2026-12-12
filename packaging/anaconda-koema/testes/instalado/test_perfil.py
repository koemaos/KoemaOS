# Test of what the profile koema.conf sets (GPL-3.0-or-later): the installer's password rule is the system's.
import unittest

from pyanaconda.core.configuration.anaconda import AnacondaConfiguration


class Profile(unittest.TestCase):
    def test_passwords_need_8_characters_and_are_refused_when_weak(self):
        conf = AnacondaConfiguration.from_defaults()
        conf.read("/etc/anaconda/profile.d/koema.conf")
        conf.validate()
        policies = {p["name"]: p for p in conf.ui.password_policies}
        for name in ("root", "user"):
            self.assertEqual(policies[name]["length"], 8, name)
            self.assertTrue(policies[name]["strict"], name)
            self.assertFalse(policies[name].get("empty", False), name)

    def test_the_serial_console_of_a_proof_iso_is_not_carried_to_the_installed_system(self):
        conf = AnacondaConfiguration.from_defaults()
        before = conf.bootloader.preserved_arguments
        self.assertIn("console", before)  # Anaconda's own default keeps it
        conf.read("/etc/anaconda/profile.d/koema.conf")
        conf.validate()
        after = conf.bootloader.preserved_arguments
        self.assertNotIn("console", after)
        self.assertEqual([a for a in before if a != "console"], after)  # nothing else lost

    def test_the_installed_command_line_drops_console_but_keeps_the_rest(self):
        # the installer's own loop over preserved_arguments (bootloader/base.py) on a live command line
        conf = AnacondaConfiguration.from_defaults()
        conf.read("/etc/anaconda/profile.d/koema.conf")
        cmdline = "archisobasedir=arch console=ttyS0,115200 console=tty0 nomodeset quiet".split()
        kept = [a for a in cmdline if a.split("=")[0] in conf.bootloader.preserved_arguments]
        self.assertEqual(kept, ["nomodeset"])


if __name__ == "__main__":
    unittest.main()
