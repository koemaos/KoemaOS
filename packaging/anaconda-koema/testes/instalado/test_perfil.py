# Test of what the profile koema.conf sets (GPL-3.0-or-later): the installer's password rule is the system's.
import os
import subprocess
import unittest

from pyanaconda.core.configuration.anaconda import AnacondaConfiguration
from pyanaconda.core.product import get_product_is_final_release, get_product_values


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
        self.assertNotIn("vga", after)  # the live BIOS entries ask for a VESA mode; the installed GRUB has its own
        self.assertEqual([a for a in before if a not in ("console", "vga")], after)  # nothing else lost

    def test_the_installed_command_line_drops_console_but_keeps_the_rest(self):
        # the installer's own loop over preserved_arguments (bootloader/base.py) on a live command line
        conf = AnacondaConfiguration.from_defaults()
        conf.read("/etc/anaconda/profile.d/koema.conf")
        cmdline = "archisobasedir=arch console=ttyS0,115200 console=tty0 nomodeset quiet".split()
        kept = [a for a in cmdline if a.split("=")[0] in conf.bootloader.preserved_arguments]
        self.assertEqual(kept, ["nomodeset"])

    def test_the_live_blocks_and_write_space_are_not_carried_to_the_installed_system(self):
        # the boot entries of the image block nouveau and the nova drivers and ask for a bigger write
        # space; the installed system must start with a command line of its own
        conf = AnacondaConfiguration.from_defaults()
        conf.read("/etc/anaconda/profile.d/koema.conf")
        cmdline = ("archisobasedir=arch archisosearchuuid=x module_blacklist=nouveau,nova_core,nova_drm "
                   "cow_spacesize=2G vga=791 nomodeset").split()
        kept = [a for a in cmdline if a.split("=")[0] in conf.bootloader.preserved_arguments]
        self.assertEqual(kept, ["nomodeset"])

    def test_the_installer_says_it_is_a_final_release_so_the_web_ui_shows_no_pre_release_label(self):
        # the Web UI asks the Runtime module for the product data, which reads /.buildstamp (IsFinal); the
        # package has systemd-tmpfiles copy it there (the pacman hook of systemd does it on install, the
        # live system at boot): run it here, it does nothing if the file is already there
        subprocess.run(["systemd-tmpfiles", "--create", "/usr/lib/tmpfiles.d/anaconda-koema.conf"], check=True)
        self.assertTrue(os.path.exists("/.buildstamp"))
        get_product_values.cache_clear()
        self.assertTrue(get_product_is_final_release())


if __name__ == "__main__":
    unittest.main()
