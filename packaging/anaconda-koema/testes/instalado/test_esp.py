# Tests of the choice of the EFI partition of another disk (GPL-3.0-or-later): the Windows disk with
# its EFI partition and the empty disk the system goes to.
import unittest
from unittest import mock

from pyanaconda.modules.common.structures.storage import DeviceData, DeviceFormatData
from pyanaconda.modules.storage.bootloader.base import BootLoader
from pyanaconda.ui.lib import esp

MIB = 1024 ** 2
GIB = 1024 ** 3


class Choice(unittest.TestCase):
    def test_an_empty_target_disk_takes_the_efi_partition_of_the_windows_disk(self):
        disks = {"vda": [("vda1", "efi", 100 * MIB), ("vda2", "ntfs", 40 * GIB)], "vdb": []}
        self.assertEqual(esp.find_other_esp(disks, ["vdb"]), ("vda", "vda1"))

    def test_a_target_disk_with_its_own_efi_partition_keeps_it(self):
        disks = {"vda": [("vda1", "efi", 100 * MIB)], "vdb": [("vdb1", "efi", 512 * MIB)]}
        self.assertIsNone(esp.find_other_esp(disks, ["vdb"]))

    def test_the_windows_disk_itself_as_target_needs_no_other_disk(self):
        disks = {"vda": [("vda1", "efi", 100 * MIB), ("vda2", "ntfs", 40 * GIB)], "vdb": [("vdb1", "efi", 100 * MIB)]}
        self.assertIsNone(esp.find_other_esp(disks, ["vda"]))

    def test_no_efi_partition_anywhere_leaves_it_to_blivet_to_create_one(self):
        disks = {"vda": [("vda1", "ntfs", 40 * GIB)], "vdb": []}
        self.assertIsNone(esp.find_other_esp(disks, ["vdb"]))

    def test_a_partition_too_small_for_the_efi_file_system_is_not_used(self):
        self.assertIsNone(esp.find_other_esp({"vda": [("vda1", "efi", 16 * MIB)], "vdb": []}, ["vdb"]))

    def test_with_several_candidates_the_first_disk_by_name_wins(self):
        disks = {"vdc": [("vdc1", "efi", 100 * MIB)], "vda": [("vda1", "efi", 100 * MIB)], "vdb": []}
        self.assertEqual(esp.find_other_esp(disks, ["vdb"]), ("vda", "vda1"))

    def test_any_of_several_target_disks_having_one_is_enough(self):
        disks = {"vda": [("vda1", "efi", 100 * MIB)], "vdb": [], "vdc": [("vdc1", "efi", 100 * MIB)]}
        self.assertIsNone(esp.find_other_esp(disks, ["vdb", "vdc"]))


class Tree:
    """The device tree proxy, with {name: (children, format type, size, removable, protected)}."""
    def __init__(self, devices):
        self.devices = devices

    def GetDeviceData(self, name):
        children, _fmt, size, removable, protected = self.devices[name]
        data = DeviceData()
        data.name, data.children, data.size = name, children, size
        data.removable, data.protected = removable, protected
        return DeviceData.to_structure(data)

    def GetFormatData(self, name):
        data = DeviceFormatData()
        data.type = self.devices[name][1]
        return DeviceFormatData.to_structure(data)


class Collect(unittest.TestCase):
    def test_removable_and_protected_disks_are_left_out(self):
        tree = Tree({
            "vda": (["vda1"], "disklabel", 60 * GIB, False, False), "vda1": ([], "efi", 100 * MIB, False, False),
            "sdb": (["sdb1"], "disklabel", 8 * GIB, True, False), "sdb1": ([], "efi", 100 * MIB, False, False),
            "sr0": ([], "", 1 * GIB, False, True)})
        self.assertEqual(esp.collect_disks(tree, ["vda", "sdb", "sr0"]), {"vda": [("vda1", "efi", 100 * MIB)]})


    def test_a_disk_the_installer_protected_itself_stays_in_the_choice(self):
        tree = Tree({"vda": (["vda1"], "disklabel", 60 * GIB, False, True), "vda1": ([], "efi", 100 * MIB, False, False)})
        self.assertEqual(esp.collect_disks(tree, ["vda"]), {})
        self.assertEqual(esp.collect_disks(tree, ["vda"], keep=["vda"]), {"vda": [("vda1", "efi", 100 * MIB)]})


class Text(unittest.TestCase):
    def test_the_summary_names_the_disk_and_what_changes_on_it(self):
        text = esp.other_esp_text("QEMU HARDDISK: 60 GiB (vda)", "vda1 (efi, 100 MiB)")
        self.assertIn("vda1 (efi, 100 MiB)", text)
        self.assertIn("QEMU HARDDISK: 60 GiB (vda)", text)
        self.assertIn("NOT formatted", text)
        self.assertIn("EFI/koemaos", text)


def part(disk, kind="partition", fmt="efi"):
    p = mock.Mock(type=kind)
    p.format.type = fmt
    p.disk = disk
    p.disks = [disk]
    return p


class Stage1(unittest.TestCase):
    """The bootloader accepts the EFI partition of a protected disk when the stage1 disk has none."""
    def setUp(self):
        self.target = mock.Mock(protected=False)
        self.windows = mock.Mock(protected=True)
        self.loader = BootLoader.__new__(BootLoader)
        self.loader.stage1_disk = self.target

    def test_the_efi_partition_of_the_protected_disk_is_taken_when_the_target_has_none(self):
        theirs = part(self.windows)
        self.assertTrue(self.loader.is_foreign_efi_partition(theirs, [theirs, part(self.target, fmt="ext4")]))

    def test_not_when_the_target_disk_has_its_own(self):
        theirs, own = part(self.windows), part(self.target)
        self.assertFalse(self.loader.is_foreign_efi_partition(theirs, [theirs, own]))

    def test_not_when_the_disk_is_not_protected_or_the_partition_is_not_efi(self):
        self.assertFalse(self.loader.is_foreign_efi_partition(part(self.target), []))
        self.assertFalse(self.loader.is_foreign_efi_partition(part(self.windows, fmt="ntfs"), []))
        self.assertFalse(self.loader.is_foreign_efi_partition(part(self.windows, kind="disk"), []))


if __name__ == "__main__":
    unittest.main()


class KeepsTheEfiPartitionName(unittest.TestCase):
    """_setup_bootable_devices renamed the GPT entry of the EFI partition and rewrote its disk's table."""

    def _run(self, completed):
        from pyanaconda.modules.storage.installation import CreateStorageLayoutTask
        dev = mock.MagicMock()
        dev.format.type = "efi"
        dev.format.name = "EFI System Partition"
        dev.disk.format.label_type = "gpt"
        dev.disk.format.parted_disk.type = "gpt"
        storage = mock.MagicMock()
        storage.bootloader.skip_bootloader = False
        storage.bootloader.stage2_bootable = False
        storage.bootloader.stage1_device = dev
        storage.devicetree.actions._completed_actions = [mock.MagicMock(device=d) for d in completed(dev)]
        task = CreateStorageLayoutTask.__new__(CreateStorageLayoutTask)
        task._setup_bootable_devices(storage)
        return dev

    def test_an_efi_partition_no_action_touched_is_left_alone(self):
        dev = self._run(lambda d: [])
        dev.disk.format.commit_to_disk.assert_not_called()
        dev.parted_partition.getPedPartition.assert_not_called()

    def test_an_efi_partition_the_plan_made_is_named_and_flagged(self):
        dev = self._run(lambda d: [d])
        dev.disk.format.commit_to_disk.assert_called_once()
        dev.parted_partition.getPedPartition.return_value.set_name.assert_called_once_with("EFI System Partition")
