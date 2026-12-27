#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""SETUP, LionsDOS onto a hard disk, from a diskette with all the files of a
distribution disk on it, and FDISK /ALL that it uses."""
import pathlib, subprocess, sys, tempfile, time, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import mkdist, reference
from mkimage import build, mt
from test_tools import CHS, fsck, partition
from vm import VM, keynames
B = ROOT / "build"
DISKETTE = [B / f for f in mkdist.FILES if f not in ("lionsdos.sys", "command.com")]
PART = f"@@{CHS[2] * 512}"              # mtools: the partition of a disk
SHELL = "Enter for "                    # SETUP's question for the shell
EMM = "Which (1-3, Enter"               # for EMM386.KMD, likewise, on a 386 with 1 MB of XMS
MOUSE = "each start (Y/N)?"             # and for MOUSE.KMD, if there is no CONFIG.SYS


def setup(hd, answers, disks=True, extra=()):
    """SETUP on a diskette, hard disk hd beside it: answers are (what to wait
    for, what to type). The screens at each question and at the end."""
    with tempfile.TemporaryDirectory() as tmp:
        img = reference.lionsdos(tmp, DISKETTE)
        with VM(str(img), disks=[hd] if disks else [], extra=extra) as vm:
            vm.wait_for("A:\\>")
            vm.type(keynames("setup\n"))
            seen = []
            for wait, answer in answers:
                seen.append(vm.wait_for(wait, 60))
                vm.type(keynames(answer + "\n"))
            end = time.monotonic() + 180
            while (screen := vm.screen()).rstrip().splitlines()[-1] != "A:\\>":
                if time.monotonic() > end:
                    raise AssertionError(f"SETUP did not end:\n{screen}")
                time.sleep(0.2)
            return "\n".join(seen + [screen])


def files(hd, where="::"):
    out = subprocess.run(["mdir", "-b", "-i", f"{hd}{PART}", where], capture_output=True, text=True)
    return sorted(pathlib.PurePosixPath(l).name for l in out.stdout.split())


def text(hd, name):
    return subprocess.run(["mtype", "-i", f"{hd}{PART}", "::" + name],
                          capture_output=True, text=True).stdout


def data(hd, name):
    return subprocess.run(["mcopy", "-i", f"{hd}{PART}", "::" + name, "-"],
                          capture_output=True, check=True).stdout


def formatted(path, extra=()):
    """A 32 MB disk with LionsDOS, AUTOEXEC.BAT and KEEP.TXT on it"""
    keep = path.with_name("keep.txt")
    keep.write_text("mine\r\n")
    auto = path.with_name("autoexec.bat")
    auto.write_text("@echo off\r\necho my own\r\n")
    build(path, "hd", B / "boot.bin", B / "mbr.bin",
          [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
           (keep, "KEEP.TXT"), (auto, "AUTOEXEC.BAT"), *extra], chs=CHS)


class Setup(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.hd = pathlib.Path(self.tmp.name) / "hd.img"

    def tearDown(self):
        self.tmp.cleanup()

    def empty(self):
        with self.hd.open("wb") as f:
            f.truncate(CHS[0] * CHS[1] * CHS[2] * 512)

    def test_empty(self):
        """An empty disk: one partition of all of it, formatted, LionsDOS on
        it with its files in C:\\DOS, and it starts: with XMS and DOS=HIGH,
        as the PC has extended memory, DOSMGRTB for Windows, as it is a 386 or
        later, EMM386.KMD with upper memory for the modules, and the mouse
        driver, as wanted."""
        self.empty()
        screen = setup(self.hd, [("one for LionsDOS (Y/N)?", "y"),
                                 ("Proceed with Format (Y/N)?", "y"), (SHELL, ""),
                                 (EMM, "2"), (MOUSE, "y")])
        self.assertIn("LionsDOS is on C:. Take the diskette out and restart the PC.", screen)
        self.assertIn("Which (1-2, Enter for 1)?", screen)     # not an 8088
        self.assertEqual(data(self.hd, "COMMAND.COM"), (B / "command.com").read_bytes())
        mbr = self.hd.read_bytes()[:512]
        self.assertEqual((mbr[446], mbr[450], mbr[510:]), (0x80, 4, b"\x55\xaa"))
        fsck(self, self.hd, CHS[2])
        self.assertEqual(files(self.hd, "::DOS"), sorted(
            f.upper() for f in mkdist.FILES if f not in ("lionsdos.sys", "setup.com")))
        self.assertEqual(text(self.hd, "CONFIG.SYS"),
                         "MODULE=C:\\DOS\\XMS.KMD\nMODULE=C:\\DOS\\EMM386.KMD NOEMS\nDOS=HIGH,UMB\n"
                         "FILES=30\nBUFFERS=20\nMODULE=C:\\DOS\\DOSMGRTB.KMD\nMODULE=C:\\DOS\\MOUSE.KMD\n")
        self.assertEqual(text(self.hd, "AUTOEXEC.BAT"), "@ECHO OFF\nPROMPT $P$G\nPATH C:\\DOS\n")
        with VM(str(self.hd), hd=True) as vm:
            vm.wait_for("C:\\>", 30)
            vm.type(keynames("mem\n"))
            screen = vm.wait_for("high memory area\n")
            vm.type(keynames("cls\nloadmod\n"))
            modules = vm.wait_for("MSEPS2")
        for name in "DOSMGRTB", "MSEPS2":       # in upper memory
            self.assertRegex(modules, name + r" +[C-E][0-9A-F]{3} ")
        self.assertIn("bytes of upper memory", screen)
        self.assertIn("of it free (XMS)", screen)
        self.assertNotIn("No mouse found", screen + modules)

    def test_no(self):
        """An empty disk, and no: nothing written."""
        self.empty()
        screen = setup(self.hd, [("(Y/N)?", "n")])
        self.assertIn("Nothing was changed.", screen)
        self.assertEqual(self.hd.read_bytes().count(0), self.hd.stat().st_size)

    def test_over(self):
        """Formatted already: over what is there. Its files and AUTOEXEC.BAT
        stay; CONFIG.SYS comes, as there is none, without EMM386.KMD (what Enter
        means) and the mouse driver."""
        formatted(self.hd)
        screen = setup(self.hd, [("Which (1-3)?", "1"), (SHELL, "1"), (EMM, ""), (MOUSE, "n")])
        self.assertIn("C: has 31 MB, 31 MB of them free.", screen)
        self.assertIn("C:\\AUTOEXEC.BAT is there already, and stays", screen)
        self.assertIn("LionsDOS is on C:.", screen)
        self.assertIn("KEEP.TXT", files(self.hd))
        self.assertEqual(text(self.hd, "AUTOEXEC.BAT"), "@echo off\necho my own\n")
        self.assertEqual(text(self.hd, "CONFIG.SYS"), "MODULE=C:\\DOS\\XMS.KMD\nDOS=HIGH\n"
                         "FILES=30\nBUFFERS=20\nMODULE=C:\\DOS\\DOSMGRTB.KMD\n")
        self.assertIn("XCOPY.COM", files(self.hd, "::DOS"))
        fsck(self, self.hd, CHS[2])

    def test_lite(self):
        """CMDLITE.COM as C:\\COMMAND.COM, both shells in C:\\DOS; it starts,
        and has only MS-DOS 5's FOR. A wrong answer asks again. A CONFIG.SYS
        that is there stays, and nobody asks for EMM386.KMD and the mouse."""
        config = self.hd.with_name("config.sys")
        config.write_text("FILES=25\r\n")
        formatted(self.hd, [(config, "CONFIG.SYS")])
        screen = setup(self.hd, [("Which (1-3)?", "1"), (SHELL, "x"), (SHELL, "2")])
        self.assertRegex(screen, r"Enter for 1\)\? x\n+Which shell\?")
        self.assertIn("LionsDOS is on C:.", screen)
        self.assertNotIn("MOUSE.KMD, at", screen)
        self.assertNotIn("EMM386.KMD, which", screen)
        self.assertEqual(text(self.hd, "CONFIG.SYS"), "FILES=25\n")
        self.assertEqual(data(self.hd, "COMMAND.COM"), (B / "cmdlite.com").read_bytes())
        self.assertEqual(data(self.hd, "DOS/COMMAND.COM"), (B / "command.com").read_bytes())
        self.assertEqual(data(self.hd, "DOS/CMDLITE.COM"), (B / "cmdlite.com").read_bytes())
        with VM(str(self.hd), hd=True) as vm:
            vm.wait_for("my own", 30)
            vm.type(keynames("for /l %a in (1,1,2) do echo %a\n"))
            screen = vm.wait_for("Syntax error")
        fsck(self, self.hd, CHS[2])

    def test_format_first(self):
        """Formatted already: format first, and what was there is gone."""
        formatted(self.hd)
        screen = setup(self.hd, [("Which (1-3)?", "2"), ("Proceed with Format (Y/N)?", "y"),
                                 (SHELL, ""), (EMM, "4"), (EMM, "3"), (MOUSE, "n")])
        self.assertIn("LionsDOS is on C:.", screen)
        self.assertEqual(text(self.hd, "CONFIG.SYS"),
                         "MODULE=C:\\DOS\\XMS.KMD\nMODULE=C:\\DOS\\EMM386.KMD RAM\nDOS=HIGH,UMB\n"
                         "FILES=30\nBUFFERS=20\nMODULE=C:\\DOS\\DOSMGRTB.KMD\n")
        self.assertEqual(files(self.hd), ["AUTOEXEC.BAT", "COMMAND.COM", "CONFIG.SYS", "DOS",
                                          "LIONSDOS.SYS"])
        self.assertIn("PATH C:\\DOS", text(self.hd, "AUTOEXEC.BAT"))

    def test_quit(self):
        """Formatted already: quit, or no to FORMAT's question. Nothing written."""
        formatted(self.hd)
        before = self.hd.read_bytes()
        self.assertIn("Nothing was changed.", setup(self.hd, [("Which (1-3)?", "3")]))
        screen = setup(self.hd, [("Which (1-3)?", "2"), ("Proceed with Format (Y/N)?", "n")])
        self.assertIn("C: was not formatted.", screen)
        self.assertEqual(self.hd.read_bytes(), before)

    def test_unformatted(self):
        """A partition, not formatted: FORMAT first. With less than 1 MB of
        extended memory nobody asks for EMM386.KMD."""
        partition(self.hd, CHS[0])
        screen = setup(self.hd, [("Proceed with Format (Y/N)?", "y"), (SHELL, ""),
                                 (MOUSE, "n")], extra=["-m", "1"])
        self.assertNotIn("EMM386.KMD, which", screen)
        self.assertIn("C: is not formatted yet.", screen)
        self.assertIn("LionsDOS is on C:.", screen)
        fsck(self, self.hd, CHS[2])

    def test_other(self):
        """Partitions, but none for DOS: it says so and leaves them."""
        partition(self.hd, CHS[0])
        with self.hd.open("r+b") as f:
            f.seek(446 + 4)
            f.write(b"\x83")
        before = self.hd.read_bytes()
        screen = setup(self.hd, [])
        self.assertIn("The hard disk has partitions, but none for DOS.", screen)
        self.assertEqual(self.hd.read_bytes(), before)

    def test_no_disk(self):
        self.assertIn("There is no hard disk.", setup(None, [], disks=False))


class FdiskAll(unittest.TestCase):
    def table(self, img, hd, answers, then=None):
        with hd.open("wb") as f:
            f.truncate(CHS[0] * CHS[1] * CHS[2] * 512)
        with VM(str(img), disks=[hd]) as vm:
            vm.wait_for("A:\\>")
            for a in answers:
                vm.type(keynames(a + "\n"))
                time.sleep(0.5)
            vm.wait_for("The partition table has been written.\n")
            if then:
                vm.type(keynames(then + "\n"))
                self.screen = vm.wait_for("FDISK /ALL: ")
        return hd.read_bytes()[:512]

    def test_same(self):
        """FDISK /ALL writes what n, Enter three times, a 1 and w do; and
        not on a disk with partitions."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = reference.lionsdos(tmp, ["fdisk"])
            want = self.table(img, tmp / "a.img", ["fdisk", "n", "", "", "", "a", "1", "w"])
            got = self.table(img, tmp / "b.img", ["fdisk /all"], then="fdisk /all")
        self.assertEqual(got, want)
        self.assertIn("FDISK /ALL: the disk has partitions already", self.screen)


if __name__ == "__main__":
    unittest.main()


class Update(unittest.TestCase):
    """SETUP /U, ours: updates the LionsDOS on C: from a directory or a
    mounted disk image, without questions. The system from there (SYS
    source C:), the files into C:\\DOS, CMDLITE.COM again as the shell as it
    was; CONFIG.SYS, AUTOEXEC.BAT and the other files stay."""

    def old(self, tmp, extra=()):
        """C: with an "old" LionsDOS: CMDLITE.COM a little longer as the
        shell, XCOPY.COM junk"""
        hd = tmp / "hd.img"
        lite = tmp / "lite"
        lite.write_bytes((B / "cmdlite.com").read_bytes() + bytes(16))
        junk = tmp / "junk"
        junk.write_bytes(b"old")
        (tmp / "config.sys").write_bytes(b"FILES=25\r\n")
        (tmp / "autoexec.bat").write_bytes(b"@echo off\r\nPATH C:\\DOS\r\n")
        build(hd, "hd", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (lite, "COMMAND.COM"), (lite, "DOS/CMDLITE.COM"),
               (junk, "DOS/XCOPY.COM"), (tmp / "config.sys", "CONFIG.SYS"),
               (tmp / "autoexec.bat", "AUTOEXEC.BAT"), *extra], chs=CHS)
        return hd

    def check(self, hd, command):
        with VM(str(hd), hd=True, keep=True) as vm:
            vm.wait_for("C:\\>", 30)
            vm.type(keynames(command + "\n"))
            screen = vm.wait_for("Restart the PC.", 120)
        self.assertIn("LionsDOS on C: is updated.", screen)
        self.assertNotIn("Which", screen)
        self.assertEqual(data(hd, "COMMAND.COM"), (B / "cmdlite.com").read_bytes())
        self.assertEqual(data(hd, "DOS/XCOPY.COM"), (B / "xcopy.com").read_bytes())
        self.assertEqual(data(hd, "DOS/COMMAND.COM"), (B / "command.com").read_bytes())
        self.assertEqual(data(hd, "LIONSDOS.SYS"), (B / "lionsdos.sys").read_bytes())
        self.assertEqual(text(hd, "CONFIG.SYS"), "FILES=25\n")
        self.assertEqual(text(hd, "AUTOEXEC.BAT"), "@echo off\nPATH C:\\DOS\n")
        fsck(self, hd, CHS[2])
        with VM(str(hd), hd=True) as vm:
            vm.wait_for("C:\\>", 30)
            vm.type(keynames("ver\n"))
            vm.wait_for("LionsDOS")
        return screen

    def test_directory(self):
        """From C:\\NEW, where the files of the diskette are"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            hd = self.old(tmp, [(f, "NEW/" + f.name.upper()) for f in DISKETTE]
                          + [(B / "lionsdos.sys", "NEW/LIONSDOS.SYS"), (B / "command.com", "NEW/COMMAND.COM")])
            self.check(hd, "c:\\new\\setup /u")

    def test_image(self):
        """From a diskette image mounted as E:"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = reference.lionsdos(tmp, DISKETTE)
            hd = self.old(tmp, [(img, "LIONS.IMG"), (B / "mount.com", "DOS/MOUNT.COM"),
                                (B / "imgdisk.kmd", "DOS/IMGDISK.KMD"), (B / "loadmod.com", "DOS/LOADMOD.COM")])
            self.check(hd, "mount e: c:\\lions.img\ne:setup /u")

    def test_refused(self):
        """Not from C:\\DOS itself: its files would be copied onto themselves"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            hd = self.old(tmp, [(B / "setup.com", "DOS/SETUP.COM")])
            with VM(str(hd), hd=True) as vm:
                vm.wait_for("C:\\>", 30)
                vm.type(keynames("setup /u\n"))
                vm.wait_for("not from C:\\DOS.", 30)
