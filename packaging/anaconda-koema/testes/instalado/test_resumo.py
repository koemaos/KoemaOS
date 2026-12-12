# Tests of the summary shown before the installation touches a disk, and of the Secure Boot
# warning's detection (GPL-3.0-or-later): the text comes from plain lists, the device tree is a
# stand-in.
import os
import tempfile
import unittest

from pyanaconda.modules.common.structures.storage import DeviceData, DeviceFormatData
from pyanaconda.ui.lib import storage as ui_storage

GIB = 1024 ** 3


class Tree:
    """The device tree proxy, with a dict of name -> (children, format type, size, attrs)."""
    def __init__(self, devices):
        self.devices = devices

    def GetDeviceData(self, name):
        children, _format, size, _attrs = self.devices[name]
        data = DeviceData()
        data.name = name
        data.children = children
        data.size = size
        return DeviceData.to_structure(data)

    def GetFormatData(self, name):
        _children, fmt, _size, attrs = self.devices[name]
        data = DeviceFormatData()
        data.type = fmt
        data.attrs = attrs
        return DeviceFormatData.to_structure(data)


class Describe(unittest.TestCase):
    def test_partitions_and_a_whole_disk_file_system_are_listed(self):
        tree = Tree({"vda": (["vda1", "vda2"], "disklabel", 40 * GIB, {}),
                     "vda1": ([], "efi", 512 * 1024 ** 2, {"mount-point": "/boot/efi"}),
                     "vda2": ([], "ntfs", 20 * GIB, {"label": "Windows"}),
                     "vdb": ([], "ext4", 10 * GIB, {}),
                     "vdc": ([], "", 10 * GIB, {})})
        self.assertEqual(ui_storage.describe_devices(tree, ["vda", "vdb", "vdc"]), {
            "vda1": "vda1 (efi, 512 MiB, /boot/efi)",
            "vda2": 'vda2 (ntfs, 20 GiB, "Windows")',
            "vdb": "vdb (ext4, 10 GiB)"})


BEFORE = {"vda1": "vda1 (efi, 100 MiB)", "vda2": "vda2 (ntfs, 60 GiB)", "vda3": "vda3 (ext4, 20 GiB)"}


class Summary(unittest.TestCase):
    def test_use_free_space_erases_nothing_and_keeps_everything(self):
        actions = [("create", "device", "vda4"), ("create", "format", "vda4")]
        text = ui_storage.summarize_plan(actions, BEFORE, {"vda4": "vda4 (btrfs, 30 GiB, /)"})
        self.assertTrue(text.startswith("Back up your files before going on"))
        self.assertIn("Will be erased:\n  (nothing)", text)
        self.assertIn("Will be shrunk:\n  (nothing)", text)
        self.assertIn("Will be created:\n  vda4 (btrfs, 30 GiB, /)\n", text)
        self.assertIn("Stays as it is:\n  vda1 (efi, 100 MiB)\n  vda2 (ntfs, 60 GiB)\n  vda3 (ext4, 20 GiB)", text)

    def test_replacing_linux_erases_only_the_linux_partition(self):
        actions = [("destroy", "format", "vda3"), ("destroy", "device", "vda3"),
                   ("create", "device", "vda3"), ("create", "format", "vda3")]
        text = ui_storage.summarize_plan(actions, BEFORE, {"vda3": "vda3 (btrfs, 20 GiB, /)"})
        self.assertIn("Will be erased:\n  vda3 (ext4, 20 GiB)\n", text)
        self.assertIn("Will be created:\n  vda3 (btrfs, 20 GiB, /)\n", text)
        self.assertIn("Stays as it is:\n  vda1 (efi, 100 MiB)\n  vda2 (ntfs, 60 GiB)", text)
        self.assertNotIn("ALL", text)

    def test_a_shrunk_partition_says_from_what_to_what_and_does_not_stay(self):
        text = ui_storage.summarize_plan([("resize", "device", "vda2")], BEFORE,
                                         {"vda2": "vda2 (ntfs, 30 GiB)"})
        self.assertIn("Will be shrunk:\n  vda2 (ntfs, 60 GiB) -> vda2 (ntfs, 30 GiB)\n", text)
        self.assertNotIn("Stays as it is:\n  vda1 (efi, 100 MiB)\n  vda2", text)

    def test_nothing_before_means_nothing_erased_and_nothing_kept(self):
        text = ui_storage.summarize_plan([("create", "device", "vda1")], {}, {"vda1": "vda1 (ext4, 1 GiB, /)"})
        self.assertIn("Will be erased:\n  (nothing)", text)
        self.assertIn("Stays as it is:\n  (nothing)", text)


class Confirm(unittest.TestCase):
    def answer(self, word):
        from pyanaconda.ui.tui.spokes.storage import ConfirmDialog
        dialog = ConfirmDialog("?")
        state = dialog.input(None, word)
        return state, dialog.answer

    def test_the_whole_word_is_needed(self):
        from simpleline.render.screen import InputState
        self.assertEqual(self.answer("yes"), (InputState.PROCESSED_AND_CLOSE, True))
        self.assertEqual(self.answer(" YES "), (InputState.PROCESSED_AND_CLOSE, True))
        self.assertEqual(self.answer("no"), (InputState.PROCESSED_AND_CLOSE, False))
        self.assertEqual(self.answer("nao"), (InputState.PROCESSED_AND_CLOSE, False))
        self.assertEqual(self.answer("y")[0], InputState.DISCARDED)
        self.assertEqual(self.answer("")[0], InputState.DISCARDED)


class SecureBoot(unittest.TestCase):
    def check(self, content):
        with tempfile.TemporaryDirectory() as folder:
            if content is not None:
                with open(os.path.join(folder, "SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"), "wb") as f:
                    f.write(content)
            return ui_storage.secure_boot_enabled(folder)

    def test_on_off_and_missing(self):
        self.assertTrue(self.check(b"\x06\x00\x00\x00\x01"))
        self.assertFalse(self.check(b"\x06\x00\x00\x00\x00"))
        self.assertFalse(self.check(None))
        self.assertFalse(self.check(b"\x06"))


if __name__ == "__main__":
    unittest.main()
