# SPDX-License-Identifier: GPL-3.0-only
"""EMSDISK.SYS, a RAM disk in EMS, on LionsDOS and on MS-DOS 5, with MS-DOS
5's EMM386.EXE as the EMM, against MS-DOS 5's RAMDRIVE.SYS /A. EMSTEST.COM
(tests/progs/emstest.asm) keeps pages of its own in the page frame and
writes and reads a file on the disk from and into the frame."""
import concurrent.futures, pathlib, re, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference, test_umb
from reference import mt
from test_umb import B, HAVE
from vm import VM

EMM = "DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE 1024\n"


def work(path):
    """B: with HIMEM, EMM386, RAMDRIVE and EMSDISK."""
    test_umb.work(path)
    mt("mcopy", str(path), reference.MSTOOLS / "RAMDRIVE.SYS", "::RAMDRIVE.SYS")
    mt("mcopy", str(path), B / "emsdisk.sys", "::EMSDISK.SYS")


def run(which, config, commands, tools=(), mstools=(), extra=()):
    with tempfile.TemporaryDirectory() as tmp:
        disk = pathlib.Path(tmp) / "work.img"
        work(disk)
        img = test_umb.boot(which, tmp, config, tools, mstools)
        return reference.run(img, disk, commands, extra=extra)


def screen(which, config):
    """What the start shows."""
    with tempfile.TemporaryDirectory() as tmp:
        disk = pathlib.Path(tmp) / "work.img"
        work(disk)
        img = test_umb.boot(which, tmp, config)
        with VM(str(img), b=str(disk)) as vm:
            return vm.wait_for("A:\\>", 60)


@unittest.skipUnless(HAVE, "no MS-DOS 5 with HIMEM.SYS and EMM386.EXE")
class Ems(unittest.TestCase):
    def test_frame(self):
        """A program with its pages in the frame, its buffer there too: the
        same as with RAMDRIVE /A, on both systems."""
        def go(which, driver):
            tools = [B / "emstest.com"]
            return run(which, EMM + f"DEVICE=B:\\{driver}\n", ["a:emstest c"],
                       tools if which == "ours" else (), () if which == "ours" else tools)[0]
        cases = [("ms", "RAMDRIVE.SYS 512 /A"), ("ms", "EMSDISK.SYS 512"),
                 ("ours", "EMSDISK.SYS 512")]
        with concurrent.futures.ThreadPoolExecutor(3) as pool:
            want, *got = pool.map(lambda c: go(*c), cases)
        self.assertEqual(want, "free 32 of 88\nfree 28 of 88\nok\nfree 32 of 88")
        self.assertEqual(got, [want, want])

    def test_files(self):
        """Files to and from it; laid out as RAMDRIVE /A does, but for the
        label. CHKDSK finds nothing wrong. EMS left as asked."""
        tools = [B / f for f in ("mem.com", "chkdsk.com", "fc.com", "xcopy.com")]
        got = run("ours", EMM + "DEVICE=B:\\EMSDISK.SYS 512\n",
                  ["a:mem", "copy a:*.* c:", "md c:\\sub", "a:xcopy b:*.* c:\\sub",
                   "a:fc /b b:emm386.exe c:\\sub\\emm386.exe", "dir c:\\sub", "a:chkdsk c:"], tools)
        self.assertIn("\n   524288  of it free, 512 KB", got[0])
        self.assertIn("FC: no differences encountered", got[4])
        self.assertIn(" Volume in drive C is EMSDISK\n", got[5])
        self.assertIn("\n    520192 bytes total disk space\n", got[6])   # as RAMDRIVE's
        self.assertIn("\n      1016 total allocation units on disk\n", got[6])
        self.assertNotRegex(got[6], r"lost|error|Error|invalid|cross")

    def test_messages(self):
        """The drive it got, and why it did not start: the same on both."""
        config = (EMM + "DEVICE=B:\\EMSDISK.SYS\nDEVICE=B:\\EMSDISK.SYS 15\n"
                  "DEVICE=B:\\EMSDISK.SYS 2000\nDEVICE=B:\\EMSDISK.SYS 100x\n"
                  "DEVICE=B:\\EMSDISK.SYS 400\n")
        want = ["drive C:, 64 KB", "size: 16 to 32752 KB", "not enough EMS free, only 960 KB",
                "size: 16 to 32752 KB", "drive D:, 400 KB"]
        for which in ("ms", "ours"):
            with self.subTest(which):
                self.assertEqual(re.findall("EMSDISK: (.*)", screen(which, config)), want)
                self.assertEqual(re.findall("EMSDISK: (.*)",
                                            screen(which, "DEVICE=B:\\EMSDISK.SYS 64\n")),
                                 ["no EMS"])

    def test_large(self):
        """8 MB, clusters of 4 KB: MS-DOS 5's CHKDSK agrees."""
        config = "DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE 12000\nDEVICE=B:\\EMSDISK.SYS 8192\n"
        got = run("ms", config, ["copy a:*.* c:", "a:chkdsk c:"], (),
                  [reference.MSTOOLS / "CHKDSK.EXE"], ["-m", "16"])[1]
        self.assertIn("\n   8380416 bytes total disk space\n", got)
        self.assertIn("\n      4096 bytes in each allocation unit\n", got)
        self.assertIn("\n      2046 total allocation units on disk\n", got)
        self.assertNotRegex(got, r"lost|rror|nvalid|ross")

    def test_disk(self):
        """tools/mkemstest.py: the diskette for boards in 86Box, here with
        EMM386 as the board's EMM, and without one."""
        sys.path.insert(0, str(reference.ROOT / "tools"))
        import mkemstest
        with tempfile.TemporaryDirectory() as tmp:
            for emm, want in (([f"{reference.MSTOOLS / 'HIMEM.SYS'}",
                                f"{reference.MSTOOLS / 'EMM386.EXE'} 1024"], "RESULT: ok"),
                              ([], "RESULT: no drive labelled EMSDISK")):
                img = mkemstest.make(pathlib.Path(tmp) / "emstest.img", "1440", emm, 128)
                with VM(str(img), keep=True) as vm:
                    vm.wait_for("Done.", 120)
                log = mt_text(img, "EMMLOG.TXT")
                with self.subTest(emm=bool(emm)):
                    self.assertIn(want, log)
                    if emm:
                        self.assertIn("\nfiles of 1, 511, 512, 513, 16385, 40000 bytes ok\n", log)
                        self.assertIn("\nfilled with 26 files of 4 KB, all ok\n", log)
                        self.assertIn("\n    128000 bytes total disk space\n", log)


def mt_text(img, name):
    import subprocess
    return subprocess.run(["mtype", "-i", str(img), "::" + name], check=True,
                          capture_output=True).stdout.decode("cp437").replace("\r\n", "\n")


if __name__ == "__main__":
    unittest.main()
