# SPDX-License-Identifier: GPL-3.0-only
import pathlib, subprocess, sys, tempfile, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "tests")]
from mkimage import build
from vm import VM, XT, XT_BIN, keynames
B = ROOT / "build"

XT_DRIVES = {"360": "360k", "720": "720k"}

class Boot(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.img = pathlib.Path(t.name) / "disk.img"

    def boot(self, fmt, files, expect, fragment=False, xt=False):
        vol = build(self.img, fmt, B / "boot.bin", B / "mbr.bin", files, fragment)
        if fragment:    # make sure the test really tests something
            out = subprocess.run(["mshowfat", "-i", vol, "::LIONSDOS.SYS"],
                                 check=True, capture_output=True, text=True).stdout
            self.assertGreater(out.count("<"), 5, out)
        with XT(self.img, XT_DRIVES[fmt]) if xt else VM(self.img, fmt == "hd") as vm:
            return vm.wait_for(expect)

    def test_dist(self):
        """The distribution disks start, and their tools run: MEM, and CHKDSK on
        the disk itself."""
        from mkdist import make
        with tempfile.TemporaryDirectory() as out:
            for disk in make(out):
                fmt = disk.stem.rsplit("-", 1)[1][:-1]
                for xt in (False, True) if fmt in XT_DRIVES else (False,):
                    with self.subTest(fmt=fmt, xt=xt):
                        with XT(disk, XT_DRIVES[fmt]) if xt else VM(disk) as vm:
                            vm.wait_for("A:\\>")
                            vm.type(keynames("mem\n"))
                            vm.wait_for("largest program")
                            vm.type(keynames("cls\nchkdsk\n"))
                            screen = vm.wait_for("available allocation units", 120)
                            self.assertNotIn("Errors", screen)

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
        self.boot("1440", [(B / "lionsdos.sys", "LIONSDOS.SYS")], "missing A:\\COMMAND.COM")

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt(self):
        for fmt in XT_DRIVES:
            for fragment in False, True:
                with self.subTest(fmt=fmt, fragment=fragment):
                    self.boot(fmt, [(B / "bootpay.bin", "LIONSDOS.SYS")],
                              "PAYLOAD OK FD", fragment, xt=True)
        self.boot("360", [(B / "lionsdos.sys", "LIONSDOS.SYS")],
                  "missing A:\\COMMAND.COM", xt=True)

if __name__ == "__main__":
    unittest.main()
