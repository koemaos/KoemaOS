# Tests of the live-root detection, the kernel copy and the initramfs step (GPL-3.0-or-later).
# They run in the container the package was installed in; a temp dir stands for the root.
import os
import tempfile
import unittest
from unittest import mock

from pyanaconda.modules.common.errors.installation import BootloaderInstallationError
from pyanaconda.modules.common.errors.payload import SourceSetupError
from pyanaconda.modules.payloads.payload.live_os.utils import _kernel_version, get_kernel_version_list
from pyanaconda.modules.payloads.source.live_os.initialization import (
    DetectLiveOSImageTask,
    SetUpLiveOSSourceTask,
)
from pyanaconda.modules.storage.bootloader import utils as bl


def touch(root, path, text=""):
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


class KernelList(unittest.TestCase):
    def test_version_of_both_layouts(self):
        self.assertEqual(_kernel_version("/r/usr/lib/modules/6.12.1-arch1-1/vmlinuz"), "6.12.1-arch1-1")
        self.assertEqual(_kernel_version("/r/boot/vmlinuz-6.1.0"), "6.1.0")

    def test_arch_kernel_is_found_in_usr_lib_modules(self):
        with tempfile.TemporaryDirectory() as root:
            touch(root, "usr/lib/modules/6.12.1-arch1-1/vmlinuz")
            self.assertEqual(get_kernel_version_list(root), ["6.12.1-arch1-1"])

    def test_empty_image_has_no_kernel(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertEqual(get_kernel_version_list(root), [])


class ArchisoRoot(unittest.TestCase):
    def test_detection_wants_a_mount(self):
        task = DetectLiveOSImageTask()
        with mock.patch("os.path.ismount", return_value=True):
            self.assertEqual(task._check_archiso("/run/archiso/airootfs"), "/run/archiso/airootfs")
        with mock.patch("os.path.ismount", return_value=False):
            self.assertIsNone(task._check_archiso("/run/archiso/airootfs"))

    def _bind(self, rc):
        task = SetUpLiveOSSourceTask.__new__(SetUpLiveOSSourceTask)
        with tempfile.TemporaryDirectory() as tmp:
            task._target_mount = tmp + "/live"
            with mock.patch(
                "pyanaconda.modules.payloads.source.live_os.initialization.execWithRedirect",
                return_value=rc,
            ) as run:
                task._bind_directory("/run/archiso/airootfs")
            return run, tmp

    def test_bind_is_read_only_at_the_target(self):
        run, tmp = self._bind(0)
        run.assert_called_once_with("mount", ["-o", "bind,ro", "/run/archiso/airootfs", tmp + "/live"])

    def test_a_failed_bind_stops_the_install(self):
        with self.assertRaises(SourceSetupError):
            self._bind(32)


class KernelAndInitramfs(unittest.TestCase):
    def test_kernel_goes_where_the_preset_looks(self):
        with tempfile.TemporaryDirectory() as root:
            touch(root, "usr/lib/modules/6.1-arch1/vmlinuz", "KERNEL")
            touch(root, "usr/lib/modules/6.1-arch1/pkgbase", "linux-zen\n")
            os.makedirs(root + "/boot")
            bl._copy_kernel(root, "6.1-arch1")
            with open(root + "/boot/vmlinuz-linux-zen") as f:
                self.assertEqual(f.read(), "KERNEL")

    def test_kernel_without_pkgbase_is_linux(self):
        with tempfile.TemporaryDirectory() as root:
            touch(root, "usr/lib/modules/6.1-arch1/vmlinuz", "K")
            os.makedirs(root + "/boot")
            bl._copy_kernel(root, "6.1-arch1")
            self.assertTrue(os.path.isfile(root + "/boot/vmlinuz-linux"))

    def test_initramfs_is_mkinitcpio_for_every_preset_in_the_target(self):
        with mock.patch.object(bl, "execWithRedirect", return_value=0) as run:
            bl.recreate_initrds("/mnt/sysroot", ["6.1-arch1"])
        run.assert_called_once_with("mkinitcpio", ["-P"], root="/mnt/sysroot")

    def test_failed_mkinitcpio_stops_the_install(self):
        with mock.patch.object(bl, "execWithRedirect", return_value=1):
            with self.assertRaises(BootloaderInstallationError):
                bl.recreate_initrds("/mnt/sysroot", ["6.1-arch1"])


if __name__ == "__main__":
    unittest.main()
