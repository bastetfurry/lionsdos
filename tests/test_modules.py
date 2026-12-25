# SPDX-License-Identifier: GPL-3.0-only
"""Kernel modules and LOADMOD, a LionsDOS extension (docs/MODULES.md). The test
module KMDTEST (tests/progs/kmdtest.asm) is a device KMDDEV that gives back
what was written to it, or with /C the console, in capitals. MS-DOS 5 has
no modules: LOADMOD says so there."""
import pathlib, re, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from vm import VM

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
    def boot(self, tmp, config=None, tools=("loadmod", "mem")):
        kmd = tmp / "KMDTEST.KMD"
        shutil.copyfile(B / "kmdtest.kmd", kmd)
        files = list(tools) + [kmd]
        if config:
            (tmp / "CONFIG.SYS").write_bytes(config.replace("\n", "\r\n").encode())
            files.append(tmp / "CONFIG.SYS")
        return reference.lionsdos(tmp, files)

    def run_ours(self, commands, config=None):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            return reference.run(self.boot(tmp, config), work, commands)

    def test_config(self):
        """MODULE= in CONFIG.SYS: among the drivers, no hole below it. It can
        be unloaded like one LOADMOD loaded."""
        out = self.run_ours(["loadmod", "echo hi>kmddev", "type kmddev", "mem /v",
                             "loadmod /u kmdtest", "loadmod"],
                            config="MODULE=A:\\KMDTEST.KMD\n")
        self.assertRegex(out[0], r"\nKMDTEST   [0-9A-F]{4}    432$")
        self.assertEqual(out[2], "hi")
        self.assertRegex(out[3], r"\n +\d+  system\n      448  KMDTEST   program\n")
        self.assertEqual(out[4:], ["KMDTEST unloaded", "No modules loaded"])
        out = self.run_ours(["echo hello"], config="MODULE=A:\\KMDTEST.KMD /C\n")
        self.assertEqual(out, ["B:\\>ECHO HELLO\nHELLO"])

    def test_config_messages(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = self.boot(tmp, "MODULE=A:\\KMDTEST.KMD /F\nMODULE=A:\\NOTHERE.KMD\n"
                                 "MODULE=A:\\MEM.COM\nMODULE=\n")
            with VM(img) as vm:
                screen = vm.wait_for("CONFIG.SYS line 4")
        self.assertEqual(re.findall("CONFIG.SYS line (.*)", screen), [
            "1: KMDTEST does not want to", "2: bad or missing file", "3: not a kernel module",
            "4: bad or missing file"])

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
        self.assertEqual(out[5:8], ["hello there", "", "In use: KMDTEST"])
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

    def test_refused(self):
        """A module that does not want to be loaded, or unloaded: its device
        stays linked in and works."""
        out = self.run_ours(["loadmod a:kmdtest /f", "if errorlevel 1 echo EL", "loadmod",
                             "loadmod a:kmdtest /s", "loadmod /u kmdtest",
                             "if errorlevel 1 echo EL", "echo still>kmddev", "type kmddev"])
        self.assertEqual(out[:3], ["KMDTEST does not want to", "EL", "No modules loaded"])
        self.assertEqual(out[3:], ["KMDTEST loaded", "KMDTEST stays", "EL", "", "still"])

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


class DosMgr(unittest.TestCase):
    """DOSMGRTB.KMD answers Windows 3.0's DOS manager (INT 2Fh AX=1607h
    BX=0015h, tests/progs/dosmgr.asm) as MS-DOS 5 does; without it nobody
    answers, as under DR DOS 6."""
    def probe(self, boot):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            return reference.run(boot(tmp), work, ["a:dosmgr", "a:loadmod a:dosmgrtb", "a:dosmgr",
                                                   "a:loadmod /u dosmgrtb", "a:dosmgr"])

    def test_module(self):
        files = [B / "dosmgr.com", B / "dosmgrtb.kmd", B / "loadmod.com"]
        out = self.probe(lambda tmp: reference.lionsdos(tmp, files))
        self.assertEqual(out[0].splitlines()[0], "query: 1607 0000")
        self.assertEqual(out[1], "DOSMGRTB loaded")
        self.assertEqual(out[3], "DOSMGRTB unloaded")
        self.assertEqual(out[4], out[0])
        self.assertTrue(out[2].startswith("query: 1607 0001 start: yes table: yes 0005 yes yes\n"), out[2])
        if MSDOS5.exists():
            ms = self.probe(lambda tmp: reference.msdos(tmp, [B / "dosmgr.com"]))
            self.assertEqual(out[2], ms[0])

    def test_instances(self):
        """INT 2Fh AX=1605h, Windows starts: the first upper memory block is
        among what each virtual machine has of its own, or it stays changed
        after Windows; nothing of the swappable data area is."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.lionsdos(tmp, [B / "winimp.com", B / "dosmgrtb.kmd", B / "loadmod.com"]),
                                work, ["a:winimp x", "a:loadmod a:dosmgrtb", "a:winimp x", "a:winimp x s"])
        self.assertIn("startup info n", out[0])
        self.assertIn("startup info y", out[2])
        self.assertIn("instances yn", out[2])
        self.assertIn("startup info n", out[3])

    def test_config(self):
        """MODULE= in CONFIG.SYS, as SETUP writes it on a 386."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            (tmp / "CONFIG.SYS").write_bytes(b"MODULE=A:\\DOSMGRTB.KMD\r\n")
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.lionsdos(tmp, [B / "dosmgr.com", B / "dosmgrtb.kmd",
                                                         B / "loadmod.com", tmp / "CONFIG.SYS"]),
                                work, ["a:dosmgr", "a:loadmod"])
        self.assertTrue(out[0].startswith("query: 1607 0001 start: yes table: yes 0005 yes yes\n"), out[0])
        self.assertRegex(out[1], r"\nDOSMGRTB  [0-9A-F]{4}    \d+$")


if __name__ == "__main__":
    unittest.main()
