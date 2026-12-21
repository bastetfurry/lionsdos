# SPDX-License-Identifier: GPL-3.0-only
"""Kernel modules and LOADMOD, a LionsDOS extension (MODULES.md). The test
module KMDTEST (tests/progs/kmdtest.asm) is a device KMDDEV that gives back
what was written to it, or with /C the console, in capitals. MS-DOS 5 has
no modules: LOADMOD says so there."""
import pathlib, re, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

B = reference.B


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "::")
    f = path.with_name("a.txt")
    f.write_bytes(b"from a file\r\n")
    mt("mcopy", str(path), f, "::A.TXT")


def used(mem):
    """MEM /V: the bytes in use, and the blocks other than free ones."""
    return (re.search(r"(\d+)  in use", mem).group(1),
            [l for l in mem.splitlines() if l.strip() and "free" not in l])


class Modules(unittest.TestCase):
    def run_ours(self, commands, tools=("loadmod", "mem")):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            kmd = tmp / "KMDTEST.KMD"
            shutil.copyfile(B / "kmdtest.kmd", kmd)
            return reference.run(reference.lionsdos(tmp, list(tools) + [kmd]), work, commands)

    def test_device(self):
        out = self.run_ours(["loadmod", "loadmod a:kmdtest", "loadmod a:kmdtest", "loadmod",
                             "echo hello there>kmddev", "type kmddev", "type kmddev",
                             "loadmod /u kmdtest < kmddev", "loadmod",
                             "loadmod /u kmdtest", "loadmod /u kmdtest", "loadmod",
                             "echo x>kmddev", "dir /b"])
        self.assertEqual(out[:4], ["No modules loaded", "KMDTEST loaded",
                                   "Already loaded: KMDTEST",
                                   "Module    Segment   Bytes\n" + out[3].splitlines()[1]])
        self.assertRegex(out[3], r"\nKMDTEST   [0-9A-F]{4}    432$")
        self.assertEqual(out[5:8], ["hello there", "", "KMDTEST is in use"])
        self.assertEqual(out[8], out[3])
        self.assertEqual(out[9:12], ["KMDTEST unloaded", "Not loaded: KMDTEST",
                                     "No modules loaded"])
        self.assertEqual(out[13], "A.TXT\nKMDDEV")       # a file again

    def test_console(self):
        """With /C the module is the console, for COMMAND's handles too; the
        kernel's comes back when it goes."""
        out = self.run_ours(["loadmod a:kmdtest /c", "echo hello", "type a.txt",
                             "loadmod /u kmdtest", "echo hello"])
        self.assertEqual(out, ["KMDTEST LOADED", "B:\\>ECHO HELLO\nHELLO",
                               "B:\\>TYPE A.TXT\nFROM A FILE", "B:\\>LOADMOD /U KMDTEST\n"
                               "KMDTEST unloaded", "hello"])

    def test_memory(self):
        """Resident: only what the module keeps; all of it free again after
        /U. Below it, LOADMOD's environment and PSP are free."""
        out = self.run_ours(["mem /v", "loadmod a:kmdtest", "mem /v", "loadmod /u kmdtest",
                             "mem /v"])
        before, loaded, after = used(out[0]), used(out[2]), used(out[4])
        self.assertIn("      448  KMDTEST   program", loaded[1])
        self.assertEqual(int(loaded[0]) - int(before[0]), 448 + 16)
        self.assertEqual(after, before)
        self.assertIn("  352  free\n      448  KMDTEST", out[2])

    def test_errors(self):
        out = self.run_ours(["loadmod nothere", "loadmod a:mem.com", "loadmod /x",
                             "loadmod /u", "if errorlevel 1 echo EL"])
        self.assertEqual(out[:2], ["Cannot open nothere.KMD", "Not a kernel module: a:mem.com"])
        self.assertTrue(out[2].startswith("Loads, lists and unloads kernel modules."), out[2])
        self.assertEqual(out[3], out[2])
        self.assertEqual(out[4], "EL")

    @unittest.skipUnless(MSDOS5.exists(), "no MS-DOS 5")
    def test_msdos(self):
        """MS-DOS knows no INT 2Fh AX=4C44h."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.msdos(tmp, [B / "loadmod.com"]), work,
                                ["a:loadmod", "if errorlevel 1 echo EL"])
        self.assertEqual(out, ["This DOS has no kernel modules", "EL"])


if __name__ == "__main__":
    unittest.main()
