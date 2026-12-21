# SPDX-License-Identifier: GPL-3.0-only
"""XMS.KMD, our extended memory module, against MS-DOS 5's HIMEM.SYS on the
same machine. XMSTEST.COM (tests/progs/xmstest.asm) calls each function and
prints what it returns."""
import concurrent.futures, pathlib, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from test_umb import B, HAVE, config_disk, run
from vm import XT, XT_BIN

XMS = "MODULE=A:\\XMS.KMD\n"
TOOLS = [B / "xms.kmd", B / "xmstest.com", B / "mem.com", B / "loadmod.com"]


@unittest.skipUnless(HAVE, "no MS-DOS 5 with HIMEM.SYS")
class Xms(unittest.TestCase):
    def same(self, more):
        with concurrent.futures.ThreadPoolExecutor(2) as both:
            want = both.submit(run, "ms", "DEVICE=B:\\HIMEM.SYS\n" + more, ["a:xmstest"], (), [B / "xmstest.com"])
            got = both.submit(run, "ours", XMS + more, ["a:xmstest"], TOOLS)
            want, got = want.result()[0].splitlines(), got.result()[0].splitlines()
        self.assertEqual(len(got), 16, got)
        for w, g in zip(want, got):
            if g.startswith("move "):
                self.assertEqual(w, "move 0001 0001 y 0001 0001 y n 0001 0001 n")
                self.assertEqual(g, "move 0001 0001 y 0001 0001 y y 0001 0001 y")
            else:
                self.assertEqual(g, w)

    def test_same(self):
        """Every function as HIMEM answers it, the errors too, A20's odd
        count as well. But a move up onto itself works, as the specification
        wants; HIMEM's does not."""
        self.same("")

    def test_same_high(self):
        """The same with DOS=HIGH, where its functions are in the HMA too."""
        self.same("DOS=HIGH\n")

    def test_high(self):
        """DOS=HIGH with it, as with HIMEM: its functions behind DOS in the
        HMA, 512 bytes left below. It cannot go while it is there."""
        got = run("ours", XMS + "DOS=HIGH\n", ["a:mem", "a:loadmod /u xms", "a:loadmod"], TOOLS)
        self.assertTrue(got[0].endswith("\n  2949120  of it free (XMS), 2880 KB\n"
                                        "  DOS is in the high memory area"), got[0])
        self.assertIn("free, 623 KB\n", got[0])
        self.assertEqual(got[1], "XMS is in use")
        self.assertRegex(got[2], r"\nXMS       [0-9A-F]{4}    512$")

    def test_loadmod(self):
        """Loaded and unloaded again at the prompt; one XMS only."""
        got = run("ours", "DEVICE=B:\\HIMEM.SYS\nMODULE=A:\\XMS.KMD\n",
                  ["a:loadmod a:xms", "a:loadmod"], TOOLS)
        self.assertEqual(got, ["XMS is there already", "No modules loaded"])
        got = run("ours", "FILES=20\n", ["a:loadmod a:xms", "a:xmstest", "a:loadmod /u xms",
                                        "a:loadmod /u xms", "a:mem"], TOOLS)
        self.assertEqual(got[0], "XMS loaded")
        self.assertTrue(got[1].startswith("80 0001\nhma 0001 0001 0000 93\n"), got[1])
        self.assertEqual(got[2:4], ["XMS unloaded", "Not loaded: XMS"])
        self.assertNotIn("XMS", got[4])

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt(self):
        with tempfile.TemporaryDirectory() as tmp:
            img = config_disk(tmp, XMS, "@echo off\necho END\n", ["xms.kmd"])
            with XT(str(img), "720k") as vm:
                screen = vm.wait_for("END\n")
        self.assertIn("CONFIG.SYS line 1: XMS needs a 286\n", screen)


if __name__ == "__main__":
    unittest.main()
