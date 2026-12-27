#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""FDISK, FORMAT and SYS, compared with those of MS-DOS 5 where they can be.

Each run starts from a floppy with the tool and an empty hard disk next to it.
The MS-DOS reference is testprograms/msdos5.img or $LIONSDOS_MSDOS5.
"""
import pathlib, re, shutil, struct, subprocess, sys, tempfile, time, unittest, zlib
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt
from vm import VM, keynames
from test_dos import MSDOS5
B = ROOT / "build"
CHS = 65, 16, 63                        # a 32 MB disk, as tools/mkimage.py makes


def partition(path, cyls, heads=16, spt=63):
    """An empty disk with one active partition over all of it, as FDISK makes."""
    size = cyls * heads * spt - spt
    with path.open("wb") as f:
        f.truncate(cyls * heads * spt * 512)
    def chs(lba):
        c, r = divmod(lba, heads * spt)
        h, s = divmod(r, spt)
        c = min(c, 1023)
        return bytes([h, s + 1 | c >> 8 << 6, c & 255])
    kind = 1 if size < 32680 else 4 if size < 65536 else 6
    entry = (b"\x80" + chs(spt) + bytes([kind]) + chs(spt + size - 1)
             + struct.pack("<II", spt, size))
    with path.open("r+b") as f:
        f.seek(446)
        f.write(entry)
        f.seek(510)
        f.write(b"\x55\xaa")
    return spt


def filesystem(img, start=0):
    """What FORMAT decides: the parameters, both FATs, the root directory."""
    data = pathlib.Path(img).read_bytes()
    boot = data[start * 512:start * 512 + 512]
    spf, root = struct.unpack_from("<H", boot, 22)[0], struct.unpack_from("<H", boot, 17)[0]
    end = start + 1 + 2 * spf + root // 16
    return {"bpb": boot[11:39].hex(), "type": boot[54:62], "label": boot[43:54],
            "drive": boot[36], "fat and root": zlib.crc32(data[(start + 1) * 512:end * 512])}


def fsck(test, img, start=0):
    """fsck.fat on the partition from sector start on"""
    part = pathlib.Path(img).with_suffix(".part")
    with open(img, "rb") as src, part.open("wb") as dst:
        src.seek(start * 512)
        while block := src.read(1 << 20):   # sparse: a 2 GB disk is mostly empty
            if block.count(0) == len(block):
                dst.seek(len(block), 1)
            else:
                dst.write(block)
        dst.truncate()
    result = subprocess.run(["fsck.fat", "-n", str(part)], capture_output=True, text=True)
    part.unlink()
    test.assertEqual(result.returncode, 0, result.stdout + result.stderr)


def tables(img):
    """The partition table and those of the logical drives: (sector, bytes)."""
    data = pathlib.Path(img).read_bytes()
    def entries(sector):
        return data[sector * 512 + 446:sector * 512 + 512]
    out = [(0, entries(0))]
    ext = next((struct.unpack_from("<I", entries(0), 16 * i + 8)[0]
                for i in range(4) if entries(0)[16 * i + 4] in (5, 0x0F)), None)
    sector = ext
    while sector is not None and len(out) < 30:
        table = entries(sector)
        out.append((sector, table))
        sector = (ext + struct.unpack_from("<I", table, 24)[0]
                  if table[16 + 4] in (5, 0x0F) else None)
    return out


class Tools(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def blank(self, name, chs=CHS):
        path = self.tmp / name
        with path.open("wb") as f:
            f.truncate(chs[0] * chs[1] * chs[2] * 512)
        return path

    def lionsdos(self, *tools):
        img = self.tmp / "lions.img"
        build(img, "720", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM")]
              + [(B / f"{t}.com", f"{t.upper()}.COM") for t in tools])
        return img

    def msdos(self):
        img = self.tmp / "msdos.img"
        shutil.copyfile(MSDOS5, img)
        path = self.tmp / "autoexec.bat"
        path.write_bytes(b"@echo off\r\n")        # no questions for date and time
        mt("mcopy", str(img), "-o", path, "::AUTOEXEC.BAT")
        mt("mdel", str(img), "::CONFIG.SYS")
        return img

    def dialog(self, vm, steps, timeout=600):
        """Steps: keys to type, or ("text",) to wait until it is on the screen
        (("text", "end"): until the screen ends with it; (pattern,): until it
        is found in the screen without its blanks at the end)."""
        for step in steps:
            if isinstance(step, tuple):
                end = time.monotonic() + timeout
                while not (step[0].search(vm.screen().rstrip()) if isinstance(step[0], re.Pattern)
                           else step[0] in vm.screen() if len(step) == 1 else
                           vm.screen().rstrip().endswith(step[0])):
                    if time.monotonic() > end:
                        raise AssertionError(f"no {step[0]!r} on screen:\n{vm.screen()}")
                    time.sleep(0.3)
            else:
                vm.type(keynames(step.replace("|", "\n")))
                time.sleep(0.3)
        return vm.screen()

    def run_keys(self, floppy, disks, steps, wait=1.0):
        """Type each step, | standing for Enter; returns the screens seen."""
        screens = []
        with VM(floppy, disks=disks) as vm:
            vm.wait_for(">")
            for step in steps:
                vm.type("esc" if step == "esc" else keynames(step.replace("|", "\n")))
                time.sleep(wait)
                screens.append(vm.screen())
        return screens

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_fdisk(self):
        """A primary partition, an extended one with two logical drives: the
        same tables as MS-DOS 5's FDISK writes, and the letters without restart."""
        theirs = self.blank("theirs.img")
        self.run_keys(self.msdos(), [theirs], [
            "fdisk|", "1|", "1|", "n|", "10|", "esc", "1|", "2|", "|", "esc",
            "5|", "|", "esc", "2|", "1|", "esc", "esc"], wait=2)
        ours = self.blank("ours.img")
        screens = self.run_keys(self.lionsdos("fdisk"), [ours], [
            "fdisk|", "n|", "|", "|", "+10M|", "n|", "e|", "|", "|",
            "n|", "l|", "|", "+5M|", "n|", "l|", "|", "|", "a|", "1|", "p|", "w|"])
        want = [(s, t.hex()) for s, t in tables(theirs)]
        self.assertEqual(len(want), 3)
        self.assertEqual(want, [(s, t.hex()) for s, t in tables(ours)])
        self.assertIn(" 1    *       0     20    10552K  01 FAT12\n"
                      " 2           21     63    21672K  05 Extended\n"
                      " 5           21     31     5512K  01 FAT12\n"
                      " 6           32     63    16096K  01 FAT12", screens[-2])
        self.assertIn("C: disk 1    10552K\nD: disk 1     5512K\nE: disk 1    16096K",
                      screens[-1])

    def test_fdisk_delete(self):
        """Without an active partition FDISK warns before writing, and "n"
        goes back to set one. A drive that is deleted goes at once, too."""
        disk = self.blank("disk.img")
        screens = self.run_keys(self.lionsdos("fdisk"), [disk], [
            "fdisk|", "n|", "|", "|", "|", "w|", "n|", "a|", "1|", "w|",
            "cls|", "fdisk|", "d|", "1|", "w|", "dir c:|"])
        self.assertIn("WARNING: no partition is active", screens[5])
        self.assertIn("Command (m for help):", screens[6].rstrip().splitlines()[-1])
        self.assertNotIn("C: disk", screens[6])
        self.assertIn("C: disk 1    32224K", screens[9])
        self.assertIn("Deleted.", screens[-1])
        self.assertNotIn("C: disk", screens[-1])
        self.assertIn("Invalid drive", screens[-1])


    def test_fdisk_delete_logical(self):
        """The first logical drive deleted: the table at the start of the
        extended partition then only points to the next (else the deleted
        one comes back), and DOS sees one logical drive"""
        disk = self.blank("disk.img")
        screens = self.run_keys(self.lionsdos("fdisk"), [disk], [
            "fdisk|", "n|", "|", "|", "+10M|", "n|", "e|", "|", "|",
            "n|", "l|", "|", "+5M|", "n|", "l|", "|", "|", "a|", "1|", "w|",
            "cls|", "fdisk|", "d|", "5|", "w|", "cls|", "fdisk|", "q|"])
        self.assertIn("C: disk 1    10552K\nD: disk 1    16096K", screens[-4])
        self.assertIn(" 5           32     63    16096K  01 FAT12\n\n", screens[-2])
        self.assertNotIn("E: disk", screens[-4])
        out = tables(disk)
        self.assertEqual(len(out), 3, out)
        head, last = out[1][1], out[2][1]
        self.assertEqual(head[4], 0)                  # no drive of its own
        self.assertEqual(head[16 + 4], 5)             # the link
        self.assertEqual(out[1][0] + struct.unpack_from("<I", head, 24)[0], out[2][0])
        self.assertEqual(last[4], 1)
        self.assertEqual(last[16 + 4], 0)

    def test_fdisk_aligned(self):
        """An extended partition on 1 MB boundaries (as Linux makes them), a
        primary one right after it: a logical drive stays inside it"""
        disk = self.blank("disk.img")
        data = bytearray(disk.read_bytes())
        total = CHS[0] * CHS[1] * CHS[2]
        for i, (kind, start, size) in enumerate([(5, 2048, 20000), (6, 22048, total - 22048)]):
            struct.pack_into("<B3sB3sII", data, 446 + 16 * i, 0, b"\xfe\xff\xff", kind,
                             b"\xfe\xff\xff", start, size)
        data[510:512] = data[2048 * 512 + 510:2048 * 512 + 512] = b"\x55\xaa"
        disk.write_bytes(data)
        screens = self.run_keys(self.lionsdos("fdisk"), [disk], ["fdisk|", "n|", "l|", "|", "|", "a|", "2|", "p|", "w|"])
        out = tables(disk)
        self.assertEqual(len(out), 2, screens[-2])
        start, size = struct.unpack_from("<II", out[1][1], 8)
        self.assertNotEqual(out[1][1][4], 0, screens[-2])
        self.assertLessEqual(2048 + start + size, 22048)

    def format_hd(self, floppy, disk, keys):
        with VM(floppy, disks=[disk]) as vm:
            vm.wait_for(">")
            return self.dialog(vm, ["cls|format c:|", ("(Y/N)?",), keys,
                                    ("Volume label",), "|", ("Serial Number",)])

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_format_hd(self):
        """FAT12 and FAT16 partitions get the same file system as MS-DOS 5's
        FORMAT makes: clusters of 4 KB up to 32679 sectors, then 2 KB, then
        twice that from 128 MB, and the FAT size by Microsoft's formula."""
        msdos, lions = self.msdos(), self.lionsdos("format")
        for cyls in 2, 32, 33, 66, 260, 520:
            with self.subTest(cylinders=cyls):
                theirs, ours = self.blank("theirs.img"), self.blank("ours.img")
                start = partition(theirs, cyls)
                partition(ours, cyls)
                self.format_hd(msdos, theirs, "y|")
                screen = self.format_hd(lions, ours, "y|")
                self.assertEqual(filesystem(theirs, start), filesystem(ours, start))
                self.assertIn("Format complete.", screen)
                fsck(self, ours, start)

    def test_format_2g(self):
        """Just under 2 GB: 32 KB clusters, but no more of them than FAT16 can
        number (65524: FFF7h marks a bad one); fsck.fat agrees"""
        disk = self.tmp / "big.img"
        start = partition(disk, 4161)                   # 4194225 sectors
        with VM(self.lionsdos("format"), disks=[disk]) as vm:
            vm.wait_for(">")
            self.dialog(vm, ["cls|format c: /q|", ("(Y/N)?",), "y|", ("Volume label",), "|",
                             ("Serial Number",)])
        with disk.open("rb") as f:
            f.seek(start * 512)
            boot = f.read(512)
        bps, spc, reserved, fats, roots, total16, _, spf = struct.unpack_from("<HBHBHHBH", boot, 11)
        total = total16 or struct.unpack_from("<I", boot, 32)[0]
        clusters = (total - reserved - fats * spf - roots * 32 // bps) // spc
        self.assertEqual(spc, 64)
        self.assertLessEqual(clusters, 65524)
        fsck(self, disk, start)

    def format_fd(self, floppy, size, keys):
        disk = self.tmp / "b.img"
        with disk.open("wb") as f:
            f.truncate(0)
            f.truncate(size * 1024)
        with VM(floppy, b=disk, keep=True) as vm:
            vm.wait_for(">")
            screen = self.dialog(vm, keys)
        return disk, screen

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_format_floppy(self):
        """Diskettes, too: in the drive's own size, as MS-DOS 5 does it, and
        720 KB in that 1.44 MB drive, which MS-DOS cannot do with QEMU's BIOS:
        that against the standard parameters as mtools has them."""
        keys = ["cls|format b:|", ("ENTER when ready",), "|", ("Volume label",), "|",
                ("another",), "n|", (">",)]
        theirs, _ = self.format_fd(self.msdos(), 1440, keys)
        want = filesystem(theirs)
        ours, screen = self.format_fd(self.lionsdos("format"), 1440, keys)
        self.assertEqual(want, filesystem(ours))
        fsck(self, ours)
        self.assertIn("Formatting 1440K", screen)
        keys[0] = "cls|format b: /f:720|"
        ours, screen = self.format_fd(self.lionsdos("format"), 720, keys)
        self.assertIn("Formatting 720K", screen)
        fsck(self, ours)
        standard = self.tmp / "standard.img"
        with standard.open("wb") as f:
            f.truncate(720 * 1024)
        mt("mformat", str(standard), "-f", "720", "::")
        self.assertEqual(filesystem(standard)["bpb"][:26 * 2], filesystem(ours)["bpb"][:26 * 2])

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_format_another(self):
        """Format another: a label asked for each diskette, and afterwards the
        diskette parameters (INT 1Eh) as before, on both"""
        vector = re.compile(r"^([0-9A-F]{4}:[0-9A-F]{4})\s*$", re.M)
        shown = re.compile(r"[0-9A-F]{4}:[0-9A-F]{4}\s+[A-Z][:\\]*>$")    # and the prompt
        for floppy in (self.msdos(), self.lionsdos("format")):
            mt("mcopy", str(floppy), "-o", B / "t.com", "::T.COM")
            disk = self.tmp / "b.img"
            disk.write_bytes(bytes(1440 * 1024))
            with VM(floppy, b=disk, keep=True) as vm:
                vm.wait_for(">")
                before = self.dialog(vm, ["cls|t /G|", (shown,)])
                after = self.dialog(vm, [
                    "format b:|", ("ready...", "end"), "|", ("none)?", "end"), "one|",
                    ("(Y/N)?", "end"), "y|", ("ready...", "end"), "|", ("none)?", "end"), "|",
                    ("(Y/N)?", "end"), "n|", "cls|t /G|", (shown,)])
            self.assertEqual(vector.findall(before), vector.findall(after), after)
            self.assertEqual(len(vector.findall(after)), 1, after)
            self.assertEqual(filesystem(disk)["label"], b"NO NAME    ")

    def test_sys(self):
        """A formatted diskette starts LionsDOS after SYS, and FORMAT /S."""
        for keys in (["format b: /f:720|", ("ENTER when ready",), "|", ("Volume label",), "|",
                      ("another",), "n|", "sys b:|", ("transferred",)],
                     ["format b: /f:720 /s /v:mine|", ("ENTER when ready",), "|",
                      ("another",), "n|"]):
            disk, screen = self.format_fd(self.lionsdos("format", "sys"), 720, keys)
            boot = disk.read_bytes()[:512]
            self.assertEqual(boot[62:], (B / "boot.bin").read_bytes()[62:])
            with VM(disk) as vm:
                vm.wait_for("A:\\>")

    def test_sys_source(self):
        """SYS source d:, as MS-DOS 5's: the two files from that directory; a
        third word, or a source without them, fails"""
        disk = self.tmp / "b.img"
        disk.write_bytes(bytes(737280))
        mt("mformat", str(disk), "-f", "720", "::")
        with VM(self.lionsdos("sys"), b=disk, keep=True) as vm:
            vm.wait_for(">")
            screen = self.dialog(vm, ["sys a:\\nothere b:|", ("Cannot",), "sys a: b: c:|", ("SYS [source]",),
                                      "sys a:\\ b:|", ("transferred",)], 60)
        self.assertIn("CANNOT READ A:\\NOTHERE\\LIONSDOS.SYS", screen.upper())
        for name, built in ("LIONSDOS.SYS", "lionsdos.sys"), ("COMMAND.COM", "command.com"):
            got = subprocess.run(["mcopy", "-i", str(disk), "::" + name, "-"], capture_output=True).stdout
            self.assertEqual(got, (B / built).read_bytes(), name)

    def test_sys_readonly(self):
        """SYS over a read-only LIONSDOS.SYS and COMMAND.COM: replaced"""
        disk = self.tmp / "b.img"
        disk.write_bytes(bytes(737280))
        mt("mformat", str(disk), "-f", "720", "::")
        old = self.tmp / "old"
        old.write_bytes(b"old")
        for name in "LIONSDOS.SYS", "COMMAND.COM":
            mt("mcopy", str(disk), old, "::" + name)
            subprocess.run(["mattrib", "-i", str(disk), "+r", "::" + name], check=True)
        with VM(self.lionsdos("sys"), b=disk, keep=True) as vm:
            vm.wait_for(">")
            screen = self.dialog(vm, ["sys b:|", ("transferred",)], 60)
        self.assertNotIn("Cannot", screen)
        for name, built in ("LIONSDOS.SYS", "lionsdos.sys"), ("COMMAND.COM", "command.com"):
            got = subprocess.run(["mtype", "-i", str(disk), "::" + name],
                                 capture_output=True, check=True).stdout
            self.assertEqual(got, (B / built).read_bytes(), name)

    def test_empty_drive(self):
        """An empty drive B: is removable for IOCTL 4408h without a disk error,
        as on MS-DOS (Norton Commander's installer asks this of A: and B:)."""
        b = self.tmp / "b.img"
        b.write_bytes(bytes(368640))
        mt("mformat", str(b), "-f", "360", "::")
        prog = self.tmp / "removabl.com"         # IOCTL 4408h for B:, prints AL or E
        prog.write_bytes(bytes.fromhex("b80844 b302 cd21 720a 0430 88c2 b402 cd21 cd20"
                                       " b245 b402 cd21 cd20"))
        img = self.lionsdos()
        mt("mcopy", str(img), prog, "::REMOVABL.COM")
        with VM(img, b=b) as vm:
            vm.wait_for(">")
            vm.cmd("eject", device="floppy1", force=True)
            screen = self.dialog(vm, ["cls|removabl|echo done|", ("done\n",)], 30)
            self.assertIn("A:\\>removabl\n0", screen)
            self.assertNotIn("Abort", screen)
            screen = self.dialog(vm, ["cls|dir b:|", ("Abort",)], 60)
            self.assertNotIn("Volume", screen)

    def test_install(self):
        """From the floppy to the hard disk without a restart in between,
        then from the hard disk."""
        disk = self.blank("disk.img")
        with VM(self.lionsdos("fdisk", "format"), disks=[disk]) as vm:
            vm.wait_for(">")
            self.dialog(vm, ["fdisk|", ("help):",), "n|", ("default p",), "|", ("First",), "|",
                             ("Last",), "|", ("help):",), "a|", ("number",), "1|",
                             ("help):",), "w|", ("C: disk",), "format c: /s /v:lionsdos|",
                             ("(Y/N)?",), "y|", ("Serial",), "cls|copy format.com c:\\|",
                             ("copied",), "dir c:|", ("free",)])
            screen = vm.screen()
        self.assertIn("Volume in drive C is LIONSDOS", screen)
        self.assertIn("FORMAT   COM", screen)
        with VM(disk, hd=True) as vm:
            vm.wait_for("C:\\>")

    def test_fdisk_busy(self):
        """No new drive letters while a file is open on one that would change:
        here FDISK's own output, going to a file on the drive it deletes."""
        disk = self.blank("disk.img")
        with VM(self.lionsdos("fdisk", "format"), disks=[disk]) as vm:
            vm.wait_for(">")
            self.dialog(vm, ["fdisk|", ("help):",), "n|", ("default p",), "|", ("First",), "|",
                             ("Last",), "|", ("help):",), "w|", ("anyway",), "y|",
                             ("C: disk",), "format c: /v:x|", ("(Y/N)?",), "y|", ("Serial",),
                             "cls|fdisk >c:\\out.txt|"])
            for keys in "d|", "1|", "w|":
                time.sleep(1)
                vm.type(keynames(keys.replace("|", "\n")))
            time.sleep(1)
            screen = self.dialog(vm, ["cls|type c:\\out.txt|", ("A:\\>",)])
        self.assertIn("The partition table has been written.", screen)
        self.assertIn("A file is open on a drive that changes.", screen)
        self.assertIn("Restart the computer", screen)

    def test_fdisk_subst(self):
        """A new partition does not take a letter SUBST uses."""
        disk = self.blank("disk.img")
        with VM(self.lionsdos("fdisk", "subst"), disks=[disk]) as vm:
            vm.wait_for(">")
            self.dialog(vm, ["subst c: a:\\|", (">",), "fdisk|", ("help):",), "n|",
                             ("default p",), "|", ("First",), "|", ("Last",), "|",
                             ("help):",), "w|", ("anyway",), "y|"], timeout=60)
            time.sleep(3)
            written = vm.screen()
            screen = self.dialog(vm, ["cls|dir /w c:|", ("bytes free",)], timeout=60)
        self.assertIn("FDISK.COM", screen)
        self.assertIn("Restart the computer", written)

    def test_largest(self):
        """The largest FAT16 partition: 2 GB, with clusters of 32 KB."""
        disk = self.tmp / "big.img"
        with disk.open("wb") as f:
            f.truncate(2200 * 1024 * 1024)
        with VM(self.lionsdos("fdisk", "format"), disks=[disk]) as vm:
            vm.wait_for(">")
            screen = self.dialog(vm, ["fdisk|", ("help):",), "n|", ("default p",), "|",
                                      ("First",), "|", ("Last",), "|", ("help):",),
                                      "a|", ("number",), "1|", ("help):",), "w|", ("C: disk",),
                                      "cls|format c: /s /v:big|", ("(Y/N)?",), "y|",
                                      ("Serial",)])
            self.assertIn("32768 bytes in each allocation unit.", screen)
            self.dialog(vm, ["cls|copy format.com c:\\|", ("copied",)])
        start = tables(disk)[0][1]
        first, size = struct.unpack_from("<II", start, 8)
        self.assertEqual(start[4], 6)
        self.assertLessEqual(size, 4194304)
        boot = disk.read_bytes()[first * 512:first * 512 + 512]
        self.assertEqual(boot[13], 64)
        fsck(self, disk, first)
        with VM(disk, hd=True) as vm:
            vm.wait_for("C:\\>")
            vm.type(keynames("dir\n"))
            vm.wait_for("FORMAT   COM")

if __name__ == "__main__":
    unittest.main()
