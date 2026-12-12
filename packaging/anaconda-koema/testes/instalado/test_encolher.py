# Tests of shrinking another system's NTFS (GPL-3.0-or-later): the
# refusals with the reason, the size range, the probes on real (file-backed) NTFS images, and the
# screen driven by a stand-in device tree.
import os
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

from pyanaconda.modules.common.structures.storage import DeviceData, DeviceFormatData
from pyanaconda.ui.lib import shrink
from pyanaconda.ui.lib.shrink import GIB

INFO = """ntfsresize v2026.11.30 (libntfs-3g)
Device name        : clean.img
Current volume size: 314569216 bytes (315 MB)
Space in use       : 3 MB (0.6%)
You might resize at 2043904 bytes or 3 MB (freeing 312 MB).
"""


class Parse(unittest.TestCase):
    def test_sizes_of_ntfsresize_info(self):
        self.assertEqual(shrink.parse_ntfsresize_info(INFO),
                         {"size": 314569216, "used": 3000000, "min": 2043904})

    def test_no_sizes_in_an_error(self):
        self.assertEqual(shrink.parse_ntfsresize_info("ERROR: Volume is scheduled for check."),
                         {"size": None, "used": None, "min": None})

    def test_gib_typed_by_the_person(self):
        self.assertEqual(shrink.parse_gib("30", 20 * GIB, 50 * GIB), 30 * GIB)
        self.assertEqual(shrink.parse_gib(" 20,5 GiB", 20 * GIB, 50 * GIB), int(20.5 * GIB))
        self.assertIsNone(shrink.parse_gib("19", 20 * GIB, 50 * GIB))
        self.assertIsNone(shrink.parse_gib("51", 20 * GIB, 50 * GIB))
        self.assertIsNone(shrink.parse_gib("muito", 20 * GIB, 50 * GIB))


class Problems(unittest.TestCase):
    def test_clean(self):
        self.assertIsNone(shrink.ntfs_problem(0, INFO, 0))

    def test_hibernated_even_if_ntfsresize_is_happy(self):
        # ntfsresize does not look at hiberfil.sys: only ntfs-3g.probe --readwrite does
        self.assertEqual(shrink.ntfs_problem(0, INFO, shrink.PROBE_REFUSED, "Windows is hibernated, refused to mount."),
                         shrink.PROBLEM_HIBERNATED)

    def test_a_real_windows_after_fast_startup(self):
        # seen on Windows 11: C: is "hibernated" for ntfs-3g and "inconsistent" for ntfsresize;
        # the recovery partition has no hiberfil.sys and is "unclean, metadata kept in Windows cache"
        c = "ERROR: NTFS is inconsistent. Run chkdsk /f on Windows then reboot it TWICE!"
        self.assertEqual(shrink.ntfs_problem(1, c, 14, "Windows is hibernated, refused to mount."),
                         shrink.PROBLEM_HIBERNATED)
        self.assertEqual(shrink.ntfs_problem(0, INFO, 14, "The disk contains an unclean file system (0, 0).\n"
                                             "Metadata kept in Windows cache, refused to mount."),
                         shrink.PROBLEM_UNCLEAN)
        self.assertIn("powercfg /h off", shrink.problem_text(shrink.PROBLEM_UNCLEAN))

    def test_dirty(self):
        text = "ERROR: Volume is scheduled for check.\nRun chkdsk /f and please try again"
        self.assertEqual(shrink.ntfs_problem(1, text, 0), shrink.PROBLEM_DIRTY)

    def test_inconsistent_and_busy_and_unknown(self):
        self.assertEqual(shrink.ntfs_problem(1, "NTFS is inconsistent. Run chkdsk /f", 0),
                         shrink.PROBLEM_BROKEN)
        self.assertEqual(shrink.ntfs_problem(1, "already opened by another software", 0),
                         shrink.PROBLEM_BUSY)
        self.assertEqual(shrink.ntfs_problem(127, "", 0), shrink.PROBLEM_UNKNOWN)

    def test_every_reason_has_a_text_that_says_what_to_do(self):
        self.assertIn("powercfg /h off", shrink.problem_text(shrink.PROBLEM_HIBERNATED))
        self.assertIn("Shift", shrink.problem_text(shrink.PROBLEM_HIBERNATED))
        self.assertIn("chkdsk", shrink.problem_text(shrink.PROBLEM_DIRTY))
        self.assertIn("BitLocker", shrink.problem_text(shrink.PROBLEM_BITLOCKER))


class Range(unittest.TestCase):
    def test_windows_keeps_20_gib_beyond_the_minimum_and_koema_gets_at_least_20(self):
        # a 100 GiB volume using 30 GiB, no free space on the disk: Windows >= 50, KoemaOS <= 50
        low, high, why = shrink.shrink_range(100 * GIB, 30 * GIB, 0)
        self.assertEqual((low, high, why), (20 * GIB, 50 * GIB, None))

    def test_the_free_space_of_the_disk_counts_for_koema(self):
        low, high, why = shrink.shrink_range(100 * GIB, 30 * GIB, 10 * GIB)
        self.assertEqual((low, high), (20 * GIB, 60 * GIB))

    def test_with_enough_free_space_the_lowest_is_what_is_free(self):
        low, high, why = shrink.shrink_range(100 * GIB, 30 * GIB, 25 * GIB)
        self.assertEqual(low, 25 * GIB)

    def test_the_disk_cannot_fit_both(self):
        # 60 GiB volume using 45: Windows needs 65 > 60
        low, high, why = shrink.shrink_range(60 * GIB, 45 * GIB, 0)
        self.assertIsNone(low)
        self.assertIn("cannot fit both", why)
        # exactly at the edge fits
        self.assertEqual(shrink.shrink_range(70 * GIB, 30 * GIB, 0)[:2], (20 * GIB, 20 * GIB))
        # one GiB less does not
        self.assertIsNone(shrink.shrink_range(69 * GIB, 30 * GIB, 0)[0])

    def test_the_new_size_of_the_volume(self):
        self.assertEqual(shrink.windows_new_size(100 * GIB, 0, 40 * GIB), 60 * GIB)
        self.assertEqual(shrink.windows_new_size(100 * GIB, 10 * GIB, 40 * GIB), 70 * GIB)
        # KoemaOS asks for no more than what is free: nothing to shrink
        self.assertEqual(shrink.windows_new_size(100 * GIB, 40 * GIB, 40 * GIB), 100 * GIB)


@unittest.skipUnless(all(shutil.which(t) for t in ("mkntfs", "ntfsresize", "ntfs-3g.probe", "ntfsfix", "ntfscp")),
                     "needs ntfsprogs and ntfs-3g")
class RealVolumes(unittest.TestCase):
    """NTFS images made by mkntfs, made dirty by ntfsfix, made hibernated by a hiberfil.sys."""

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.img = os.path.join(self.dir.name, "v.img")
        with open(self.img, "wb") as f:
            f.truncate(300 * 1024 ** 2)
        subprocess.run(["mkntfs", "-Q", "-F", "-L", "Teste", self.img], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def test_clean(self):
        problem, sizes = shrink.probe_ntfs(self.img)
        self.assertIsNone(problem)
        self.assertEqual(sizes["size"], 314569216)
        self.assertIsNotNone(sizes["min"])

    def test_dirty(self):
        subprocess.run(["ntfsfix", self.img], check=True, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL)
        self.assertEqual(shrink.probe_ntfs(self.img)[0], shrink.PROBLEM_DIRTY)

    def test_hibernated(self):
        for magic in (b"hibr", b"HIBR"):
            subprocess.run(["mkntfs", "-Q", "-F", "-L", "Teste", self.img], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            fake = os.path.join(self.dir.name, "hiberfil.sys")
            with open(fake, "wb") as f:
                f.write(magic + bytes(65532))
            subprocess.run(["ntfscp", "-f", self.img, fake, "hiberfil.sys"], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.assertEqual(shrink.probe_ntfs(self.img)[0], shrink.PROBLEM_HIBERNATED, magic)

    def test_a_hiberfil_that_is_zeros_is_not_hibernation(self):
        fake = os.path.join(self.dir.name, "hiberfil.sys")
        with open(fake, "wb") as f:
            f.write(bytes(65536))
        subprocess.run(["ntfscp", "-f", self.img, fake, "hiberfil.sys"], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.assertIsNone(shrink.probe_ntfs(self.img)[0])


class Tree:
    """The resizable device tree proxy: one disk with an ESP, a Windows NTFS and a BitLocker volume."""
    def __init__(self, free=0):
        self.free = free
        self.dev = {
            "vda1": ("efi", {}, 100 * 1024 ** 2, "/dev/vda1"),
            "vda2": ("ntfs", {"label": "Windows"}, 100 * GIB, "/dev/vda2"),
            "vda3": ("bitlocker", {"label": "Dados"}, 40 * GIB, "/dev/vda3"),
        }

    def GetDiskFreeSpace(self, disks):
        return self.free

    def GetDevicePartitions(self, disk):
        return list(self.dev)

    def GetDeviceData(self, name):
        data = DeviceData()
        data.name, data.device_id, data.size, data.path = name, name, self.dev[name][2], self.dev[name][3]
        return DeviceData.to_structure(data)

    def GetFormatData(self, name):
        data = DeviceFormatData()
        data.type, data.attrs = self.dev[name][0], self.dev[name][1]
        return DeviceFormatData.to_structure(data)

    def GetDeviceSizeLimits(self, name):
        return 30 * GIB, 100 * GIB

    def IsDeviceShrinkable(self, name):
        return True


class Screen(unittest.TestCase):
    def make(self, free=0, problem=None):
        from pyanaconda.ui.tui.shrink import ShrinkScreen
        screen = ShrinkScreen(Tree(free), ["vda"])
        with mock.patch("pyanaconda.ui.tui.shrink.probe_ntfs",
                        return_value=(problem, {"used": 30 * GIB})):
            screen._scan()
        return screen

    def test_bitlocker_is_never_offered_and_says_why(self):
        screen = self.make()
        rows = {r.name: r for r in screen._rows}
        self.assertFalse(rows["vda3"].offered)
        self.assertIn("BitLocker", rows["vda3"].reason)
        self.assertFalse(rows["vda1"].offered)
        self.assertTrue(rows["vda2"].offered)
        self.assertIn("Windows", rows["vda2"].line(1))
        self.assertIn("used", rows["vda2"].line(1))

    def test_a_hibernated_ntfs_is_not_offered(self):
        screen = self.make(problem=shrink.PROBLEM_HIBERNATED)
        row = [r for r in screen._rows if r.name == "vda2"][0]
        self.assertFalse(row.offered)
        self.assertIn("powercfg /h off", row.reason)

    def test_a_disk_that_cannot_fit_both_says_so(self):
        screen = self.make()
        screen._tree.GetDeviceSizeLimits = lambda name: (90 * GIB, 100 * GIB)
        screen._rows = None
        screen._free = 0
        with mock.patch("pyanaconda.ui.tui.shrink.probe_ntfs", return_value=(None, {"used": 90 * GIB})):
            screen._scan()
        row = [r for r in screen._rows if r.name == "vda2"][0]
        self.assertFalse(row.offered)
        self.assertIn("cannot fit both", row.reason)

    def test_pick_size_undo_and_continue(self):
        from simpleline.render.screen import InputState
        screen = self.make()
        self.assertEqual(screen.input(None, "1"), InputState.PROCESSED_AND_REDRAW)
        self.assertIsNotNone(screen._sizing)
        # out of range: stays asking
        screen.input(None, "19")
        self.assertIsNotNone(screen._sizing)
        screen.input(None, "30")
        row, new_size, koema = screen.choice
        self.assertEqual((row.name, new_size, koema), ("vda2", 70 * GIB, 30 * GIB))
        screen.input(None, "u")
        self.assertIsNone(screen.choice)
        # no choice and no room on the disk: cannot continue
        self.assertEqual(screen.input(None, "c"), InputState.PROCESSED_AND_REDRAW)
        screen.input(None, "1")
        screen.input(None, "20")
        self.assertEqual(screen.input(None, "c"), InputState.PROCESSED_AND_CLOSE)
        self.assertFalse(screen.cancelled)

    def test_continue_with_no_shrink_when_the_disk_is_free_enough(self):
        from simpleline.render.screen import InputState
        screen = self.make(free=25 * GIB)
        self.assertEqual(screen.input(None, "c"), InputState.PROCESSED_AND_CLOSE)
        self.assertIsNone(screen.choice)

    def test_back_cancels(self):
        from simpleline.render.screen import InputState
        screen = self.make()
        self.assertEqual(screen.input(None, "b"), InputState.PROCESSED_AND_CLOSE)
        self.assertTrue(screen.cancelled)


def table(label, parts, **extra):
    """An sfdisk --json table; parts are (node, start MiB, size MiB, type)."""
    t = {"label": label, "unit": "sectors", "sectorsize": 512, "firstlba": 2048,
         "partitions": [{"node": n, "start": s * 2048, "size": z * 2048, "type": ty} for n, s, z, ty in parts]}
    t.update(extra)
    return t


DISK = 60 * 1024    # MiB


def mbr3(c_gib):
    """A BIOS Windows 10 disk of 60 GiB: System Reserved, C:, Recovery right after it, the free tail."""
    return [("/dev/vda1", 1, 500, "7"), ("/dev/vda2", 501, c_gib * 1024, "7"),
            ("/dev/vda3", 501 + c_gib * 1024, 500, "27")]


class Regions(unittest.TestCase):
    def test_free_space_after_recovery_is_not_next_to_c(self):
        found = shrink.free_regions(table("dos", mbr3(40)), DISK * 1024 ** 2)
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0][1], DISK * 1024 ** 2)
        self.assertAlmostEqual((found[0][1] - found[0][0]) / GIB, 60 - 41.0, delta=0.1)
        # nothing free right after C:'s end (Recovery is there)
        self.assertEqual(shrink.free_around(found, (501 + 40 * 1024) * 1024 ** 2), (0, None))

    def test_the_piece_after_a_partition_is_its_adjacent(self):
        parts = mbr3(40)[:2] + [("/dev/vda3", 501 + 40 * 1024 + 4096, 500, "27")]   # a 4 GiB gap
        found = shrink.free_regions(table("dos", parts), DISK * 1024 ** 2)
        self.assertEqual(len(found), 2)
        self.assertEqual(shrink.free_around(found, (501 + 40 * 1024) * 1024 ** 2), (4096 * 1024 ** 2, 0))

    def test_gpt_end_and_tiny_gaps_are_not_room(self):
        t = table("gpt", [("/dev/vda1", 1, 99, "ESP"), ("/dev/vda2", 100, 20 * 1024, "MSD")],
                  lastlba=60 * 1024 * 2048 - 34)
        found = shrink.free_regions(t, 60 * GIB)
        self.assertEqual(found, [((100 + 20 * 1024) * 1024 ** 2, (60 * 1024 * 2048 - 33) * 512)])
        # a hole of 0.5 MiB between two partitions is not a piece
        t = table("dos", [("/dev/vda1", 1, 10, "83")])
        t["partitions"].append({"node": "/dev/vda2", "start": 11 * 2048 + 1024, "size": 2048, "type": "83"})
        self.assertEqual(len(shrink.free_regions(t, 100 * 1024 ** 2)), 1)

    def test_an_extended_partition_with_logicals_is_looked_through(self):
        t = table("dos", [("/dev/vda1", 1, 500, "7"), ("/dev/vda2", 501, 30 * 1024, "5"),
                          ("/dev/vda5", 502, 10 * 1024, "7")])
        found = shrink.free_regions(t, DISK * 1024 ** 2)
        self.assertEqual(len(found), 1)
        self.assertGreater((found[0][1] - found[0][0]) / GIB, 49)

    def test_two_pieces_below_20_gib_are_refused(self):
        # C: of 40 GiB using 1, Recovery after it, a 19 GiB tail: shrinking frees 19 GiB beside
        # C:... the old code counted the sum (37 GiB) and promised 25; the pieces are 19 and 19
        found = shrink.free_regions(table("dos", mbr3(40)), DISK * 1024 ** 2)
        tail = found[0][1] - found[0][0]
        low, high, why = shrink.shrink_range(40 * GIB, 1 * GIB, 0, tail)
        self.assertIsNone(low)
        self.assertIn("separate pieces", why)
        self.assertIn("20 GiB", why)

    def test_shrinking_enough_makes_one_piece_of_20_gib(self):
        low, high, why = shrink.shrink_range(50 * GIB, 1 * GIB, 0, 8 * GIB)
        self.assertEqual((low, high, why), (20 * GIB, 29 * GIB, None))
        self.assertEqual(shrink.windows_new_size(50 * GIB, 0, 25 * GIB), 25 * GIB)

    def test_a_big_piece_elsewhere_is_not_left_out(self):
        # with 30 GiB elsewhere the root goes there: KoemaOS cannot be promised less than that
        self.assertEqual(shrink.shrink_range(80 * GIB, 1 * GIB, 0, 30 * GIB)[:2], (30 * GIB, 59 * GIB))
        low, high, why = shrink.shrink_range(40 * GIB, 1 * GIB, 0, 25 * GIB)
        self.assertIsNone(low)
        self.assertIn("already have a piece", why)

    def test_the_plan_must_leave_20_gib(self):
        self.assertIsNone(shrink.room_problem([2 * GIB, 23 * GIB]))
        self.assertIsNone(shrink.room_problem([2 * GIB, 18 * GIB]))
        why = shrink.room_problem([2 * GIB, int(3.97 * GIB)])
        self.assertIn("20 GiB", why)
        self.assertIn("5", why)


class SplitScreen(unittest.TestCase):
    def _screen(self, c_gib):
        from pyanaconda.ui.tui.shrink import ShrinkScreen
        tail = DISK * 1024 ** 2 - (501 + c_gib * 1024 + 500) * 1024 ** 2

        class DiskTree(Tree):
            def __init__(self):
                super().__init__(free=tail)
                self.dev = {"vda1": ("ntfs", {"label": "System Reserved"}, 500 * 1024 ** 2, "/dev/vda1"),
                            "vda2": ("ntfs", {"label": "Windows"}, c_gib * GIB, "/dev/vda2"),
                            "vda3": ("ntfs", {"label": "Recovery"}, 500 * 1024 ** 2, "/dev/vda3")}

            def GetDeviceData(self, name):
                if name == "vda":
                    data = DeviceData()
                    data.name, data.device_id, data.size, data.path = "vda", "vda", DISK * 1024 ** 2, "/dev/vda"
                    return DeviceData.to_structure(data)
                return super().GetDeviceData(name)

            def GetDeviceSizeLimits(self, name):
                return 1 * GIB, 100 * GIB

        screen = ShrinkScreen(DiskTree(), ["vda"])
        with mock.patch("pyanaconda.ui.tui.shrink.read_table", return_value=table("dos", mbr3(c_gib))), \
                mock.patch("pyanaconda.ui.tui.shrink.probe_ntfs", return_value=(None, {"used": 1 * GIB})):
            screen._scan()
        return screen

    def test_the_screen_counts_the_largest_piece_not_the_total(self):
        from simpleline.render.screen import InputState
        screen = self._screen(40)
        self.assertLess(screen._largest, 20 * GIB)
        rows = {r.name: r for r in screen._rows}
        self.assertFalse(rows["vda2"].offered)
        self.assertIn("separate pieces", rows["vda2"].reason)
        self.assertEqual(screen.input(None, "c"), InputState.PROCESSED_AND_REDRAW)
        self.assertIn("largest piece", screen._message)

    def test_shrinking_enough_is_offered_and_sized_from_the_piece_next_to_c(self):
        screen = self._screen(50)
        row = [r for r in screen._rows if r.name == "vda2"][0]
        self.assertTrue(row.offered)
        self.assertEqual(row.adjacent, 0)
        screen.input(None, "1")
        screen.input(None, "25")
        self.assertEqual(screen.choice[1:], (25 * GIB, 25 * GIB))

    def test_a_tail_of_20_gib_lets_the_screen_continue_without_shrinking(self):
        from simpleline.render.screen import InputState
        screen = self._screen(30)
        self.assertGreaterEqual(screen._largest, 20 * GIB)
        self.assertEqual(screen.input(None, "c"), InputState.PROCESSED_AND_CLOSE)
