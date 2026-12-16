# SPDX-License-Identifier: GPL-3.0-only
import pathlib, subprocess, sys, tempfile, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "tests")]
from mkimage import build
from vm import VM
B = ROOT / "build"

class Boot(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.img = pathlib.Path(t.name) / "disk.img"

    def boot(self, fmt, files, expect, fragment=False):
        vol = build(self.img, fmt, B / "boot.bin", B / "mbr.bin", files, fragment)
        if fragment:    # make sure the test really tests something
            out = subprocess.run(["mshowfat", "-i", vol, "::LIONSDOS.SYS"],
                                 check=True, capture_output=True, text=True).stdout
            self.assertGreater(out.count("<"), 5, out)
        with VM(self.img, fmt == "hd") as vm:
            return vm.wait_for(expect)

    def test_payload(self):
        for fmt in "360", "720", "1200", "1440", "hd":
            for fragment in False, True:
                with self.subTest(fmt=fmt, fragment=fragment):
                    self.boot(fmt, [(B / "bootpay.bin", "LIONSDOS.SYS")],
                              "PAYLOAD OK " + ("HD" if fmt == "hd" else "FD"), fragment)

    def test_missing(self):
        for fmt in "1440", "hd":
            with self.subTest(fmt=fmt):
                self.boot(fmt, [], "No LIONSDOSSYS")

    def test_kernel(self):
        self.boot("1440", [(B / "lionsdos.sys", "LIONSDOS.SYS")], "KB conventional memory")

if __name__ == "__main__":
    unittest.main()
