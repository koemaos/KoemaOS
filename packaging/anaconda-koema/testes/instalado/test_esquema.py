# Test of the automatic partitioning scheme numbers (GPL-3.0-or-later). The Web UI sends the scheme as
# a number over D-Bus (anaconda-webui 90, src/apis/storage_partitioning.js: PLAIN 0, BTRFS 1, LVM 2,
# LVM_THINP 3, STRATIS 4); if ours differ, "Btrfs" on the page installs LVM. These are NOT pykickstart's.
import unittest

from pyanaconda.core import kickstart_koema as k
from pyanaconda.core.configuration.anaconda import AnacondaConfiguration


class Scheme(unittest.TestCase):
    def test_the_numbers_are_the_ones_the_web_ui_sends(self):
        self.assertEqual(
            (k.AUTOPART_TYPE_PLAIN, k.AUTOPART_TYPE_BTRFS, k.AUTOPART_TYPE_LVM,
             k.AUTOPART_TYPE_LVM_THINP, k.AUTOPART_TYPE_STRATIS),
            (0, 1, 2, 3, 4))

    def test_the_profile_default_is_btrfs_by_name(self):
        conf = AnacondaConfiguration.from_defaults()
        conf.read("/etc/anaconda/profile.d/koema.conf")
        conf.validate()
        self.assertEqual(conf.storage.default_scheme, k.AUTOPART_TYPE_BTRFS)
        self.assertEqual(conf.storage.default_scheme, 1)
