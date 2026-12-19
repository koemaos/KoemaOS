# Tests of "a disk with data is never erased unasked" and "the ISO's disk is not offered"
# (GPL-3.0-or-later). The logic is tried on plain values, then against a real file-backed disk made
# with losetup (needs the privileged container build-package.sh gives; skipped without it).
import os
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

from pyanaconda.modules.storage.plan import disk_has_data


class DiskHasData(unittest.TestCase):
    def test_values(self):
        self.assertFalse(disk_has_data([], ""))
        self.assertFalse(disk_has_data([], "disklabel"))
        self.assertTrue(disk_has_data(["vda1"], "disklabel"))
        self.assertTrue(disk_has_data([], "ext4"))


def losetup_available():
    return os.geteuid() == 0 and subprocess.run(["losetup", "-f"], capture_output=True).returncode == 0


@unittest.skipUnless(losetup_available(), "needs root and a loop device (the privileged container)")
class FileBackedDisk(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.image = self.tmp.name + "/disk.img"
        with open(self.image, "wb") as f:
            f.truncate(64 * 1024 * 1024)
        subprocess.run(["mkfs.ext4", "-q", self.image], check=True)
        # the next free device, then its node (a container only has the nodes that existed when it was
        # made, and the kernel makes /dev/loopN on this very request), and only then the file is attached
        # the first word: a recent losetup adds " (lost)" when the node is not in /dev yet
        self.loop = self.run_ok(["losetup", "-f"]).split()[0]
        if not os.path.exists(self.loop):
            numbers = open("/sys/block/%s/dev" % os.path.basename(self.loop)).read().strip().split(":")
            os.mknod(self.loop, 0o660 | stat.S_IFBLK, os.makedev(int(numbers[0]), int(numbers[1])))
        self.run_ok(["losetup", self.loop, self.image])
        self.addCleanup(subprocess.run, ["losetup", "-d", self.loop])
        self.addCleanup(self.tmp.cleanup)

    def run_ok(self, command):
        # a failing command says why in the test's message, not only its exit code
        done = subprocess.run(command, capture_output=True, text=True)
        if done.returncode != 0:
            self.fail("%s exited with %d: %s" % (" ".join(command), done.returncode, done.stderr.strip()))
        return done.stdout

    def test_a_filesystem_on_the_disk_is_data_and_is_not_made_up(self):
        out = subprocess.run(["blkid", "-o", "value", "-s", "TYPE", self.loop], capture_output=True, text=True)
        self.assertEqual(out.stdout.strip(), "ext4")
        self.assertTrue(disk_has_data([], out.stdout.strip()))

    def test_the_device_under_a_mount_is_found_for_protection(self):
        # the same call that finds /run/archiso/bootmnt's disk, on a mount point of ours
        from pyanaconda.modules.storage.devicetree.utils import find_backing_device
        mount = self.tmp.name + "/m"
        os.mkdir(mount)
        subprocess.run(["mount", "-o", "ro", self.loop, mount], check=True)
        try:
            tree = mock.Mock()
            tree.get_device_by_name.side_effect = lambda name, hidden=False: name
            self.assertEqual(find_backing_device(tree, mount), os.path.basename(self.loop))
        finally:
            subprocess.run(["umount", mount], check=True)


if __name__ == "__main__":
    unittest.main()
