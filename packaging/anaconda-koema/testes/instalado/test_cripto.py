# Tests of the encrypted disk (GPL-3.0-or-later): the passphrase rule, the initramfs
# hooks, the recovery passphrase on the LUKS format and the line of the summary.
import os
import tempfile
import unittest
from unittest import mock

from blivet.formats import get_format

from pyanaconda.modules.common.errors.installation import BootloaderInstallationError
from pyanaconda.modules.common.structures.partitioning import PartitioningRequest
from pyanaconda.modules.storage.bootloader import utils as bl
from pyanaconda.modules.storage.partitioning.automatic.utils import add_recovery_passphrase
from pyanaconda.modules.storage.plan import group_plan
from pyanaconda.ui.lib.storage import passphrase_is_ascii, summarize_plan

ARCH_CONF = "# comment\nHOOKS=(base udev)\nHOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck)\n"


class Ascii(unittest.TestCase):
    def test_printable_ascii_is_accepted(self):
        self.assertTrue(passphrase_is_ascii("Tr0ub4dor&3 /;? ~"))

    def test_accents_cedilla_and_controls_are_refused(self):
        for text in ("ção", "senhá-forte", "a\tb", "a\x7fb", "日本", "naïve"):
            self.assertFalse(passphrase_is_ascii(text), text)


class Hooks(unittest.TestCase):
    def test_sd_encrypt_goes_before_filesystems_after_keyboard_and_vconsole(self):
        self.assertEqual(
            bl.hooks_with_encryption(ARCH_CONF),
            "HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block "
            "sd-encrypt filesystems fsck)")

    def test_missing_keyboard_and_vconsole_come_in_before_sd_encrypt(self):
        self.assertEqual(bl.hooks_with_encryption("HOOKS=(base systemd block filesystems)"),
                         "HOOKS=(base systemd block keyboard sd-vconsole sd-encrypt filesystems)")

    def test_already_there_stays_as_it_is(self):
        line = "HOOKS=(base systemd keyboard sd-vconsole block sd-encrypt filesystems)"
        self.assertEqual(bl.hooks_with_encryption(line), line)

    def test_a_commented_line_or_a_udev_list_is_not_touched(self):
        self.assertIsNone(bl.hooks_with_encryption("#HOOKS=(base systemd filesystems)\n"))
        self.assertIsNone(bl.hooks_with_encryption("HOOKS=(base udev filesystems)\n"))

    def test_the_drop_in_is_written_and_the_main_file_is_left_alone(self):
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc")
            with open(root + "/etc/mkinitcpio.conf", "w") as f:
                f.write(ARCH_CONF)
            bl.write_encryption_hooks(root)
            with open(root + "/etc/mkinitcpio.conf.d/50-koema-encrypt.conf") as f:
                self.assertIn("sd-encrypt filesystems fsck)\n", f.read())
            with open(root + "/etc/mkinitcpio.conf") as f:
                self.assertEqual(f.read(), ARCH_CONF)

    def test_no_hooks_line_stops_the_install(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaises(BootloaderInstallationError):
                bl.write_encryption_hooks(root)

    def test_initramfs_of_an_encrypted_root_gets_the_hooks_first(self):
        with mock.patch.object(bl, "execWithRedirect", return_value=0) as run, \
                mock.patch.object(bl, "write_encryption_hooks") as hooks:
            bl.recreate_initrds("/mnt/sysroot", ["6.1-arch1"], encrypted=True)
        hooks.assert_called_once_with("/mnt/sysroot")
        run.assert_called_once_with("mkinitcpio", ["-P"], root="/mnt/sysroot")

    def test_initramfs_of_a_plain_root_is_as_before(self):
        with mock.patch.object(bl, "execWithRedirect", return_value=0), \
                mock.patch.object(bl, "write_encryption_hooks") as hooks:
            bl.recreate_initrds("/mnt/sysroot", ["6.1-arch1"])
        hooks.assert_not_called()


class Recovery(unittest.TestCase):
    def test_the_request_keeps_the_recovery_passphrase_out_of_its_text(self):
        request = PartitioningRequest()
        request.encrypted = True
        request.recovery_passphrase = "Segredo-de-recuperacao"
        again = PartitioningRequest.from_structure(PartitioningRequest.to_structure(request))
        self.assertEqual(again.recovery_passphrase, "Segredo-de-recuperacao")
        self.assertNotIn("Segredo", repr(request))
        self.assertIn("recovery_passphrase_set", repr(request))

    def test_the_luks_format_gets_a_second_passphrase_context(self):
        part = mock.Mock()
        part.format = get_format("luks", passphrase="primeira-senha")
        add_recovery_passphrase(part, {"recovery_passphrase": "segunda-senha"})
        self.assertEqual(len(part.format.contexts), 2)

    def test_no_recovery_passphrase_adds_nothing(self):
        part = mock.Mock()
        part.format = get_format("luks", passphrase="primeira-senha")
        add_recovery_passphrase(part, {"recovery_passphrase": ""})
        add_recovery_passphrase(part, None)
        self.assertEqual(len(part.format.contexts), 1)


class Summary(unittest.TestCase):
    def test_the_encrypted_devices_are_named(self):
        actions = [("create", "device", "vda2"), ("create", "format", "vda2"),
                   ("create", "device", "luks-vda2")]
        after = {"vda2": "vda2 (luks, 30 GiB)", "luks-vda2": "luks-vda2 (btrfs, 30 GiB, /)"}
        kinds = {"vda2": {"type": "luks"}, "luks-vda2": {"type": "btrfs"}}
        text = summarize_plan(group_plan(actions, {}, kinds), {}, after)
        self.assertIn("Will be encrypted (the passphrase is asked at every boot):\n  vda2 (luks, 30 GiB)\n", text)

    def test_no_line_without_encryption(self):
        text = summarize_plan(group_plan([("create", "device", "vda2")], {}, {"vda2": {"type": "btrfs"}}), {},
                              {"vda2": "vda2 (btrfs, 30 GiB, /)"})
        self.assertNotIn("encrypted", text)


if __name__ == "__main__":
    unittest.main()
