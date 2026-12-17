# Tests of the step that runs koema-hw in the target and of what keeps NVIDIA's package files off
# the disk (GPL-3.0-or-later). A stand-in for the command runner records the calls: no koema-hw,
# mount or pacman is run, and a temp dir stands for the target.
import os
import tempfile
import unittest
from unittest import mock

from pyanaconda.core.util import execWithCapture
from pyanaconda.modules.payloads.payload.live_image import installation as live_install
from pyanaconda.modules.storage.bootloader import bootloader as bl
from pyanaconda.modules.storage.bootloader import installation as bl_install
from pyanaconda.modules.storage.bootloader import koema_hw as kh


class Runner:
    """execWithRedirect in place: records each call, answers with a return code per command."""

    def __init__(self, codes=None, raises=None):
        self.calls = []
        self._codes = codes or {}
        self._raises = raises or {}

    def __call__(self, command, args, **kwargs):
        self.calls.append((command, list(args), kwargs.get("root", "/")))
        if command in self._raises:
            raise self._raises[command]
        return self._codes.get(command, 0)

    def commands(self):
        return [call[0] for call in self.calls]


class InstallDrivers(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = self._tmp.name
        os.makedirs(self.root + "/usr/bin")
        with open(self.root + "/usr/bin/koema-hw", "w") as f:
            f.write("x")
        self.folder = tempfile.mkdtemp(dir=self.root)  # the live's folder of package files
        patcher = mock.patch.object(kh, "LIVE_PACKAGES", self.folder)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self._tmp.cleanup)

    def run_task(self, runner):
        with mock.patch.object(kh, "execWithRedirect", runner):
            kh.InstallDriversTask(self.root).run()

    def test_koema_hw_runs_in_the_target_with_the_folder_bound_there(self):
        runner = Runner()
        self.run_task(runner)
        self.assertEqual(runner.calls, [
            ("mount", ["--bind", "-o", "ro", self.folder, self.root + kh.TARGET_PACKAGES], "/"),
            ("koema-hw", ["instalar", "--pacotes", kh.TARGET_PACKAGES], self.root),
            ("umount", [self.root + kh.TARGET_PACKAGES], "/"),
        ])

    def test_nothing_of_it_stays_in_the_target(self):
        self.run_task(Runner())
        self.assertFalse(os.path.exists(self.root + kh.TARGET_PACKAGES))

    def test_a_failure_of_koema_hw_does_not_stop_the_installation(self):
        for runner in (Runner(codes={"koema-hw": 1}), Runner(raises={"koema-hw": OSError("no")})):
            os.makedirs(self.root + kh.TARGET_PACKAGES, exist_ok=True)
            self.run_task(runner)
            self.assertIn("umount", runner.commands())

    def test_without_the_folder_it_runs_with_no_packages_and_binds_nothing(self):
        with mock.patch.object(kh, "LIVE_PACKAGES", self.root + "/nothing"):
            runner = Runner()
            self.run_task(runner)
        self.assertEqual(runner.calls, [("koema-hw", ["instalar"], self.root)])

    def test_a_bind_that_fails_runs_koema_hw_from_the_repositories(self):
        runner = Runner(codes={"mount": 32})
        self.run_task(runner)
        self.assertEqual(runner.commands(), ["mount", "koema-hw"])
        self.assertEqual(runner.calls[1][1], ["instalar"])
        self.assertFalse(os.path.exists(self.root + kh.TARGET_PACKAGES))

    def test_an_error_while_binding_does_not_stop_the_installation(self):
        runner = Runner()
        with mock.patch("os.makedirs", side_effect=OSError("read-only")):
            self.run_task(runner)
        self.assertEqual(runner.calls, [])

    def test_a_target_without_koema_hw_is_left_alone(self):
        os.unlink(self.root + "/usr/bin/koema-hw")
        runner = Runner()
        self.run_task(runner)
        self.assertEqual(runner.calls, [])

    def test_a_bind_that_will_not_unmount_is_forced(self):
        runner = Runner(codes={"umount": 1})
        self.run_task(runner)
        self.assertIn(("umount", ["-l", self.root + kh.TARGET_PACKAGES], "/"), runner.calls)

    def test_the_environment_of_the_installer_reaches_what_it_runs(self):
        # koema-hw reads KOEMA_HW_SYS, KOEMA_HW_IDS and KOEMA_HW_MODULES: the helper that runs it
        # must hand its own environment on
        with mock.patch.dict(os.environ, {name: "/run/" + name for name in kh.ENVIRONMENT}):
            seen = execWithCapture("sh", ["-c", "echo $KOEMA_HW_SYS $KOEMA_HW_IDS $KOEMA_HW_MODULES"])
        self.assertEqual(seen.split(), ["/run/" + name for name in kh.ENVIRONMENT])


class Order(unittest.TestCase):
    def test_the_drivers_come_after_the_bootloader_is_installed_again_for_btrfs(self):
        # that step makes a new GRUB environment: the mark koema-hw leaves for the first boot must come after it
        module = mock.Mock()
        tasks = bl.BootloaderModule.generate_initramfs_with_tasks(module, "LIVE_OS", ["6.12.1-arch1-1"])
        kinds = [type(task) for task in tasks]
        self.assertEqual(
            kinds,
            [bl_install.RecreateInitrdsTask, bl_install.FixBTRFSBootloaderTask, kh.InstallDriversTask],
        )


class CopyOfTheLiveRoot(unittest.TestCase):
    def test_the_copy_leaves_nvidia_package_files_out(self):
        task = live_install.InstallFromImageTask("/target", "/run/archiso/airootfs")
        with mock.patch.object(live_install, "execReadlines", return_value=[]) as rsync, \
                mock.patch("os.sync"), mock.patch.object(task, "report_progress"):
            task.run()
        args = rsync.call_args_list[0].args[1]
        self.assertIn("/usr/share/koemaos/pacotes-nvidia/", args)
        self.assertEqual(args[args.index("/usr/share/koemaos/pacotes-nvidia/") - 1], "--exclude")


if __name__ == "__main__":
    unittest.main()
