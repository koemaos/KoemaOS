# Test of the task that cleans the copy of the archiso root (GPL-3.0-or-later), on a temp dir root.
import os
import tempfile
import unittest
from unittest import mock

from pyanaconda.modules.common.errors.installation import PayloadInstallationError
from pyanaconda.modules.payloads.payload.live_os import archiso_cleanup as ac


def put(root, path, text=""):
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


def make_root(root):
    put(root, "etc/mkinitcpio.conf.d/archiso.conf", "HOOKS=(archiso)")
    put(root, "etc/sudoers.d/05-liveuser", "liveuser ALL=(ALL) NOPASSWD: ALL")
    put(root, "etc/systemd/system/getty@tty1.service.d/autologin.conf", "x")
    put(root, "etc/systemd/system/pacman-init.service", "x")
    put(root, "etc/ssh/sshd_config.d/10-archiso.conf", "PermitRootLogin yes")
    put(root, "etc/motd", "live")
    put(root, "usr/share/applications/koemaos-instalar.desktop", "[Desktop Entry]")
    put(root, "usr/local/bin/koemaos-instalar", "#!/bin/sh")
    put(root, "usr/bin/foot", "x")
    put(root, "usr/share/applications/foot.desktop", "[Desktop Entry]")
    put(root, "root/.zlogin", "x")
    put(root, "etc/passwd", "root:x:0:0::/root:/bin/bash\nliveuser:x:1000:1000::/home/liveuser:/bin/zsh\n")
    put(root, "etc/greetd/koemaos.toml",
        '[terminal]\nvt = 1\n\n[initial_session]\ncommand = "koema"\nuser = "liveuser"\n\n'
        '[default_session]\ncommand = "gtkgreet"\n')
    put(root, "etc/pacman.conf", "[options]\nHoldPkg = pacman\n\n[core]\nInclude = /etc/pacman.d/mirrorlist\n")
    put(root, "etc/pacman.d/mirrorlist", "# Server = https://example/$repo\n")
    wants = root + "/etc/systemd/system/multi-user.target.wants"
    os.makedirs(wants)
    # a link to a unit the task removes (dangling afterwards), a mask, and one to a unit that stays
    os.symlink("/etc/systemd/system/pacman-init.service", wants + "/pacman-init.service")
    os.symlink("/dev/null", wants + "/masked.service")
    put(root, "usr/lib/systemd/system/sshd.service", "x")
    put(root, "usr/lib/systemd/system/greetd.service", "x")
    put(root, "usr/lib/systemd/system/multi-user.target", "x")
    put(root, "etc/systemd/system-preset/70-live.preset", "enable pacman-init.service")
    os.symlink("/usr/lib/systemd/system/multi-user.target", root + "/etc/systemd/system/default.target")
    os.symlink("/usr/lib/systemd/system/sshd.service", wants + "/sshd.service")


class CleanLiveRoot(unittest.TestCase):
    def run_task(self, root, rc=0):
        with mock.patch.object(ac, "execWithRedirect", return_value=rc) as run:
            ac.CleanLiveRootTask(root).run()
        return run

    def test_live_leftovers_go_and_the_rest_stays(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            self.run_task(root)
            for gone in ("etc/mkinitcpio.conf.d/archiso.conf", "etc/sudoers.d/05-liveuser",
                         "etc/systemd/system/getty@tty1.service.d", "etc/ssh/sshd_config.d/10-archiso.conf",
                         "etc/motd", "root/.zlogin", "usr/share/applications/koemaos-instalar.desktop",
                         "usr/local/bin/koemaos-instalar"):
                self.assertFalse(os.path.lexists(os.path.join(root, gone)), gone)
            wants = root + "/etc/systemd/system/multi-user.target.wants"
            self.assertFalse(os.path.lexists(wants + "/pacman-init.service"))
            self.assertTrue(os.path.islink(wants + "/masked.service"))
            self.assertTrue(os.path.islink(wants + "/sshd.service"))

    def test_greetd_loses_the_autologin_only(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            self.run_task(root)
            with open(root + "/etc/greetd/koemaos.toml") as f:
                text = f.read()
            self.assertNotIn("initial_session", text)
            self.assertNotIn("liveuser", text)
            self.assertIn("[terminal]", text)
            self.assertIn("[default_session]", text)

    def test_pacman_gets_the_koema_repo_before_core_and_a_mirror(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            self.run_task(root)
            with open(root + "/etc/pacman.conf") as f:
                text = f.read()
            self.assertLess(text.index("[koemaos]"), text.index("[core]"))
            self.assertIn("SigLevel = Required", text)
            with open(root + "/etc/pacman.d/mirrorlist") as f:
                self.assertTrue(any(line.startswith("Server") for line in f))

    def test_second_run_does_not_repeat_the_repo(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            self.run_task(root)
            self.run_task(root)
            with open(root + "/etc/pacman.conf") as f:
                self.assertEqual(f.read().count("[koemaos]"), 1)

    def test_commands_run_inside_the_target(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            run = self.run_task(root)
            calls = [(c.args[0], c.args[1]) for c in run.call_args_list]
            self.assertIn(("userdel", ["-r", "-f", "liveuser"]), calls)
            self.assertNotIn("pacman", [c[0] for c in calls])
            self.assertIn(("pacman-key", ["--init"]), calls)
            self.assertIn(("pacman-key", ["--populate", "archlinux", "koemaos"]), calls)
            self.assertTrue(all(c.kwargs["root"] == root for c in run.call_args_list
                                if c.args[0] != "systemctl"))

    def test_presets_run_on_the_target_and_the_login_screen_is_the_default_target(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            run = self.run_task(root)
            calls = [(c.args[0], c.args[1]) for c in run.call_args_list]
            self.assertIn(("systemctl", ["--root", root, "preset-all"]), calls)
            self.assertIn(("systemctl", ["--root", root, "--global", "preset-all"]), calls)
            self.assertFalse(os.path.lexists(root + "/etc/systemd/system-preset/70-live.preset"))
            self.assertEqual(os.readlink(root + "/etc/systemd/system/default.target"),
                             "/usr/lib/systemd/system/graphical.target")

    def test_without_greetd_the_default_target_stays(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            os.unlink(root + "/usr/lib/systemd/system/greetd.service")
            self.run_task(root)
            self.assertEqual(os.readlink(root + "/etc/systemd/system/default.target"),
                             "/usr/lib/systemd/system/multi-user.target")

    def test_a_failed_preset_stops_the_install(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            with mock.patch.object(ac, "execWithRedirect",
                                   side_effect=lambda cmd, *a, **k: 1 if cmd == "systemctl" else 0):
                with self.assertRaises(PayloadInstallationError):
                    ac.CleanLiveRootTask(root).run()

    def test_the_terminal_stays_and_only_the_installer_shortcut_goes(self):
        # Foot is one of the system's applications now (koemaos-aplicativos)
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            self.run_task(root)
            for kept in ("usr/bin/foot", "usr/share/applications/foot.desktop"):
                self.assertTrue(os.path.exists(os.path.join(root, kept)), kept)
            for gone in ("usr/share/applications/koemaos-instalar.desktop", "usr/local/bin/koemaos-instalar"):
                self.assertFalse(os.path.lexists(os.path.join(root, gone)), gone)

    def test_a_failed_userdel_stops_the_install(self):
        with tempfile.TemporaryDirectory() as root:
            make_root(root)
            with self.assertRaises(PayloadInstallationError):
                self.run_task(root, rc=8)


if __name__ == "__main__":
    unittest.main()
