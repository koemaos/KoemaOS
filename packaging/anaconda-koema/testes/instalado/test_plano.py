# Tests of the plan the Storage module makes for both interfaces of the installer (GPL-3.0-or-later):
# what is erased, shrunk, created and kept, the EFI partition that stays, Secure Boot. The device tree
# is a stand-in; the text of the text interface is in test_resumo.py.
import json
import os
import tempfile
import unittest
from unittest import mock

from pyanaconda.modules.common.errors.storage import (
    UnavailableStorageError,
    UnknownDeviceError,
)
from pyanaconda.modules.common.structures.storage import (
    DeviceActionData,
    DeviceData,
    DeviceFormatData,
)
from pyanaconda.modules.storage import plan
from pyanaconda.modules.storage.storage import StorageService
from pyanaconda.modules.storage.storage_interface import StorageInterface

GIB = 1024 ** 3


class View:
    """A view of a device tree: {name: (children, format type, size, attrs)} and a list of actions."""

    def __init__(self, devices, actions=()):
        self.devices = devices
        self.actions = list(actions)

    def get_device_data(self, name):
        if name not in self.devices:
            raise UnknownDeviceError(name)
        children, _format, size, _attrs = self.devices[name]
        data = DeviceData()
        data.name = name
        data.children = children
        data.size = size
        return data

    def get_format_data(self, name):
        if name not in self.devices:
            raise UnknownDeviceError(name)
        _children, fmt, _size, attrs = self.devices[name]
        data = DeviceFormatData()
        data.type = fmt
        data.attrs = attrs
        return data

    def get_actions(self):
        return self.actions


def action(kind, obj, name, description=""):
    data = DeviceActionData()
    data.action_type = kind
    data.object_type = obj
    data.object_description = description or obj
    data.device_name = name
    return data


# a disk with an EFI partition, Windows and a Linux
CURRENT = View({
    "vda": (["vda1", "vda2", "vda3"], "disklabel", 100 * GIB, {}),
    "vda1": ([], "efi", 512 * 1024 ** 2, {"mount-point": "/boot/efi"}),
    "vda2": ([], "ntfs", 60 * GIB, {"label": "Windows"}),
    "vda3": ([], "ext4", 20 * GIB, {}),
    "vdb": ([], "", 10 * GIB, {}),
})


class Devices(unittest.TestCase):
    def test_partitions_and_a_whole_disk_file_system_are_listed_and_an_empty_disk_is_not(self):
        view = View({"vda": (["vda1", "vda2"], "disklabel", 40 * GIB, {}),
                     "vda1": ([], "efi", 512 * 1024 ** 2, {"mount-point": "/boot/efi"}),
                     "vda2": ([], "ntfs", 20 * GIB, {"label": "Windows"}),
                     "vdb": ([], "ext4", 10 * GIB, {}),
                     "vdc": ([], "", 10 * GIB, {})})
        found = plan.devices_on(view, ["vda", "vdb", "vdc"])
        self.assertEqual(list(found), ["vda1", "vda2", "vdb"])
        self.assertEqual(found["vda1"], {"name": "vda1", "type": "efi", "size": 512 * 1024 ** 2,
                                         "size_text": "512 MiB", "mount_point": "/boot/efi"})
        self.assertEqual(found["vda2"]["label"], "Windows")
        self.assertEqual(found["vda2"]["size_text"], "20 GiB")
        self.assertEqual(found["vdb"]["type"], "ext4")

    def test_a_device_with_no_known_file_system_says_so(self):
        self.assertEqual(plan.device_info(CURRENT.get_device_data("vdb"), CURRENT.get_format_data("vdb"))["type"], "?")

    def test_disk_has_data(self):
        self.assertFalse(plan.disk_has_data([], ""))
        self.assertFalse(plan.disk_has_data([], "disklabel"))
        self.assertTrue(plan.disk_has_data(["vda1"], "disklabel"))
        self.assertTrue(plan.disk_has_data([], "ext4"))


class Actions(unittest.TestCase):
    def test_the_volume_of_a_btrfs_is_not_told_apart_from_its_partition(self):
        actions = [action("create", "device", "vda3"), action("create", "device", "root", "btrfs subvolume"),
                   action("create", "format", "vda3")]
        self.assertEqual(plan.plan_actions(actions), [("create", "device", "vda3"), ("create", "format", "vda3")])


class Groups(unittest.TestCase):
    BEFORE = {"vda1": {}, "vda2": {}, "vda3": {}}

    def test_use_free_space_erases_nothing_and_keeps_everything(self):
        groups = plan.group_plan([("create", "device", "vda4"), ("create", "format", "vda4")], self.BEFORE, {})
        self.assertEqual(groups, {"erased": [], "shrunk": [], "created": ["vda4"], "encrypted": [],
                                  "kept": ["vda1", "vda2", "vda3"]})

    def test_replacing_a_partition_erases_it_and_creates_it_again(self):
        groups = plan.group_plan([("destroy", "format", "vda3"), ("destroy", "device", "vda3"),
                                  ("create", "device", "vda3"), ("create", "format", "vda3")], self.BEFORE, {})
        self.assertEqual((groups["erased"], groups["created"], groups["kept"]), (["vda3"], ["vda3"], ["vda1", "vda2"]))

    def test_a_shrunk_partition_does_not_stay(self):
        groups = plan.group_plan([("resize", "device", "vda2")], self.BEFORE, {})
        self.assertEqual((groups["shrunk"], groups["kept"]), (["vda2"], ["vda1", "vda3"]))

    def test_what_is_not_on_the_disks_now_is_not_erased(self):
        self.assertEqual(plan.group_plan([("destroy", "device", "vdz9")], self.BEFORE, {})["erased"], [])

    def test_a_luks_device_is_encrypted(self):
        groups = plan.group_plan([("create", "device", "vda4"), ("create", "device", "luks-vda4")], {},
                                 {"vda4": {"type": "luks"}, "luks-vda4": {"type": "btrfs"}})
        self.assertEqual(groups["encrypted"], ["vda4"])


class Whole(unittest.TestCase):
    def build(self, planned, efivars="/nonexistent"):
        return plan.build_plan(CURRENT, planned, ["vda"], efivars)

    def test_erase_all_of_the_disk(self):
        planned = View({"vda1": ([], "efi", 629 * 1024 ** 2, {"mount-point": "/boot/efi"}),
                        "vda2": ([], "btrfs", 90 * GIB, {"mount-point": "/"})},
                       [action("destroy", "device", n) for n in ("vda3", "vda2", "vda1")]
                       + [action("create", "device", "vda1"), action("create", "device", "vda2")])
        built = self.build(planned)
        self.assertEqual(built["erased"], ["vda3", "vda2", "vda1"])  # the order blivet makes them in
        self.assertEqual(built["created"], ["vda1", "vda2"])
        self.assertEqual(built["kept"], [])
        self.assertEqual(built["after"]["vda2"]["type"], "btrfs")
        self.assertEqual(built["before"]["vda2"]["label"], "Windows")
        self.assertIsNone(built["kept_esp"])
        self.assertFalse(built["secure_boot"])

    def test_the_efi_partition_that_stays_is_found(self):
        planned = View({"vda1": ([], "efi", 512 * 1024 ** 2, {"mount-point": "/boot/efi"}),
                        "vda4": ([], "btrfs", 15 * GIB, {"mount-point": "/"})},
                       [action("create", "device", "vda4"), action("create", "format", "vda4")])
        built = self.build(planned)
        self.assertEqual((built["erased"], built["created"]), ([], ["vda4"]))
        self.assertEqual(built["kept"], ["vda1", "vda2", "vda3"])
        self.assertEqual(built["kept_esp"], "vda1")
        self.assertEqual(built["efi_dir"], "koemaos")

    def test_an_efi_partition_that_is_erased_is_not_the_one_that_stays(self):
        planned = View({"vda1": ([], "efi", 512 * 1024 ** 2, {"mount-point": "/boot/efi"})},
                       [action("destroy", "device", "vda1"), action("create", "device", "vda1")])
        self.assertIsNone(self.build(planned)["kept_esp"])

    def test_a_shrunk_partition_has_its_new_size(self):
        planned = View({"vda2": ([], "ntfs", 30 * GIB, {"label": "Windows"}),
                        "vda4": ([], "btrfs", 30 * GIB, {"mount-point": "/"})},
                       [action("resize", "device", "vda2"), action("create", "device", "vda4")])
        built = self.build(planned)
        self.assertEqual(built["shrunk"], ["vda2"])
        self.assertEqual(built["before"]["vda2"]["size_text"], "60 GiB")
        self.assertEqual(built["after"]["vda2"]["size_text"], "30 GiB")

    def test_the_plan_is_plain_values_that_survive_json(self):
        planned = View({"vda3": ([], "btrfs", 20 * GIB, {"mount-point": "/"})},
                       [action("destroy", "device", "vda3"), action("create", "device", "vda3")])
        built = self.build(planned)
        self.assertEqual(json.loads(json.dumps(built)), built)
        self.assertEqual(sorted(built), sorted(["before", "after", "actions", "kept_esp", "efi_dir", "secure_boot",
                                                "erased", "shrunk", "created", "encrypted", "kept"]))

    def test_secure_boot_is_part_of_the_plan(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(os.path.join(folder, "SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"), "wb") as f:
                f.write(b"\x06\x00\x00\x00\x01")
            self.assertTrue(self.build(View({}), folder)["secure_boot"])


class SecureBoot(unittest.TestCase):
    def check(self, content):
        with tempfile.TemporaryDirectory() as folder:
            if content is not None:
                with open(os.path.join(folder, "SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"), "wb") as f:
                    f.write(content)
            return plan.secure_boot_enabled(folder)

    def test_on_off_and_missing(self):
        self.assertTrue(self.check(b"\x06\x00\x00\x00\x01"))
        self.assertFalse(self.check(b"\x06\x00\x00\x00\x00"))
        self.assertFalse(self.check(None))
        self.assertFalse(self.check(b"\x06"))


class Service(unittest.TestCase):
    def test_the_plan_needs_an_applied_partitioning(self):
        service = StorageService.__new__(StorageService)
        service._applied_partitioning = None
        with self.assertRaises(UnavailableStorageError):
            service.get_koema_plan()

    def test_the_plan_is_made_of_the_current_storage_and_the_applied_one_for_the_selected_disks(self):
        service = StorageService.__new__(StorageService)
        service._current_storage = mock.Mock(name="current")
        service._applied_partitioning = mock.Mock(storage=mock.Mock(name="planned"))
        service._disk_selection_module = mock.Mock(selected_disks=["vda"])
        with mock.patch("pyanaconda.modules.storage.storage.build_plan", return_value={"erased": []}) as build:
            self.assertEqual(json.loads(service.get_koema_plan()), {"erased": []})
        current, planned, disks = build.call_args[0]
        self.assertIs(current.storage, service._current_storage)
        self.assertIs(planned.storage, service._applied_partitioning.storage)
        self.assertEqual(disks, ["vda"])

    def test_the_method_is_on_the_dbus_interface(self):
        self.assertIn('<method name="GetKoemaPlan">', StorageInterface.__dbus_xml__)


if __name__ == "__main__":
    unittest.main()
