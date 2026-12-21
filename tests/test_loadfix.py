# SPDX-License-Identifier: GPL-3.0-only
"""LOADFIX, compared with MS-DOS 5's: the same commands give the same screen.
Then where the program lands: above 64 KB, and the memory below is free
again afterwards. Ours passes the program's errorlevel on (MS-DOS 5's
COMMAND /C does not)."""
import pathlib, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

B = reference.B


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    f = path.with_name("x")
    f.write_bytes(b"echo batch %1\r\n")
    mt("mcopy", str(path), f, "::X.BAT")


COMMANDS = ["loadfix", "if errorlevel 1 echo EL", "loadfix nothere", "loadfix x.bat one",
            "loadfix   t   args  here", "loadfix t a,b;c", "loadfix /x t", "loadfix echo hi",
            "loadfix t /E0", "if errorlevel 1 echo EL", "loadfix t " + "a" * 112]


class Loadfix(unittest.TestCase):
    @unittest.skipUnless(MSDOS5.exists() and (reference.MSTOOLS / "LOADFIX.COM").exists(),
                         "no MS-DOS 5 LOADFIX")
    def test_same(self):
        with tempfile.TemporaryDirectory() as tmp:
            t = pathlib.Path(tmp) / "T.COM"
            shutil.copyfile(B / "t.com", t)
            reference.compare(self, disk, COMMANDS, [reference.MSTOOLS / "LOADFIX.COM", t],
                              ["loadfix", t])

    def test_above(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = reference.lionsdos(tmp, ["loadfix", "t"])
            work = tmp / "work.img"
            disk(work)
            out = reference.run(boot, work, [
                "t /A", "loadfix t /A", "t /A", "loadfix loadfix t /A", "loadfix t /E3",
                "if errorlevel 3 echo EL3", "loadfix /?"])
        low, high, again, twice = (int(o, 16) for o in out[:4])
        self.assertLess(low, 0x1000)                # where programs go
        self.assertGreaterEqual(high, 0x1000)       # with LOADFIX: above 64 KB
        self.assertEqual(again, low)                # and that memory is back
        self.assertGreaterEqual(twice, 0x1000)
        self.assertEqual(out[5], "EL3")
        self.assertIn("LOADFIX [drive:][path]program", out[6])


if __name__ == "__main__":
    unittest.main()
