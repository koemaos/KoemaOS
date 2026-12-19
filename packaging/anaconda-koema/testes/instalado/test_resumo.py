# Tests of the summary the text interface shows before the installation touches a disk
# (GPL-3.0-or-later): the groups come from the plan of the Storage module (test_plano.py), the text
# from plain values.
import unittest

from pyanaconda.modules.storage.plan import group_plan
from pyanaconda.ui.lib import storage as ui_storage

BEFORE = {"vda1": "vda1 (efi, 100 MiB)", "vda2": "vda2 (ntfs, 60 GiB)", "vda3": "vda3 (ext4, 20 GiB)"}


def summarize(actions, before, after):
    """The text of a plan made from the actions, the descriptions of before and of after."""
    plan = group_plan(actions, dict.fromkeys(before, {}), {n: {"type": "?"} for n in after})
    return ui_storage.summarize_plan(plan, before, after)


class Describe(unittest.TestCase):
    def test_a_device_is_one_line(self):
        info = {"name": "vda2", "type": "ntfs", "size_text": "20 GiB", "label": "Windows"}
        self.assertEqual(ui_storage.describe_item(info), 'vda2 (ntfs, 20 GiB, "Windows")')
        info = {"name": "vda1", "type": "efi", "size_text": "512 MiB", "mount_point": "/boot/efi"}
        self.assertEqual(ui_storage.describe_item(info), "vda1 (efi, 512 MiB, /boot/efi)")


class Summary(unittest.TestCase):
    def test_use_free_space_erases_nothing_and_keeps_everything(self):
        actions = [("create", "device", "vda4"), ("create", "format", "vda4")]
        text = summarize(actions, BEFORE, {"vda4": "vda4 (btrfs, 30 GiB, /)"})
        self.assertTrue(text.startswith("Back up your files before going on"))
        self.assertIn("Will be erased:\n  (nothing)", text)
        self.assertIn("Will be shrunk:\n  (nothing)", text)
        self.assertIn("Will be created:\n  vda4 (btrfs, 30 GiB, /)\n", text)
        self.assertIn("Stays as it is:\n  vda1 (efi, 100 MiB)\n  vda2 (ntfs, 60 GiB)\n  vda3 (ext4, 20 GiB)", text)

    def test_replacing_linux_erases_only_the_linux_partition(self):
        actions = [("destroy", "format", "vda3"), ("destroy", "device", "vda3"),
                   ("create", "device", "vda3"), ("create", "format", "vda3")]
        text = summarize(actions, BEFORE, {"vda3": "vda3 (btrfs, 20 GiB, /)"})
        self.assertIn("Will be erased:\n  vda3 (ext4, 20 GiB)\n", text)
        self.assertIn("Will be created:\n  vda3 (btrfs, 20 GiB, /)\n", text)
        self.assertIn("Stays as it is:\n  vda1 (efi, 100 MiB)\n  vda2 (ntfs, 60 GiB)", text)
        self.assertNotIn("ALL", text)

    def test_a_shrunk_partition_says_from_what_to_what_and_does_not_stay(self):
        text = summarize([("resize", "device", "vda2")], BEFORE, {"vda2": "vda2 (ntfs, 30 GiB)"})
        self.assertIn("Will be shrunk:\n  vda2 (ntfs, 60 GiB) -> vda2 (ntfs, 30 GiB)\n", text)
        self.assertNotIn("Stays as it is:\n  vda1 (efi, 100 MiB)\n  vda2", text)
        self.assertIn("Windows checks the shrunk disk", text)

    def test_nothing_before_means_nothing_erased_and_nothing_kept(self):
        text = summarize([("create", "device", "vda1")], {}, {"vda1": "vda1 (ext4, 1 GiB, /)"})
        self.assertIn("Will be erased:\n  (nothing)", text)
        self.assertIn("Stays as it is:\n  (nothing)", text)
        self.assertNotIn("Windows checks", text)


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
        self.assertEqual(self.answer("sim")[0], InputState.DISCARDED)
        self.assertEqual(self.answer("")[0], InputState.DISCARDED)

    def test_si_is_taken_with_or_without_the_accent_in_spanish(self):
        import os
        from simpleline.render.screen import InputState
        self.addCleanup(os.environ.pop, "LANGUAGE", None)
        os.environ["LANGUAGE"] = "es"
        for word in ("sí", "si", " SÍ "):
            self.assertEqual(self.answer(word), (InputState.PROCESSED_AND_CLOSE, True))
        self.assertEqual(self.answer("no"), (InputState.PROCESSED_AND_CLOSE, False))


if __name__ == "__main__":
    unittest.main()
