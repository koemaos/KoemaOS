# Tests of the GRUB commands of the Arch bootloader steps (GPL-3.0-or-later): which program, which
# target, which file, with the commands recorded and nothing run.
import os
import tempfile
import unittest
from unittest import mock

from pyanaconda.core.configuration.anaconda import conf
from pyanaconda.modules.storage.bootloader import efi, grub2
from pyanaconda.modules.storage.bootloader.base import BootLoaderError


class Dev:
    def __init__(self, path):
        self.path = path


def calls(run):
    return [(c.args[0], c.args[1]) for c in run.call_args_list]


class Bios(unittest.TestCase):
    def make(self, stage1, stage2):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader.keep_mbr = False
        return loader, mock.patch.object(grub2.GRUB2, "install_targets", new_callable=mock.PropertyMock,
                                         return_value=[(stage1, stage2)])

    def test_grub_install_for_the_bios_image_on_the_disk(self):
        disk = Dev("/dev/vda")
        loader, targets = self.make(disk, Dev("/dev/vda2"))
        with targets, mock.patch.object(grub2.util, "execWithRedirect", return_value=0) as run:
            loader.install()
        self.assertEqual(calls(run), [("grub-install", ["--target=i386-pc", "/dev/vda"])])

    def test_a_failed_grub_install_stops_the_install(self):
        loader, targets = self.make(Dev("/dev/vda"), Dev("/dev/vda2"))
        with targets, mock.patch.object(grub2.util, "execWithRedirect", return_value=1):
            with self.assertRaises(BootLoaderError):
                loader.install()

    def test_config_is_made_by_grub_mkconfig_in_boot_grub(self):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader.password = loader.encrypted_password = None
        loader.boot_args = set()
        with tempfile.TemporaryDirectory() as root, \
                mock.patch.object(conf.target, "_system_root", root, create=True), \
                mock.patch.object(grub2.GRUB2, "write_defaults"), \
                mock.patch.object(grub2.GRUB2, "config_file", "/boot/grub/grub.cfg", create=True), \
                mock.patch.object(grub2.util, "execWithRedirect", return_value=0) as run:
            loader.write_config()
        self.assertEqual(calls(run)[0], ("grub-editenv", ["-", "create"]))
        self.assertEqual(calls(run)[-1], ("grub-mkconfig", ["-o", "/boot/grub/grub.cfg"]))
        self.assertEqual(grub2.GRUB2._config_dir, "grub")

    def test_defaults_start_on_koemaos_for_five_seconds_and_list_other_systems(self):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader._timeout = None
        loader.console = ""
        loader.use_bls = False
        loader.boot_args = set()
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/default")
            with mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                   return_value=root):
                loader.write_defaults()
            lines = open(root + "/etc/default/grub").read().splitlines()
        self.assertIn("GRUB_DEFAULT=0", lines)
        self.assertIn("GRUB_TIMEOUT=5", lines)
        self.assertIn("GRUB_DISABLE_OS_PROBER=false", lines)
        self.assertIn("GRUB_DISABLE_BOOTNEXT=true", lines)
        self.assertNotIn("GRUB_DEFAULT=saved", lines)

    def test_defaults_with_the_theme_package_ask_for_the_graphical_menu(self):
        # Koema the theme of koema-boot is in the target: gfxterm and the theme, and nothing else of the menu changes
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader._timeout = None
        loader.console = ""
        loader.use_bls = False
        loader.boot_args = set()
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/default")
            os.makedirs(root + "/usr/share/koema-boot/grub")
            open(root + "/usr/share/koema-boot/grub/theme.txt", "w").close()
            with mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                   return_value=root):
                loader.write_defaults()
            lines = open(root + "/etc/default/grub").read().splitlines()
        self.assertIn('GRUB_TERMINAL_OUTPUT="gfxterm"', lines)
        self.assertIn('GRUB_THEME="/boot/grub/themes/koema/theme.txt"', lines)
        self.assertIn('GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"', lines)
        self.assertIn("GRUB_DEFAULT=0", lines)
        self.assertIn("GRUB_DISABLE_OS_PROBER=false", lines)

    def test_defaults_without_the_theme_package_keep_the_text_menu(self):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader._timeout = None
        loader.console = ""
        loader.use_bls = False
        loader.boot_args = set()
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/default")
            with mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                   return_value=root):
                loader.write_defaults()
            text = open(root + "/etc/default/grub").read()
        self.assertIn('GRUB_TERMINAL_OUTPUT="console"', text)
        self.assertNotIn("GRUB_THEME", text)
        self.assertNotIn("splash", text)

    def test_the_theme_goes_in_before_grub_mkconfig_and_the_names_after(self):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader.password = loader.encrypted_password = None
        loader.boot_args = set()
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/usr/share/koema-boot/grub")
            open(root + "/usr/share/koema-boot/grub/theme.txt", "w").close()
            # the property itself: the theme is looked for under system_root, which _system_root does not reach
            with mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                   return_value=root), \
                    mock.patch.object(grub2.GRUB2, "write_defaults"), \
                    mock.patch.object(grub2.GRUB2, "config_file", "/boot/grub/grub.cfg", create=True), \
                    mock.patch.object(grub2.util, "execWithRedirect", return_value=0) as run:
                loader.write_config()
        names = [c[0] + " " + " ".join(c[1][:1]) for c in calls(run)]
        self.assertEqual(names, ["grub-editenv -", "koema-boot grub-tema", "grub-mkconfig -o",
                                 "koema-boot grub-cfg"])

    def test_a_failed_theme_or_names_step_does_not_stop_the_install(self):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader.password = loader.encrypted_password = None
        loader.boot_args = set()

        def run(program, args, **kwargs):
            return 1 if program == "koema-boot" else 0
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/usr/share/koema-boot/grub")
            open(root + "/usr/share/koema-boot/grub/theme.txt", "w").close()
            # the property itself: the theme is looked for under system_root, which _system_root does not reach
            with mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                   return_value=root), \
                    mock.patch.object(grub2.GRUB2, "write_defaults"), \
                    mock.patch.object(grub2.GRUB2, "config_file", "/boot/grub/grub.cfg", create=True), \
                    mock.patch.object(grub2.util, "execWithRedirect", side_effect=run):
                loader.write_config()

    def test_package_is_grub_not_grub2(self):
        self.assertEqual(grub2.GRUB2.packages, ["grub"])


class Uefi(unittest.TestCase):
    def install(self, is_32bit, rc=0):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        loader._is_32bit_firmware = is_32bit
        with mock.patch.object(efi.util, "execWithRedirect", return_value=rc) as run, \
                mock.patch.object(efi.EFIGRUB, "_free_efi_dir", return_value=(conf.bootloader.efi_dir, [])), \
                mock.patch.object(efi.EFIGRUB, "_clear_entries", return_value=""), \
                mock.patch.object(efi.EFIGRUB, "_write_other_koemaos_script"):
            loader.install()
        return run

    def test_grub_install_x86_64_efi_with_the_koema_id(self):
        run = self.install(False)
        self.assertEqual(calls(run), [("grub-install", [
            "--target=x86_64-efi", "--efi-directory=/boot/efi", "--bootloader-id=" + conf.bootloader.efi_dir])])

    def test_32bit_firmware_gets_the_ia32_image(self):
        self.assertIn("--target=i386-efi", calls(self.install(True))[0][1])

    def test_a_failed_grub_install_stops_the_install(self):
        with self.assertRaises(BootLoaderError):
            self.install(False, rc=1)

    def test_efi_binary_is_grub_not_shim(self):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        loader._is_32bit_firmware = False
        self.assertEqual(loader._efi_binary, "\\grubx64.efi")


if __name__ == "__main__":
    unittest.main()
