# SPDX-License-Identifier: GPL-3.0-only
"""EMSDISK.SYS, a RAM disk in EMS, on LionsDOS and on MS-DOS 5, with MS-DOS
5's EMM386.EXE as the EMM, against MS-DOS 5's RAMDRIVE.SYS /A. EMSTEST.COM
(tests/progs/emstest.asm) keeps pages of its own in the page frame and
writes and reads a file on the disk from and into the frame.

LTEMS.KMD, our EMM for the Lo-tech 2 MB EMS board, on the XT with MartyPC's
emulation of that board: EMSCHK.COM (tests/progs/emschk.asm) against what
it should say (tests/progs/emschk.txt), and against the board's own
LTEMM.EXE where testprograms/ has it."""
import concurrent.futures, pathlib, re, subprocess, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference, test_umb
from reference import mt
from test_umb import B, HAVE, config_disk
from vm import VM, XT, XT_BIN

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


LTEMM = reference.ROOT / "testprograms" / "LTEMM.EXE"
BOARD = "260,E000"
# where LTEMM.EXE (r01) and LTEMS.KMD answer differently, LTEMM's answer first:
# LTEMM says 84h for a subfunction that is not there (the specification: 8Fh)
# and does not check some things; its 57h starts over at the source's start
# where a move crosses into the next page (the lines behind those moves)
DIFFERENT = {
    "4E04": "84", "5002": "84", "5203": "84", "5403": "84", "5302": "84",
    "5702": "84", "5802": "84", "5B09": "84", "5D03": "84",
    "4E01 bad": "00",                   # a page that is not there: A3h
    "44 page 256": "00",                # 8Ah
    "5700 type 2": "8A",                # 98h
    "5700 the frame": "00",             # over the page frame: 94h
    "5700 into the frame": "00",
    "5700 from EMS into the frame": "00",
    "5901 disabled": "00",              # OS/E disabled: A4h
}
LTEMM_MOVES = ("5700 back", "5700 page 1", "5700 below 1 MB, overlapping", "5701 exchange")


def xt_run(config, batch, files, ltemm=False, ems=BOARD, wait=900):
    """Our diskette on the XT with the board: the screen and the diskette
    afterwards."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        img = config_disk(tmp, config, batch + "echo END\n", files)
        if ltemm:
            mt("mcopy", str(img), LTEMM, "::LTEMM.EXE")
        with XT(str(img), "720k", ems=ems) as vm:
            screen = vm.wait_for("END\n", wait)
            vm.save(tmp / "out.img")
        return screen, (tmp / "out.img").read_bytes()


def disk_text(data, name):
    with tempfile.NamedTemporaryFile(suffix=".img") as f:
        f.write(data)
        f.flush()
        return mt_text(f.name, name)


def emschk(config, ltemm=False):
    return disk_text(xt_run(config, "@echo off\nemschk > log.txt\n", ["emschk.com", "ltems.kmd"],
                            ltemm)[1], "LOG.TXT")


@unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
class Lotech(unittest.TestCase):
    def test_functions(self):
        """All of EMS 4.0 as it should be; LTEMM the same but for DIFFERENT."""
        want = (reference.ROOT / "tests" / "progs" / "emschk.txt").read_text()
        cases = [("MODULE=LTEMS.KMD\n", False)]
        if LTEMM.exists():
            cases.append(("DEVICE=LTEMM.EXE /n\n", True))
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            got = list(pool.map(lambda c: emschk(*c), cases))
        self.assertEqual(got[0], want)
        if len(got) > 1:
            theirs, after = [], None
            for w, g in zip(want.splitlines(), got[1].splitlines()):
                label, _, rest = w.partition(": ")
                if label in DIFFERENT:
                    self.assertEqual(g, f"{label}: {DIFFERENT[label]}{rest[2:]}")
                elif not (w.startswith(" ") and after in LTEMM_MOVES):
                    self.assertEqual(g, w)
                if not w.startswith(" "):
                    after = label
            self.assertEqual(len(want.splitlines()), len(got[1].splitlines()))

    def test_disk(self):
        """tools/mkemstest.py's diskette with LTEMS.KMD as the EMM: EMSDISK,
        EMSTEST and CHKDSK as on a real board."""
        sys.path.insert(0, str(reference.ROOT / "tools"))
        import mkemstest
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = mkemstest.make(tmp / "emstest.img", "720", ["LTEMS.KMD"], 512)
            with XT(str(img), "720k", ems=BOARD) as vm:
                vm.wait_for("Done.", 1200)
                vm.save(tmp / "out.img")
            log = mt_text(tmp / "out.img", "EMMLOG.TXT")
        self.assertIn("RESULT: ok", log)
        self.assertIn("\nfiles of 1, 511, 512, 513, 16385, 40000 bytes ok\n", log)
        self.assertIn("\n  2097152  expanded memory (EMS), 2048 KB\n", log)
        self.assertRegex(log, r"\n +(\d+)  LTEMS +program\n")
        self.assertLess(int(re.search(r"\n +(\d+)  LTEMS +program\n", log)[1]), 3700)

    def test_messages(self):
        """What it says at the start, and why it did not start."""
        config = ("MODULE=LTEMS.KMD /X\nMODULE=LTEMS.KMD /H:1\nMODULE=LTEMS.KMD /P:E100\n"
                  "MODULE=LTEMS.KMD /P:D000\nMODULE=LTEMS.KMD /h16 /i:260 /p:e000\n"
                  "MODULE=LTEMS.KMD\n")
        screen = xt_run(config, "", ["ltems.kmd"], wait=120)[0]
        self.assertEqual(re.findall("LTEMS: .*", screen), [
            "LTEMS: /P:segment /I:port /H:handles", "LTEMS: /P:segment /I:port /H:handles",
            "LTEMS: /P:segment /I:port /H:handles",
            "LTEMS: no Lo-tech EMS board at that port and page frame",
            "LTEMS: 2048 KB EMS, page frame at E000h", "LTEMS: there is an EMM already"])
        screen = xt_run("MODULE=LTEMS.KMD\n", "", ["ltems.kmd"], ems=None, wait=120)[0]
        self.assertIn("LTEMS: no Lo-tech EMS board at that port and page frame", screen)

    def test_unload(self):
        """LOADMOD /U: not while a program has pages; afterwards no EMM, and
        it loads again."""
        files = ["ltems.kmd", "emsdisk.sys", "loadmod.com", "mem.com", "find.com"]
        screen = xt_run("MODULE=LTEMS.KMD\nDEVICE=EMSDISK.SYS\n",
                        "@echo off\nloadmod /u ltems\n", files, wait=120)[0]
        self.assertIn("\nEMS is in use\n", screen)
        batch = ("@echo off\nloadmod /u ltems\necho unloaded\nmem | find \"expanded\"\n"
                 "loadmod ltems /h:2\nmem | find \"expanded\"\nloadmod /u ltems\n"
                 "mem | find \"expanded\"\n")
        screen = xt_run("MODULE=LTEMS.KMD\n", batch, files, wait=120)[0]
        self.assertIn("\nLTEMS unloaded\nunloaded\nLTEMS: 2048 KB EMS, page frame at E000h\n"
                      "LTEMS loaded\n  2097152  expanded memory (EMS), 2048 KB\n"
                      "LTEMS unloaded\nEND\n", screen)


def mt_text(img, name):
    import subprocess
    return subprocess.run(["mtype", "-i", str(img), "::" + name], check=True,
                          capture_output=True).stdout.decode("cp437").replace("\r\n", "\n")


if __name__ == "__main__":
    unittest.main()
