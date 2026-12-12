# Tests of the install on a USB disk (GPL-3.0-or-later): the system stays whole on it
# (its own EFI partition, GRUB at the removable path, no firmware entry, no os-prober), the disk
# screen and the summary say it, an internal target stays as it was, and opening the installer
# does not probe the ext minimum size (resize2fs -P writes to a dirty file system).
import os
import tempfile
import unittest
from unittest import mock

from blivet.errors import FSError
from blivet.tasks import fsminsize

from pyanaconda.core.configuration.anaconda import conf
from pyanaconda.modules.common.structures.storage import DeviceData, DeviceFormatData
from blivet.devices import BTRFSVolumeDevice

from pyanaconda.modules.storage import initialization
from pyanaconda.modules.storage.devicetree import root
from pyanaconda.modules.storage.bootloader import efi, grub2
from pyanaconda.ui.lib import esp
from pyanaconda.ui.tui.spokes.storage import StorageSpoke

MIB = 1024 ** 2
GIB = 1024 ** 3


class Tree:
    """The device tree proxy: {name: (children, format type, size, removable, bus)}."""
    def __init__(self, devices):
        self.devices = devices

    def GetDeviceData(self, name):
        children, _fmt, size, removable, bus = self.devices[name]
        data = DeviceData()
        data.name, data.children, data.size, data.removable = name, children, size, removable
        data.attrs = {"model": "DISK", "bus": bus}  # blivet says "USB" (ID_BUS=usb in capitals)
        return DeviceData.to_structure(data)

    def GetFormatData(self, name):
        data = DeviceFormatData()
        data.type = self.devices[name][1]
        return DeviceFormatData.to_structure(data)


# an internal NVMe disk with the EFI partition of another system, a USB stick and a USB SSD (fixed)
TREE = Tree({
    "nvme0n1": (["nvme0n1p1"], "disklabel", 20 * GIB, False, ""),
    "nvme0n1p1": ([], "efi", 600 * MIB, False, ""),
    "sda": ([], "", 32 * GIB, True, "USB"),
    "sdb": ([], "", 500 * GIB, False, "USB"),
})


class Marking(unittest.TestCase):
    def test_usb_is_by_the_bus_not_by_the_removable_flag(self):
        self.assertEqual(esp.usb_disks(TREE, ["nvme0n1", "sda", "sdb"]), ["sda", "sdb"])

    def test_the_disk_screen_marks_a_usb_disk_and_not_an_internal_one(self):
        spoke = StorageSpoke.__new__(StorageSpoke)
        spoke._device_tree = TREE
        self.assertTrue(spoke._format_disk_info("sda").endswith("(sda), USB"))
        self.assertTrue(spoke._format_disk_info("sdb").endswith("(sdb), USB"))
        self.assertNotIn("USB", spoke._format_disk_info("nvme0n1"))

    def test_the_summary_text_says_what_a_usb_target_means(self):
        text = esp.usb_text()
        self.assertIn("USB", text)
        self.assertIn("own EFI partition", text)
        self.assertIn("not changed", text)
        self.assertNotIn("The EFI partition of another disk is used", text)


class Collect(unittest.TestCase):
    def test_a_usb_disk_is_not_a_place_to_borrow_an_efi_partition_from(self):
        tree = Tree({**TREE.devices, "sdb": (["sdb1"], "disklabel", 500 * GIB, False, "USB"),
                     "sdb1": ([], "efi", 600 * MIB, False, "USB")})
        self.assertEqual(list(esp.collect_disks(tree, ["nvme0n1", "sdb"])), ["nvme0n1"])


class Apply(unittest.TestCase):
    """The EFI partition of another disk is used for an internal target and never for a USB one."""
    def run_apply(self, target):
        spoke = StorageSpoke.__new__(StorageSpoke)
        spoke._device_tree = TREE
        spoke._other_esp = None
        spoke._selected_disks = [target]
        spoke._available_disks = ["nvme0n1", "sda", "sdb"]
        spoke._bootloader_module = mock.Mock()
        spoke._disk_select_module = mock.Mock(ProtectedDevices=[])
        with mock.patch("pyanaconda.ui.tui.spokes.storage.apply_disk_selection"), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.os.path.exists", return_value=True):
            spoke.apply()
        return spoke

    def test_a_usb_target_borrows_no_efi_partition_and_protects_no_disk(self):
        for target in ("sda", "sdb"):
            spoke = self.run_apply(target)
            self.assertIsNone(spoke._other_esp)
            self.assertEqual(spoke._disk_select_module.ProtectedDevices, [])

    def test_an_internal_target_still_borrows_the_one_of_another_disk(self):
        tree = Tree({**TREE.devices, "vda": ([], "", 60 * GIB, False, "")})
        spoke = StorageSpoke.__new__(StorageSpoke)
        spoke._device_tree, spoke._other_esp, spoke._selected_disks = tree, None, ["vda"]
        spoke._available_disks = ["nvme0n1", "vda"]
        spoke._bootloader_module = mock.Mock()
        spoke._disk_select_module = mock.Mock(ProtectedDevices=[])
        with mock.patch("pyanaconda.ui.tui.spokes.storage.apply_disk_selection"), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.os.path.exists", return_value=True):
            spoke.apply()
        self.assertEqual(spoke._other_esp, ("nvme0n1", "nvme0n1p1"))


def calls(run):
    return [(c.args[0], c.args[1]) for c in run.call_args_list]


def loader_on(disk):
    loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
    loader._is_32bit_firmware = False
    loader.stage1_disk = disk
    return loader


class Grub(unittest.TestCase):
    def install(self, disk):
        with mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run, \
                mock.patch.object(efi.EFIGRUB, "_free_efi_dir", return_value=(conf.bootloader.efi_dir, [])), \
                mock.patch.object(efi.EFIGRUB, "_clear_entries", return_value=""), \
                mock.patch.object(efi.EFIGRUB, "_write_other_koemaos_script"):
            loader_on(disk).install()
        return calls(run)[0][1]

    def test_on_a_usb_disk_grub_goes_to_the_removable_path_and_writes_no_firmware_entry(self):
        for disk in (mock.Mock(bus="USB", removable=True), mock.Mock(bus="USB", removable=False)):
            args = self.install(disk)
            self.assertIn("--removable", args)
            self.assertIn("--no-nvram", args)

    def test_on_an_internal_disk_the_install_is_the_same_as_before(self):
        # even a removable flag alone (an SD card reader) is not the USB bus
        for disk in (mock.Mock(bus="ATA", removable=False), mock.Mock(bus="", removable=True), None):
            self.assertEqual(self.install(disk), [
                "--target=x86_64-efi", "--efi-directory=/boot/efi", "--bootloader-id=" + conf.bootloader.efi_dir])

    def defaults(self, disk):
        loader = grub2.GRUB2.__new__(grub2.GRUB2)
        loader._timeout, loader.console, loader.use_bls, loader.boot_args = None, "", False, set()
        loader.stage1_disk = disk
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/default")
            with mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                   return_value=root):
                loader.write_defaults()
            return open(root + "/etc/default/grub").read().splitlines()

    def test_a_usb_system_does_not_probe_the_other_disks_for_systems(self):
        self.assertIn("GRUB_DISABLE_OS_PROBER=true", self.defaults(mock.Mock(bus="USB")))

    def test_an_internal_system_lists_the_other_systems_as_before(self):
        self.assertIn("GRUB_DISABLE_OS_PROBER=false", self.defaults(mock.Mock(bus="ATA")))


class NoWriteWhileOpening(unittest.TestCase):
    def test_the_ext_minimum_size_is_not_probed(self):
        with mock.patch.object(fsminsize.Ext2FSMinSize, "do_task", fsminsize.Ext2FSMinSize.do_task), \
                mock.patch.object(initialization, "udev"), mock.patch.object(initialization, "lvm"), \
                mock.patch.object(initialization, "start_service"), \
                mock.patch.object(initialization, "_set_default_label_type"):
            initialization.enable_installer_mode()
            fs = mock.Mock()
            with mock.patch("blivet.tasks.fsminsize.BlockDev.fs.ext2_get_min_size") as probe:
                with self.assertRaises(FSError):
                    fsminsize.Ext2FSMinSize.do_task(fs)
            probe.assert_not_called()


class NoMount(unittest.TestCase):
    """Opening the installer mounts no file system of a disk it was not told to use, except read-only."""
    def test_no_existing_installation_is_looked_for(self):
        tree = mock.Mock()
        self.assertEqual(root.find_existing_installations(tree), [])
        self.assertEqual(tree.mock_calls, [])

    def test_the_btrfs_subvolumes_are_listed_from_a_read_only_mount(self):
        with mock.patch.object(initialization, "udev"), mock.patch.object(initialization, "lvm"), \
                mock.patch.object(initialization, "start_service"), \
                mock.patch.object(initialization, "_set_default_label_type"), \
                mock.patch.object(fsminsize.Ext2FSMinSize, "do_task", fsminsize.Ext2FSMinSize.do_task), \
                mock.patch.object(BTRFSVolumeDevice, "list_subvolumes", BTRFSVolumeDevice.list_subvolumes), \
                mock.patch.object(BTRFSVolumeDevice, "_get_default_subvolume_id",
                                  BTRFSVolumeDevice._get_default_subvolume_id):
            initialization.enable_installer_mode()
            volume = BTRFSVolumeDevice.__new__(BTRFSVolumeDevice)
            volume.exists = True
            fmt = mock.Mock(exists=True, status=False, mountopts="subvolid=5", type="btrfs", device="/dev/x")
            with mock.patch("blivet.devices.btrfs.blockdev.fs") as fs, \
                    mock.patch.object(BTRFSVolumeDevice, "setup"), \
                    mock.patch.object(BTRFSVolumeDevice, "format", fmt, create=True), \
                    mock.patch.object(BTRFSVolumeDevice, "original_format", fmt, create=True), \
                    mock.patch.object(BTRFSVolumeDevice, "_get_any_btrfs_mountpoint", return_value=None), \
                    mock.patch.object(BTRFSVolumeDevice, "_list_subvolumes", return_value=[]), \
                    mock.patch("blivet.devices.btrfs.flags.auto_dev_updates", True):
                volume.list_subvolumes()
            self.assertEqual(fs.mount.call_args.args[3], "subvolid=5,ro")
            self.assertEqual(fmt.mountopts, "subvolid=5")


if __name__ == "__main__":
    unittest.main()
