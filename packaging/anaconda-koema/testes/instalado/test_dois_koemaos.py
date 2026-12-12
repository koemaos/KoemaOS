# Tests of two KoemaOS on one EFI partition (GPL-3.0-or-later): the second one gets its own
# folder and firmware entry and does not write over the first, a KoemaOS whose disk is gone does not
# hold its folder, the summary says the other one is kept, and the menu lists it.
import os
import subprocess
import tempfile
import unittest
from unittest import mock

from pyanaconda.core import koemaos_efi
from pyanaconda.core.configuration.anaconda import conf
from pyanaconda.modules.storage.bootloader import efi
from pyanaconda.ui.lib import esp
from pyanaconda.ui.tui.spokes.storage import StorageSpoke

BOOT_A = "3333aaaa-0000-4000-8000-000000000001"
BOOT_B = "3333aaaa-0000-4000-8000-000000000002"
IMAGE_OTHER_DISK = b"\x00\x00search.fs_uuid %s root \nset prefix=($root)'/grub'\n\x00" % BOOT_A.encode()
IMAGE_SAME_DISK = b"MZ\x00\x00(,gpt2)/grub\x00"
IMAGE_NO_SEPARATE_BOOT = b"MZ\x00\x00(,gpt3)/boot/grub\x00"
ESP_PARTUUID = "3333aaaa-0000-4000-8000-000000000003"


def esp_with(folders):
    """A directory like a mounted EFI partition: {folder: bytes of its grubx64.efi, or None for an empty folder}."""
    directory = tempfile.TemporaryDirectory()
    for name, image in folders.items():
        os.makedirs(directory.name + "/EFI/" + name)
        if image is not None:
            with open(directory.name + "/EFI/" + name + "/grubx64.efi", "wb") as f:
                f.write(image)
    return directory


class Ids(unittest.TestCase):
    def test_the_first_one_is_koemaos_and_the_next_ones_are_numbered(self):
        self.assertEqual([koemaos_efi.efi_id(n) for n in (1, 2, 3, 10)],
                         ["koemaos", "koemaos-2", "koemaos-3", "koemaos-10"])

    def test_an_empty_partition_gives_koemaos(self):
        self.assertEqual(koemaos_efi.pick({}, {}, lambda u: True), ("koemaos", []))

    def test_a_partition_with_a_koemaos_gives_the_next_free_number_and_keeps_the_other(self):
        self.assertEqual(koemaos_efi.pick({"koemaos": BOOT_A}, {}, lambda u: True), ("koemaos-2", ["koemaos"]))
        self.assertEqual(koemaos_efi.pick({"koemaos": BOOT_A, "koemaos-2": BOOT_B}, {}, lambda u: True),
                         ("koemaos-3", ["koemaos", "koemaos-2"]))

    def test_the_first_free_number_is_used_when_there_is_a_gap(self):
        self.assertEqual(koemaos_efi.pick({"koemaos": BOOT_A, "koemaos-3": BOOT_B}, {}, lambda u: True),
                         ("koemaos-2", ["koemaos", "koemaos-3"]))

    def test_a_koemaos_whose_system_is_gone_does_not_hold_its_folder(self):
        # the reinstall over the old one: its /boot is erased, so the folder is used again, no koemaos-2 left over
        alive = lambda uuid: uuid != BOOT_B
        self.assertEqual(koemaos_efi.pick({"koemaos": BOOT_A, "koemaos-2": BOOT_B}, {}, alive),
                         ("koemaos-2", ["koemaos"]))
        self.assertEqual(koemaos_efi.pick({"koemaos": BOOT_B}, {}, alive), ("koemaos", []))

    def test_a_folder_with_no_image_is_taken_over_and_an_image_that_names_no_system_is_kept(self):
        self.assertEqual(koemaos_efi.pick({"koemaos": None}, {}, lambda u: True), ("koemaos", []))
        self.assertEqual(koemaos_efi.pick({"koemaos": ""}, {}, lambda u: False), ("koemaos-2", ["koemaos"]))

    def test_an_entry_of_another_efi_partition_holds_its_name_and_one_of_this_partition_does_not(self):
        # the entries of the name are deleted before grub-install: the one of the other disk would be lost
        self.assertEqual(koemaos_efi.pick({}, {"koemaos": "1111"}, lambda u: True, ESP_PARTUUID),
                         ("koemaos-2", ["koemaos"]))
        self.assertEqual(koemaos_efi.pick({}, {"koemaos": ESP_PARTUUID}, lambda u: True, ESP_PARTUUID.upper()),
                         ("koemaos", []))


BEFORE = ("BootCurrent: 0002\nBootOrder: 0002,0009,0000\nBoot0000* BootManagerMenuApp\tFvVol(1)\n"
          "Boot0002* UEFI QEMU DVD-ROM\tPciRoot(0x0)\nBoot0009* koemaos\tHD(1,GPT,aaa,0x800,0x1)/\\EFI\\koemaos\\grubx64.efi\n")
NEW_NAME = ("BootOrder: 000A,0002,0009,0000\nBoot0000* BootManagerMenuApp\tFvVol(1)\nBoot0002* UEFI QEMU DVD-ROM\tPciRoot(0x0)\n"
            "Boot0009* koemaos\tHD(1,GPT,aaa,0x800,0x1)\nBoot000A* koemaos-2\tHD(1,GPT,aaa,0x800,0x1)\n")


class BootOrder(unittest.TestCase):
    def test_the_new_entry_goes_last_so_the_first_koemaos_still_starts_the_computer(self):
        self.assertEqual(koemaos_efi.boot_order(BEFORE, NEW_NAME, "koemaos-2"), "0002,0009,0000,000A")

    def test_an_entry_that_was_replaced_keeps_its_place(self):
        before = NEW_NAME.replace("000A,0002,0009,0000", "0009,000A,0002,0000")
        # grub-install deleted koemaos-2 and made it again as 000B, first
        after = before.replace("000A", "000B").replace("0009,000B,0002", "000B,0009,0002")
        self.assertEqual(koemaos_efi.boot_order(before, after, "koemaos-2"), "0009,000B,0002,0000")

    def test_nothing_to_set_when_the_order_is_already_right(self):
        self.assertIsNone(koemaos_efi.boot_order(NEW_NAME, NEW_NAME, "koemaos-2"))
        self.assertIsNone(koemaos_efi.boot_order("", "", "koemaos-2"))

    def test_the_install_sets_the_order_only_when_a_koemaos_stays(self):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        loader._is_32bit_firmware = False
        loader.stage1_disk = mock.Mock(bus="NVMe")
        # findmnt (three times), efibootmgr before and after grub-install
        listings = iter([ESP_PARTUUID, "/dev/nvme0n1p1", BOOT_B, BEFORE, NEW_NAME])
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/grub.d")
            with mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run, \
                    mock.patch.object(koemaos_efi, "choose", return_value=("koemaos-2", ["koemaos"])), \
                    mock.patch.object(efi.util, "execWithCapture", side_effect=lambda *a, **k: next(listings)), \
                    mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                      return_value=root):
                loader.install()
        self.assertEqual([c.args for c in run.call_args_list][-1], ("efibootmgr", ["-o", "0002,0009,0000,000A"]))


class Entries(unittest.TestCase):
    def test_an_entry_on_a_partition_the_plan_erases_does_not_hold_its_name(self):
        # the old KoemaOS and its EFI partition are erased: the entry points at nothing, the name is free
        with mock.patch.object(koemaos_efi.util, "execWithCapture", return_value=BEFORE), \
                mock.patch.object(koemaos_efi, "partition_exists", return_value=True):
            self.assertEqual(koemaos_efi.choose(None, None, (), ()), ("koemaos-2", ["koemaos"]))
            self.assertEqual(koemaos_efi.choose(None, None, (), ("AAA",)), ("koemaos", []))

    def test_an_inactive_entry_on_another_efi_partition_holds_its_name_and_is_not_deleted(self):
        # efibootmgr -v: an inactive entry has a space where the active ones have "*"
        listing = (
            "BootCurrent: 0001\nTimeout: 0 seconds\nBootOrder: 0001,0000,0009\n"
            "Boot0000* UiApp\tFvVol(7cb8bdc9-f8eb-4f34-aaea-3ee4af6516a1)/FvFile(462caa21-7614-4503-836e-8ab6f4662331)\n"
            "Boot0001* UEFI QEMU DVD-ROM QM00005 \tPciRoot(0x0)/Pci(0x1f,0x2)/Sata(0,0,0)\n"
            "Boot0009  koemaos\tHD(1,GPT,2222aaaa-0000-4000-8000-000000000001,0x800,0x12c000)/File(\\EFI\\koemaos\\grubx64.efi)\n")
        self.assertEqual(koemaos_efi.slots_named(listing, "koemaos"), ["0009"])
        self.assertEqual(koemaos_efi.read_entries(listing, lambda partuuid: True),
                         {"koemaos": "2222aaaa-0000-4000-8000-000000000001"})
        with mock.patch.object(koemaos_efi.util, "execWithCapture", return_value=listing), \
                mock.patch.object(koemaos_efi, "partition_exists", return_value=True):
            self.assertEqual(koemaos_efi.choose(None, "1111aaaa-0000-4000-8000-000000000002"),
                             ("koemaos-2", ["koemaos"]))
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        with mock.patch.object(efi.util, "execWithCapture", return_value=listing), \
                mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run:
            loader._clear_entries("koemaos-2")
        run.assert_not_called()

    def test_the_slots_of_an_entry_name(self):
        self.assertEqual(koemaos_efi.slots_named(NEW_NAME, "koemaos-2"), ["000A"])
        self.assertEqual(koemaos_efi.slots_named(NEW_NAME, "koemaos"), ["0009"])
        self.assertEqual(koemaos_efi.slots_named(NEW_NAME, "koemaos-3"), [])

    def test_the_old_entry_of_the_name_is_deleted_before_grub_install_makes_its_own(self):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        with mock.patch.object(efi.util, "execWithCapture", return_value=NEW_NAME), \
                mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run:
            self.assertEqual(loader._clear_entries("koemaos-2"), NEW_NAME)
        self.assertEqual([c.args for c in run.call_args_list], [("efibootmgr", ["-b", "000A", "-B"])])


class Relative(unittest.TestCase):
    """The image of a KoemaOS whose /boot is on the disk of its EFI partition names the partition by number."""
    def alive(self, name, own="", gone=(), uuid=""):
        with mock.patch.object(koemaos_efi, "partition_name", return_value=name), \
                mock.patch.object(koemaos_efi, "uuid_of", return_value=uuid):
            return koemaos_efi.partition_alive("/dev/nvme0n1p1", 2, own, gone)

    def test_a_partition_that_stays_is_a_system_that_stays(self):
        self.assertTrue(self.alive("nvme0n1p2"))

    def test_a_partition_the_plan_erases_or_that_is_not_there_is_not(self):
        # "Substituir sistema(s) Linux existente(s)": the EFI partition stays, the old /boot goes
        self.assertFalse(self.alive("nvme0n1p2", gone={"nvme0n1p2"}))
        self.assertFalse(self.alive(None))

    def test_the_new_boot_that_took_the_number_is_not_another_system(self):
        # at install time the old partition is already the new /boot: its image is the one being written
        self.assertFalse(self.alive("nvme0n1p2", own=BOOT_B, uuid=BOOT_B.upper()))
        self.assertTrue(self.alive("nvme0n1p4", own=BOOT_B, uuid=BOOT_A))

    def test_a_disk_that_can_not_be_read_keeps_the_folder(self):
        with mock.patch.object(koemaos_efi, "partition_name", side_effect=OSError):
            self.assertTrue(koemaos_efi.partition_alive("/dev/nvme0n1p1", 2))

    def test_an_unknown_efi_partition_keeps_the_folder(self):
        # findmnt gave nothing: no device, or one /sys does not know. Not knowing is not "gone"
        self.assertTrue(koemaos_efi.partition_alive("", 2))
        self.assertTrue(koemaos_efi.partition_alive("/dev/no-such-disk1", 2))
        self.assertTrue(koemaos_efi.partition_alive("/dev/no-such-disk1", 2, "", {"no-such-disk2"}))

    def test_a_number_that_is_not_on_a_disk_that_was_found_is_gone(self):
        with tempfile.TemporaryDirectory() as disk:
            for name, number in (("sdz1", 1), ("sdz2", 2)):
                os.makedirs(disk + "/" + name)
                with open(disk + "/%s/partition" % name, "w") as f:
                    f.write("%d\n" % number)
            with mock.patch.object(koemaos_efi.os.path, "realpath", return_value=disk + "/sdz1"):
                self.assertEqual(koemaos_efi.partition_name("/dev/sdz1", 2), "sdz2")
                self.assertTrue(koemaos_efi.partition_alive("/dev/sdz1", 2))
                self.assertFalse(koemaos_efi.partition_alive("/dev/sdz1", 3))
                self.assertFalse(koemaos_efi.partition_alive("/dev/sdz1", 2, "", {"sdz2"}))

    def test_without_the_device_of_the_efi_partition_the_install_keeps_a_live_folder(self):
        # findmnt answers "" (as it does when it can not tell): the folder of a KoemaOS that is there is not reused
        directory = esp_with({"koemaos": IMAGE_SAME_DISK})
        self.addCleanup(directory.cleanup)
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        with mock.patch.object(efi.util, "execWithCapture", return_value=""), \
                mock.patch.object(koemaos_efi.util, "execWithCapture", return_value=""), \
                mock.patch.object(efi, "join_paths", return_value=directory.name), \
                mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                  return_value="/nowhere"):
            self.assertEqual(loader._free_efi_dir(), ("koemaos-2", ["koemaos"]))

    def test_the_folder_of_a_system_without_a_separate_boot_is_freed_when_it_is_erased(self):
        directory = esp_with({"koemaos": IMAGE_NO_SEPARATE_BOOT})
        self.addCleanup(directory.cleanup)
        with mock.patch.object(koemaos_efi.util, "execWithCapture", return_value=""):
            self.assertEqual(koemaos_efi.choose(directory.name, None, relative=lambda number: number != 3),
                             ("koemaos", []))
            self.assertEqual(koemaos_efi.choose(directory.name, None, relative=lambda number: number == 3),
                             ("koemaos-2", ["koemaos"]))

    def test_choose_asks_about_the_partition_of_such_an_image(self):
        directory = esp_with({"koemaos": IMAGE_SAME_DISK})
        self.addCleanup(directory.cleanup)
        with mock.patch.object(koemaos_efi.util, "execWithCapture", return_value=""):
            self.assertEqual(koemaos_efi.choose(directory.name, None, relative=lambda number: number != 2),
                             ("koemaos", []))
            self.assertEqual(koemaos_efi.choose(directory.name, None, relative=lambda number: number == 2),
                             ("koemaos-2", ["koemaos"]))
            self.assertEqual(koemaos_efi.choose(directory.name, None), ("koemaos-2", ["koemaos"]))


class Reading(unittest.TestCase):
    def test_the_image_of_a_system_on_another_disk_names_its_boot_file_system(self):
        with tempfile.TemporaryDirectory() as d:
            with open(d + "/a", "wb") as f:
                f.write(IMAGE_OTHER_DISK)
            with open(d + "/b", "wb") as f:
                f.write(IMAGE_SAME_DISK)
            self.assertEqual(koemaos_efi.boot_uuid(d + "/a"), BOOT_A)
            self.assertEqual(koemaos_efi.boot_uuid(d + "/b"), "#2")
            with open(d + "/e", "wb") as f:  # no separate /boot: the root has the folder /boot/grub
                f.write(IMAGE_NO_SEPARATE_BOOT)
            self.assertEqual(koemaos_efi.boot_uuid(d + "/e"), "#3")
            with open(d + "/f", "wb") as f:  # a Btrfs root: the subvolume comes first
                f.write(b"MZ\x00\x00(,gpt4)/root00/boot/grub\x00")
            self.assertEqual(koemaos_efi.boot_uuid(d + "/f"), "#4")
            with open(d + "/d", "wb") as f:
                f.write(b"MZ\x00\x00nothing")
            self.assertEqual(koemaos_efi.boot_uuid(d + "/d"), "")
            self.assertIsNone(koemaos_efi.boot_uuid(d + "/c"))

    def test_only_the_koemaos_folders_of_the_partition_are_looked_at(self):
        directory = esp_with({"koemaos": IMAGE_OTHER_DISK, "koemaos-2": None, "Microsoft": b"x", "BOOT": b"y",
                              "koemaos-x": b"z", "koemaos-1": b"w"})
        self.addCleanup(directory.cleanup)
        self.assertEqual(koemaos_efi.read_folders(directory.name), {"koemaos": BOOT_A, "koemaos-2": None})
        self.assertEqual(koemaos_efi.read_folders(directory.name + "/none"), {})

    def test_the_firmware_entries_of_koemaos_that_point_at_a_partition_that_exists(self):
        listing = (
            "BootCurrent: 0002\nBootOrder: 0009,0002\n"
            "Boot0002* UEFI QEMU DVD-ROM\tPciRoot(0x0)/Pci(0x1,0x1)/Ata(1,0,0)\n"
            "Boot0009* koemaos\tHD(1,GPT,%s,0x800,0x12c000)/\\EFI\\koemaos\\grubx64.efi\n"
            "Boot000A* koemaos-2\tHD(1,GPT,2222,0x800,0x12c000)/\\EFI\\koemaos-2\\grubx64.efi\n"
            "Boot000B* Windows Boot Manager\tHD(1,GPT,3333,0x800,0x32000)/\\EFI\\Microsoft\\Boot\\bootmgfw.efi\n"
            % ESP_PARTUUID)
        found = koemaos_efi.read_entries(listing, lambda partuuid: partuuid != "2222")
        self.assertEqual(found, {"koemaos": ESP_PARTUUID})


class Install(unittest.TestCase):
    def install(self, efi_dir):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        loader._is_32bit_firmware = False
        loader.stage1_disk = mock.Mock(bus="NVMe")
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/grub.d")
            with mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run, \
                    mock.patch.object(koemaos_efi, "choose", return_value=(efi_dir, ["koemaos"])) as choose, \
                    mock.patch.object(efi.util, "execWithCapture", return_value=ESP_PARTUUID + "\n"), \
                    mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                      return_value=root):
                loader.install()
                with open(root + koemaos_efi.GRUB_SCRIPT) as script:
                    text = script.read()
                mode = os.stat(root + koemaos_efi.GRUB_SCRIPT).st_mode
        return run.call_args.args[1], choose, text, mode

    def test_grub_install_uses_the_free_id_for_the_folder_and_the_entry(self):
        args, choose, _text, _mode = self.install("koemaos-2")
        self.assertIn("--bootloader-id=koemaos-2", args)
        self.assertNotIn("--bootloader-id=koemaos", args)
        self.assertEqual(choose.call_args.args[1], ESP_PARTUUID)

    def test_the_second_pass_of_the_installer_keeps_the_first_choice(self):
        # the installer runs the boot loader install again after the initramfs: the folder just made is this system's
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        loader._is_32bit_firmware = False
        loader.stage1_disk = mock.Mock(bus="NVMe")
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(root + "/etc/grub.d")
            with mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run, \
                    mock.patch.object(koemaos_efi, "choose", return_value=("koemaos-2", ["koemaos"])) as choose, \
                    mock.patch.object(efi.util, "execWithCapture", return_value=ESP_PARTUUID + "\n"), \
                    mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                      return_value=root):
                loader.install()
                choose.return_value = ("koemaos-3", ["koemaos", "koemaos-2"])
                loader.install()
        self.assertEqual(choose.call_count, 1)
        self.assertEqual([c.args[1][2] for c in run.call_args_list if c.args[0] == "grub-install"],
                         ["--bootloader-id=koemaos-2"] * 2)

    def test_the_choice_knows_the_efi_partition_and_the_new_boot_for_the_images_that_name_a_partition(self):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        answers = iter([ESP_PARTUUID, "/dev/nvme0n1p1", BOOT_B])  # PARTUUID and device of the EFI partition, UUID of /boot
        with tempfile.TemporaryDirectory() as root, \
                mock.patch.object(efi.util, "execWithCapture", side_effect=lambda *a, **k: next(answers)), \
                mock.patch.object(koemaos_efi, "choose", return_value=("koemaos", [])) as choose, \
                mock.patch.object(koemaos_efi, "partition_alive", return_value=False) as alive, \
                mock.patch.object(type(conf.target), "system_root", new_callable=mock.PropertyMock,
                                  return_value=root):
            loader._free_efi_dir()
            self.assertFalse(choose.call_args.kwargs["relative"](2))
        alive.assert_called_once_with("/dev/nvme0n1p1", 2, BOOT_B)

    def test_the_first_koemaos_keeps_the_old_id(self):
        args, _choose, _text, _mode = self.install("koemaos")
        self.assertIn("--bootloader-id=koemaos", args)

    def test_the_menu_script_skips_this_system_and_is_executable(self):
        _args, _choose, text, mode = self.install("koemaos-2")
        self.assertIn('[ "$id" = "koemaos-2" ] && continue', text)
        self.assertTrue(mode & 0o111)

    def test_the_usb_install_chooses_no_id_and_runs_no_script(self):
        loader = efi.EFIGRUB.__new__(efi.EFIGRUB)
        loader._is_32bit_firmware = False
        loader.stage1_disk = mock.Mock(bus="USB")
        with mock.patch.object(efi.util, "execWithRedirect", return_value=0) as run, \
                mock.patch.object(koemaos_efi, "choose") as choose:
            loader.install()
        self.assertEqual(run.call_args.args[1], ["--target=x86_64-efi", "--efi-directory=/boot/efi",
                                                 "--bootloader-id=" + conf.bootloader.efi_dir, "--removable",
                                                 "--no-nvram"])
        choose.assert_not_called()

    def test_the_menu_script_lists_the_other_folders_that_have_an_image(self):
        directory = esp_with({"koemaos": IMAGE_SAME_DISK, "koemaos-2": IMAGE_SAME_DISK, "koemaos-3": None,
                              "Microsoft": b"x"})
        self.addCleanup(directory.cleanup)
        script = koemaos_efi.grub_script("koemaos-2").replace("/boot/efi", directory.name)
        out = subprocess.run(["sh", "-c", script], capture_output=True, text=True, check=True).stdout
        self.assertIn("menuentry 'Another KoemaOS (EFI/koemaos)'", out)
        self.assertIn("chainloader /EFI/koemaos/grubx64.efi", out)
        self.assertNotIn("EFI/koemaos-2", out)
        self.assertNotIn("EFI/koemaos-3", out)
        self.assertNotIn("Microsoft", out)


class Summary(unittest.TestCase):
    def test_the_text_says_the_other_koemaos_is_kept_and_where_the_new_one_goes(self):
        text = esp.other_koemaos_text(["koemaos"], "koemaos-2")
        self.assertIn("EFI/koemaos)", text)
        self.assertIn("kept", text)
        self.assertIn("EFI/koemaos-2", text)
        self.assertIn("Another KoemaOS", text)

    def test_the_text_about_the_efi_partition_of_another_disk_names_the_folder(self):
        self.assertIn("EFI/koemaos-2 is added", esp.other_esp_text("d", "p", "koemaos-2"))
        self.assertIn("EFI/koemaos is added", esp.other_esp_text("d", "p"))

    def test_the_entry_is_first_in_the_boot_order_unless_a_koemaos_stays(self):
        self.assertIn("first in the boot order", esp.other_esp_text("d", "p"))
        self.assertNotIn("first in the boot order", esp.other_esp_text("d", "p", "koemaos-2", first=False))
        self.assertIn("last in the boot order", esp.other_koemaos_text(["koemaos"], "koemaos-2"))

    def spoke(self):
        spoke = StorageSpoke.__new__(StorageSpoke)
        spoke._device_tree = mock.Mock()
        spoke._selected_disks = ["nvme1n1"]
        return spoke

    def test_what_the_plan_erases_does_not_hold_a_folder(self):
        spoke = self.spoke()
        actions = [("destroy", "format", "nvme1n1p1"), ("destroy", "device", "nvme1n1p1"),
                   ("create", "device", "nvme1n1p1"), ("destroy", "device", "nvme1n1p2")]
        uuids = {"/dev/nvme1n1p1": BOOT_B, "/dev/nvme1n1p2": ""}
        with mock.patch("os.path.exists", return_value=True), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.usb_disks", return_value=[]), \
                mock.patch.object(koemaos_efi, "mounted") as mounted, \
                mock.patch.object(koemaos_efi, "uuid_of", side_effect=uuids.get), \
                mock.patch.object(koemaos_efi, "partuuid_of", return_value=ESP_PARTUUID), \
                mock.patch.object(koemaos_efi, "choose", return_value=("koemaos", [])) as choose:
            self.assertEqual(spoke._koemaos_efi("nvme0n1p1", actions), ("koemaos", []))
        self.assertEqual(choose.call_args.args[2], [BOOT_B])
        self.assertEqual(choose.call_args.args[3], [ESP_PARTUUID, ESP_PARTUUID])  # p1 and p2
        with mock.patch.object(koemaos_efi, "partition_alive", return_value=False) as alive:
            self.assertFalse(choose.call_args.kwargs["relative"](2))
        alive.assert_called_once_with("/dev/nvme0n1p1", 2, "", {"nvme1n1p1", "nvme1n1p2"})
        mounted.assert_called_once_with("/dev/nvme0n1p1")

    def stranded(self, folders, gone=(), erased=("nvme0n1p1",), usb=(), efi=True, fstype="vfat"):
        spoke = self.spoke()
        directory = esp_with(folders)
        self.addCleanup(directory.cleanup)
        real_listdir = os.listdir
        actions = [("destroy", "format", n) for n in erased]
        uuids = {"/dev/" + n: u for n, u in zip(erased, gone)}
        with mock.patch("os.path.exists", return_value=efi), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.usb_disks", return_value=list(usb)), \
                mock.patch.object(koemaos_efi, "mounted") as mounted, \
                mock.patch.object(koemaos_efi, "uuid_of", side_effect=lambda d: uuids.get(d, "")), \
                mock.patch.object(koemaos_efi, "partuuid_of", return_value=""), \
                mock.patch.object(koemaos_efi, "fstype_of", return_value=fstype), \
                mock.patch.object(koemaos_efi, "partition_name", side_effect=OSError), \
                mock.patch.object(koemaos_efi.os, "listdir",
                                  side_effect=lambda p: [BOOT_A.upper()] if p == "/dev/disk/by-uuid" else real_listdir(p)):
            mounted.return_value.__enter__.return_value = directory.name
            return spoke._stranded_koemaos({"nvme0n1p1": "the EFI partition"}, actions), mounted

    def test_erasing_the_efi_partition_of_a_koemaos_that_stays_is_said(self):
        found, mounted = self.stranded({"koemaos": IMAGE_OTHER_DISK, "koemaos-2": IMAGE_NO_SEPARATE_BOOT})
        # koemaos-2 names a partition of the EFI partition's disk, which /sys does not tell: not known to be gone
        self.assertEqual(found, [("the EFI partition", ["koemaos", "koemaos-2"])])
        mounted.assert_called_once_with("/dev/nvme0n1p1")

    def test_a_koemaos_the_plan_erases_too_is_not_said(self):
        # the whole disk goes: the /boot the image names is erased with it
        self.assertEqual(self.stranded({"koemaos": IMAGE_OTHER_DISK}, gone=[BOOT_A])[0], [])
        self.assertEqual(self.stranded({"koemaos": IMAGE_OTHER_DISK, "koemaos-2": b"MZ\x00nothing", "koemaos-3": None})[0],
                         [("the EFI partition", ["koemaos"])])
        self.assertEqual(self.stranded({"koemaos": b"MZ\x00nothing", "koemaos-3": None})[0], [])

    def test_the_image_of_the_same_disk_counts_only_while_its_partition_stays(self):
        with mock.patch.object(koemaos_efi, "partition_alive", return_value=False) as alive:
            self.assertEqual(self.stranded({"koemaos": IMAGE_SAME_DISK})[0], [])
        alive.assert_called_once_with("/dev/nvme0n1p1", 2, "", {"nvme0n1p1"})

    def test_only_a_vfat_partition_is_mounted_to_look(self):
        # a mount of an ext4 or a Btrfs would make the kernel print to the console, over the installer
        found, mounted = self.stranded({"koemaos": IMAGE_OTHER_DISK}, fstype="ext4")
        self.assertEqual(found, [])
        mounted.assert_not_called()

    def test_a_usb_target_or_a_bios_computer_mounts_nothing_to_warn(self):
        for kwargs in ({"usb": ["sda"]}, {"efi": False}):
            found, mounted = self.stranded({"koemaos": IMAGE_OTHER_DISK}, **kwargs)
            self.assertEqual(found, [])
            mounted.assert_not_called()

    def test_a_partition_that_can_not_be_mounted_says_nothing(self):
        spoke = self.spoke()
        with mock.patch("os.path.exists", return_value=True), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.usb_disks", return_value=[]), \
                mock.patch.object(koemaos_efi, "uuid_of", return_value=""), \
                mock.patch.object(koemaos_efi, "partuuid_of", return_value=""), \
                mock.patch.object(koemaos_efi, "fstype_of", return_value="vfat"), \
                mock.patch.object(koemaos_efi, "mounted", side_effect=subprocess.CalledProcessError(32, "mount")):
            self.assertEqual(spoke._stranded_koemaos({"nvme0n1p1": "x"}, [("destroy", "format", "nvme0n1p1")]), [])

    def test_the_text_names_the_folders_and_says_the_system_will_not_start(self):
        text = esp.stranded_koemaos_text("nvme0n1p1 (100 MiB)", ["koemaos", "koemaos-2"])
        self.assertIn("nvme0n1p1 (100 MiB)", text)
        self.assertIn("EFI/koemaos, EFI/koemaos-2", text)
        self.assertIn("will no longer start", text)
        self.assertNotIn("\n", text)
        os.environ["LANGUAGE"] = "pt_BR"
        self.addCleanup(os.environ.pop, "LANGUAGE", None)
        self.assertIn("deixará de ligar", esp.stranded_koemaos_text("p", ["koemaos"]))

    def test_a_usb_target_says_nothing(self):
        spoke = self.spoke()
        with mock.patch("os.path.exists", return_value=True), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.usb_disks", return_value=["sda"]):
            self.assertEqual(spoke._koemaos_efi("nvme0n1p1", []), ("koemaos", []))

    def test_an_efi_partition_that_can_not_be_mounted_gives_the_old_id(self):
        spoke = self.spoke()
        with mock.patch("os.path.exists", return_value=True), \
                mock.patch("pyanaconda.ui.tui.spokes.storage.usb_disks", return_value=[]), \
                mock.patch.object(koemaos_efi, "mounted",
                                  side_effect=subprocess.CalledProcessError(32, "mount")):
            self.assertEqual(spoke._koemaos_efi("nvme0n1p1", []), ("koemaos", []))


if __name__ == "__main__":
    unittest.main()
