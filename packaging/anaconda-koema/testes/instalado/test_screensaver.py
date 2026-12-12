# The installer goes on without inhibiting the screensaver when there is no session bus (GPL-3.0-or-later).
import unittest
from unittest import mock

from gi.repository import GLib

from pyanaconda import screensaver


class NoSessionBus(unittest.TestCase):
    def test_dbus_launch_failure_is_logged_and_ignored(self):
        error = GLib.Error("Error spawning command line dbus-launch --autolaunch=x")
        with mock.patch.object(screensaver, "SessionMessageBus", side_effect=error):
            screensaver.inhibit_screensaver()
        self.assertIsNone(screensaver.session_proxy)
        screensaver.uninhibit_screensaver()  # nothing to undo


if __name__ == "__main__":
    unittest.main()
