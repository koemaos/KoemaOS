# The live system's clock is not set again from the hardware clock when that one is in UTC: hwclock waits for a
# clock tick (up to 10 s on some machines) and the installer's page waits for it (GPL-3.0-or-later).
import unittest
from unittest import mock

from pyanaconda import timezone


class SystemClock(unittest.TestCase):
    def run_time_initialize(self, windows):
        proxy = mock.Mock(IsUTC=False)  # not decided yet: the installer looks for Windows
        storage = mock.Mock()
        storage.get_proxy.return_value.DetectWindows.return_value = windows
        with mock.patch.object(timezone, "execWithRedirect") as run, \
                mock.patch.object(timezone, "_enforce_buildstamp_clock_floor") as floor, \
                mock.patch.object(timezone.thread_manager, "wait"), \
                mock.patch.object(timezone, "STORAGE", storage):
            timezone.time_initialize(proxy)
        return proxy, run, floor

    def test_a_clock_in_utc_is_not_waited_for(self):
        proxy, run, floor = self.run_time_initialize(windows=False)
        self.assertTrue(proxy.IsUTC)
        run.assert_not_called()
        floor.assert_called_once()  # the floor of the build date stays

    def test_a_clock_in_local_time_is_still_read(self):
        proxy, run, floor = self.run_time_initialize(windows=True)
        self.assertFalse(proxy.IsUTC)
        run.assert_called_once_with("hwclock", ["--hctosys", "--localtime"])
        floor.assert_called_once()


if __name__ == "__main__":
    unittest.main()
