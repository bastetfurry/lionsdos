#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""CHKDSK on disks with known faults.

What it reports is compared with MS-DOS 5's CHKDSK (testprograms/dos5drv/
CHKDSK.EXE, unpacked from the MS-DOS 5 disks; never in git). What /F leaves
behind must pass fsck.fat, and must keep the data of the files.
"""
import pathlib, re, shutil, struct, subprocess, sys, tempfile, time, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt
from vm import VM, keynames
from test_dos import MSDOS5
from test_tools import partition, fsck
B = ROOT / "build"
MSCHKDSK = ROOT / "testprograms/dos5drv/CHKDSK.EXE"
FILES = {"A.TXT": 3000, "B.TXT": 5000, "C.TXT": 100}


def pattern(size, seed=7):
    return bytes((i * seed) & 255 for i in range(size))


def fat12_set(fat, n, v):
    o = n * 3 // 2
    if n & 1:
        fat[o] = fat[o] & 0x0F | (v & 0x0F) << 4
        fat[o + 1] = v >> 4
    else:
        fat[o] = v & 0xFF
        fat[o + 1] = fat[o + 1] & 0xF0 | v >> 8


def broken(path, fault):
    """A 720 KB disk with A.TXT B.TXT C.TXT and SUB\\D.TXT, and one fault."""
    with open(path, "wb") as f:
        f.truncate(737280)
    mt("mformat", path, "-f", "720", "-v", "TESTDISK", "::")
    tmp = pathlib.Path(path).with_suffix(".tmp")
    for name, size in FILES.items():
        tmp.write_bytes(pattern(size))
        mt("mcopy", path, tmp, "::" + name)
    mt("mmd", path, "::SUB")
    tmp.write_bytes(b"x" * 2000)
    mt("mcopy", path, tmp, "::SUB/D.TXT")
    tmp.unlink()
    d = bytearray(pathlib.Path(path).read_bytes())
    fat = bytearray(d[512:512 * 4])
    root = 512 * 7                      # 1 + 2 FATs of 3 sectors
    entry = {d[root + 32 * i:root + 32 * i + 11].decode().replace(" ", ""): root + 32 * i
             for i in range(6) if d[root + 32 * i] not in (0, 0xE5)}
    start = {name: struct.unpack_from("<H", d, at + 26)[0] for name, at in entry.items()}
    if fault == "lost":                     # two chains nobody owns
        for a, b in (300, 301), (301, 302), (302, 0xFFF), (310, 0xFFF):
            fat12_set(fat, a, b)
    elif fault == "ring":                   # a lost chain that goes round
        for a, b in (300, 301), (301, 302), (302, 300):
            fat12_set(fat, a, b)
    elif fault == "cross":                  # C.TXT goes on into B.TXT after its size
        fat12_set(fat, start["CTXT"], start["BTXT"] + 1)
    elif fault == "cross2":                 # the same, inside C.TXT's size
        fat12_set(fat, start["CTXT"], start["BTXT"] + 1)
        struct.pack_into("<I", d, entry["CTXT"] + 28, 2000)
    elif fault == "zero":                   # C.TXT is empty, but has a cluster
        struct.pack_into("<I", d, entry["CTXT"] + 28, 0)
    elif fault == "zerocross":              # and that goes on into B.TXT
        struct.pack_into("<I", d, entry["CTXT"] + 28, 0)
        fat12_set(fat, start["CTXT"], start["BTXT"] + 1)
    elif fault == "loop":                   # B.TXT goes round
        fat12_set(fat, start["BTXT"] + 4, start["BTXT"] + 1)
        struct.pack_into("<I", d, entry["BTXT"] + 28, 9000)
    elif fault == "size":                   # A.TXT says it is longer
        struct.pack_into("<I", d, entry["ATXT"] + 28, 9000)
    elif fault == "short":                  # B.TXT says it is shorter
        struct.pack_into("<I", d, entry["BTXT"] + 28, 1000)
    elif fault == "invalid":                # A.TXT's chain ends in a free cluster
        fat12_set(fat, start["ATXT"] + 1, 0)
    elif fault == "dots":                   # SUB's ".." points elsewhere
        sub = 512 * 14 + (start["SUB"] - 2) * 1024
        struct.pack_into("<H", d, sub + 32 + 26, 5)
    elif fault == "cycle":                  # SUB\LOOP is SUB again
        sub = 512 * 14 + (start["SUB"] - 2) * 1024
        d[sub + 96:sub + 128] = (b"LOOP       \x10" + bytes(14) +
                                 struct.pack("<HI", start["SUB"], 0))
    elif fault == "dirsize":
        struct.pack_into("<I", d, entry["SUB"] + 28, 512)
    d[512:512 * 4] = fat
    d[512 * 4:512 * 7] = fat
    if fault == "fats":                     # the second FAT says otherwise
        fat12_set(fat, 400, 0xFFF)
        d[512 * 4:512 * 7] = fat
    pathlib.Path(path).write_bytes(d)


def report(screen, command):
    """What CHKDSK printed, without the memory lines that depend on the DOS."""
    text = screen.rstrip()
    if command in text:                     # (a long report pushes it off the top)
        text = text[text.rindex(command) + len(command):]
    text = text[:text.rindex("\n")]          # the prompt after it
    return "\n".join(line.rstrip() for line in text.splitlines()
                     if "bytes memory" not in line and "bytes free" not in line).strip()


class Chkdsk(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)

    def lionsdos(self):
        img = self.tmp / "lions.img"
        if not img.exists():
            build(img, "720", B / "boot.bin", B / "mbr.bin",
                  [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                   (B / "chkdsk.com", "CHKDSK.COM")])
        return img

    def msdos(self):
        img = self.tmp / "msdos.img"
        if not img.exists():
            shutil.copyfile(MSDOS5, img)
            bat = self.tmp / "autoexec.bat"
            bat.write_bytes(b"@echo off\r\n")
            mt("mcopy", img, "-o", bat, "::AUTOEXEC.BAT")
            mt("mdel", img, "::CONFIG.SYS")
            mt("mcopy", img, "-o", MSCHKDSK, "::CHKDSK.EXE")
        return img

    def chkdsk(self, boot, command, b=None, disks=(), answer="y"):
        """Run command; answers its questions; returns the screen."""
        with VM(boot, keep=True, b=b, disks=disks) as vm:
            vm.wait_for(">")
            vm.type(keynames(f"cls\n{command}\n"))
            end = time.monotonic() + 60
            while True:
                time.sleep(0.5)
                screen = vm.screen()
                lines = [l for l in screen.splitlines() if l.strip()]
                if lines[-1].rstrip().endswith("(Y/N)?"):
                    vm.type(keynames(answer + "\n"))
                elif re.fullmatch(r"[A-Z]:?\\?>", lines[-1].strip()) and len(lines) > 1:
                    return screen
                if time.monotonic() > end:
                    raise AssertionError(f"{command} did not end:\n{screen}")

    def disk(self, fault):
        path = self.tmp / f"{fault}.img"
        broken(path, fault)
        return path

    @unittest.skipUnless(MSDOS5.exists() and MSCHKDSK.exists(), f"no {MSCHKDSK}")
    def test_report(self):
        """The same report as MS-DOS 5 for what both find."""
        for fault, command in (("clean", "chkdsk b:"), ("clean", "chkdsk b: /v"),
                               ("lost", "chkdsk b:"), ("size", "chkdsk b:"),
                               ("short", "chkdsk b:"), ("invalid", "chkdsk b:"),
                               ("cross2", "chkdsk b:"), ("dots", "chkdsk b:"),
                               ("lost", "chkdsk b: /f"), ("zero", "chkdsk b:"),
                               ("zerocross", "chkdsk b: /f"), ("zerocross", "chkdsk b:"),
                               ("ring", "chkdsk b:")):
            with self.subTest(fault=fault, command=command):
                disk = self.disk(fault)
                copy = self.tmp / "copy.img"
                shutil.copyfile(disk, copy)
                want = report(self.chkdsk(self.msdos(), command, b=copy), command)
                got = report(self.chkdsk(self.lionsdos(), command, b=disk), command)
                self.assertEqual(got, want)

    def test_repair(self):
        """After /F fsck.fat finds nothing, the files keep their data, and a
        second CHKDSK finds nothing either."""
        for fault in ("lost", "cross", "cross2", "loop", "size", "short", "invalid",
                      "dots", "dirsize", "fats"):
            with self.subTest(fault=fault):
                disk = self.disk(fault)
                screen = self.chkdsk(self.lionsdos(), "chkdsk b: /f", b=disk)
                self.assertNotIn("Errors found", screen)
                fsck(self, disk)
                files = {name: subprocess.run(["mtype", "-i", disk, "::" + name],
                                              capture_output=True, check=True).stdout
                         for name in FILES}
                for name, size in FILES.items():
                    have = min(size, len(files[name]))
                    self.assertEqual(files[name][:have], pattern(size)[:have], name)
                    if not (fault == "invalid" and name == "A.TXT"):
                        self.assertGreaterEqual(len(files[name]), size, name)
                if fault == "cross2":           # its own copy of B.TXT's second cluster
                    self.assertEqual(files["C.TXT"][1024:2000], pattern(5000)[1024:2000])
                again = report(self.chkdsk(self.lionsdos(), "chkdsk b:", b=disk), "chkdsk b:")
                for bad in "Errors", "lost", "cross", "Invalid", "differ":
                    self.assertNotIn(bad, again)

    def test_big_clusters(self):
        """Clusters of 64 KB (ours reads such disks, MS-DOS 5 does not): said,
        not checked"""
        big = self.tmp / "big.img"
        big.write_bytes(bytes(1440 * 1024))
        mt("mformat", big, "-t", "80", "-h", "2", "-s", "18", "-c", "128", "::")
        screen = self.chkdsk(self.lionsdos(), "chkdsk b:", b=big)
        self.assertIn("Clusters of 64 KB are not known", screen)

    def test_ring(self):
        """Lost clusters that go round (MS-DOS 5's CHKDSK /F hangs there):
        one file, and the disk is clean afterwards"""
        disk = self.disk("ring")
        screen = self.chkdsk(self.lionsdos(), "chkdsk b: /f", b=disk)
        self.assertIn("3072 bytes in 1 recovered files", screen)
        screen = self.chkdsk(self.lionsdos(), "chkdsk b:", b=disk)
        self.assertNotIn("lost", screen)
        self.assertIn("14336 bytes in 5 user files", screen)

    def test_cycle(self):
        """A directory that holds itself: followed as far as DOS's paths go,
        as MS-DOS 5's CHKDSK does (which then cannot change into it), no further"""
        for command in "chkdsk b:", "chkdsk b: /f":
            with self.subTest(command=command):
                screen = self.chkdsk(self.lionsdos(), command, b=self.disk("cycle"))
                self.assertIn("tree past this point not processed", screen)
                self.assertIn("B:\\SUB" + "\\LOOP" * 12 + "\n", screen)
                self.assertNotIn("\\LOOP" * 14, screen)

    @unittest.skipUnless(MSDOS5.exists() and MSCHKDSK.exists(), f"no {MSCHKDSK}")
    def test_harddisk(self):
        """FAT16 on a hard disk, with a lost chain: as MS-DOS 5 reports it."""
        hd = self.tmp / "hd.img"
        start = partition(hd, 66)               # 32 MB: FAT16, 2 KB clusters
        size = 66 * 16 * 63 - 63
        mt("mformat", f"{hd}@@{start * 512}", "-T", size, "-h", 16, "-s", 63,
           "-H", start, "-c", 4, "-v", "HARDDISK", "::")
        tmp = self.tmp / "f.bin"
        tmp.write_bytes(pattern(70000))
        mt("mcopy", f"{hd}@@{start * 512}", tmp, "::BIG.BIN")
        data = bytearray(hd.read_bytes())
        boot = start * 512
        reserved, nfats, spf = (struct.unpack_from("<H", data, boot + 14)[0], data[boot + 16],
                                struct.unpack_from("<H", data, boot + 22)[0])
        for copy in range(nfats):
            fat = boot + (reserved + copy * spf) * 512
            for a, b in (5000, 5001), (5001, 0xFFFF), (6000, 0xFFFF):
                struct.pack_into("<H", data, fat + 2 * a, b)
        hd.write_bytes(data)
        copy = self.tmp / "hd2.img"
        shutil.copyfile(hd, copy)
        want = report(self.chkdsk(self.msdos(), "chkdsk c:", disks=[copy]), "chkdsk c:")
        got = report(self.chkdsk(self.lionsdos(), "chkdsk c:", disks=[hd]), "chkdsk c:")
        self.assertIn("3 lost allocation units found in 2 chains", got)
        self.assertEqual(got, want)
        self.chkdsk(self.lionsdos(), "chkdsk c: /f", disks=[hd])
        fsck(self, hd, start)


if __name__ == "__main__":
    unittest.main()
