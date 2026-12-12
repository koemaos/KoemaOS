# Tests of the MBR disk handling of the installer beside Windows on BIOS (GPL-3.0-or-later): the
# slots left in the table, the 1 MiB gap GRUB needs, and the note about restoring the Windows boot.
import json
import unittest
from unittest import mock

from pyanaconda.modules.storage.bootloader import grub2
from pyanaconda.ui.lib import mbr


def table(label, *parts):
    """The JSON of `sfdisk --json` for a disk with (node, type) partitions."""
    return json.dumps({"partitiontable": {"label": label, "device": "/dev/vda", "partitions": [
        {"node": node, "start": 2048, "size": 1000, "type": kind} for node, kind in parts]}})


class Slots(unittest.TestCase):
    def problem(self, label, *parts):
        return mbr.slots_problem(mbr.parse_table(table(label, *parts)), "vda")

    def test_three_primaries_leave_a_slot(self):
        self.assertIsNone(self.problem("dos", ("/dev/vda1", "7"), ("/dev/vda2", "7"), ("/dev/vda3", "27")))

    def test_four_primaries_and_no_extended_leave_none(self):
        text = self.problem("dos", ("/dev/vda1", "7"), ("/dev/vda2", "7"), ("/dev/vda3", "27"),
                            ("/dev/vda4", "7"))
        self.assertIn("4 primary partitions", text)
        self.assertIn("vda", text)

    def test_an_extended_partition_among_the_four_is_a_place_for_logical_ones(self):
        for kind in ("5", "f", "85"):
            self.assertIsNone(self.problem("dos", ("/dev/vda1", "7"), ("/dev/vda2", "7"),
                                           ("/dev/vda3", "7"), ("/dev/vda4", kind), ("/dev/vda5", "83")))

    def test_logical_partitions_do_not_count_as_primaries(self):
        self.assertIsNone(self.problem("dos", ("/dev/vda1", "7"), ("/dev/vda2", "5"), ("/dev/vda5", "83"),
                                       ("/dev/vda6", "83"), ("/dev/vda7", "83")))

    def test_nvme_names_are_read_by_their_last_number(self):
        parts = [("/dev/nvme0n1p%d" % n, "7") for n in (1, 2, 3, 4)]
        self.assertTrue(self.problem("dos", *parts))

    def test_a_gpt_disk_has_no_such_limit(self):
        self.assertIsNone(self.problem("gpt", *[("/dev/vda%d" % n, "0FC63DAF") for n in range(1, 8)]))

    def test_no_table_or_garbage_is_not_a_problem(self):
        self.assertIsNone(mbr.parse_table(""))
        self.assertIsNone(mbr.parse_table("{}"))
        self.assertIsNone(mbr.slots_problem(None, "vda"))


BEFORE = {"vda1": "vda1 (ntfs, 500 MiB, \"System Reserved\")", "vda2": "vda2 (ntfs, 40 GiB, \"Windows\")",
          "vda3": "vda3 (ext4, 10 GiB)"}


class Note(unittest.TestCase):
    def test_bios_with_a_kept_windows_says_what_removing_koemaos_needs(self):
        text = mbr.windows_boot_note(False, [("create", "device", "vda4")], BEFORE)
        self.assertIn("bootrec /fixmbr", text)
        self.assertIn("MBR", text)

    def test_uefi_has_no_such_note(self):
        self.assertIsNone(mbr.windows_boot_note(True, [], BEFORE))

    def test_a_windows_that_is_erased_has_none(self):
        actions = [("destroy", "device", "vda1"), ("destroy", "device", "vda2")]
        self.assertIsNone(mbr.windows_boot_note(False, actions, BEFORE))

    def test_a_shrunk_windows_stays(self):
        self.assertTrue(mbr.windows_boot_note(False, [("resize", "device", "vda2")], BEFORE))


class Dev:
    def __init__(self, name, kind="partition", fmt="ext4"):
        self.name, self.type = name, kind
        self.format = mock.Mock(type=fmt)


def partition(start_sector, sector_size=512, biosboot=False):
    child = mock.Mock()
    child.format.type = "biosboot" if biosboot else "ntfs"
    child.parted_partition.getFlag.return_value = False
    child.parted_partition.geometry.start = start_sector
    child.parted_partition.disk.device.sectorSize = sector_size
    return child


class Gap(unittest.TestCase):
    def check(self, *children):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader.errors, loader.warnings = [], []
        disk = Dev("vda", "disk")
        disk.children = list(children)
        loader.stage1_disk, loader.stage1_device = disk, disk
        loader.stage2_device = Dev("vda3")
        return loader, loader.check()

    def test_windows_7_and_newer_start_at_1_mib_and_fit(self):
        self.assertTrue(self.check(partition(2048), partition(206848))[1])

    def test_the_xp_layout_at_sector_63_is_refused_with_the_reason(self):
        loader, ok = self.check(partition(63), partition(206848))
        self.assertFalse(ok)
        self.assertIn("starts at 31 KiB", loader.errors[0])
        self.assertIn("1 MiB", loader.errors[0])

    def test_a_biosboot_partition_makes_the_gap_unneeded(self):
        self.assertTrue(self.check(partition(34, biosboot=True), partition(2048))[1])


if __name__ == "__main__":
    unittest.main()
