# SPDX-License-Identifier: GPL-3.0-only
"""LSBLK and DISKCOPY with whole disks (LionsDOS's own): hard disks, their
partitions and CD drives, listed, copied to image files and back. In QEMU
with two hard disks and a CD under ATAPI.KMD and CDEX.KMD; then the copies
on the host compared with what they are copies of."""
import pathlib, shutil, struct, subprocess, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from reference import B, run, mt
from mkimage import build
import test_redir

H, SP = 16, 63
CYLS = 100
FIRST = (63, 30177)                     # partition 1: start, sectors
EXT = 30240                             # the extended partition
LOGICAL = (EXT + 63, CYLS * H * SP - EXT - 63)


def chs(lba):
    c, r = divmod(lba, H * SP)
    h, s = divmod(r, SP)
    return bytes([h, s + 1 | c >> 8 << 6, c & 255])


def entry(kind, start, size, base=0, boot=0):
    return struct.pack("<B3sB3sII", boot, chs(base + start), kind,
                       chs(base + start + size - 1), start, size)


def harddisk(path):
    """49 MB: FAT16 C: (with HELLO.TXT), an extended partition with D:"""
    total = CYLS * H * SP
    data = bytearray(total * 512)
    data[446:478] = entry(4, *FIRST) + entry(5, EXT, total - EXT)
    data[510:512] = b"\x55\xaa"
    e = EXT * 512
    data[e + 446:e + 462] = entry(6, 63, LOGICAL[1], EXT)
    data[e + 510:e + 512] = b"\x55\xaa"
    path.write_bytes(data)
    for (start, size), label in (FIRST, "FIRST"), (LOGICAL, "LOGICAL"):
        mt("mformat", f"{path}@@{start * 512}", "-T", size, "-h", H, "-s", SP, "-H", start,
           "-v", label, "::")
    hello = path.with_name("hello.txt")
    hello.write_bytes(b"Hello from C:\r\n")
    mt("mcopy", f"{path}@@{FIRST[0] * 512}", hello, "::HELLO.TXT")


def small(path):
    """A 2 MB disk image: one FAT12 partition, NEW.TXT on it"""
    total = 4 * H * SP
    path.write_bytes(bytes(total * 512))
    data = bytearray(path.read_bytes())
    data[446:462] = entry(1, SP, total - SP, boot=0x80)
    data[510:512] = b"\x55\xaa"
    path.write_bytes(data)
    mt("mformat", f"{path}@@{SP * 512}", "-T", total - SP, "-h", H, "-s", SP, "-H", SP,
       "-v", "SMALL", "::")
    new = path.with_name("new.txt")
    new.write_bytes(b"A new disk.\r\n")
    mt("mcopy", f"{path}@@{SP * 512}", new, "::NEW.TXT")


def session(tmp, commands, tool="diskcopy.com"):
    """The commands on LionsDOS with the disks; returns what they printed,
    the first hard disk, the second, the CD image"""
    tmp = pathlib.Path(tmp)
    iso = test_redir.make_cd(tmp)
    hd1, hd2, img = tmp / "hd1.img", tmp / "hd2.img", tmp / "small.img"
    harddisk(hd1)
    small(img)
    mt("mcopy", f"{hd1}@@{LOGICAL[0] * 512}", img, "::SMALL.IMG")
    hd2.write_bytes(bytes(8 * H * SP * 512))
    system = test_redir.system(tmp, True, [B / "lsblk.com", B / tool], "atapi.kmd", True)
    autoexec = tmp / "AUTOEXEC.BAT"             # CDEX: the first free letter
    autoexec.write_bytes(b"@echo off\r\nprompt $p$g\r\npath a:\\\r\nLOADMOD A:\\CDEX\r\n")
    mt("mcopy", str(system), "-o", autoexec, "::AUTOEXEC.BAT")
    if tool != "diskcopy.com":
        mt("mren", str(system), "::" + tool.upper(), "::DISKCOPY.COM")
    floppy = tmp / "b.img"
    build(floppy, "720", B / "boot.bin", B / "mbr.bin", [])
    extra = ("-drive", f"file={hd1},format=raw,if=ide,index=0",
             "-drive", f"file={hd2},format=raw,if=ide,index=1",
             "-drive", f"file={iso},media=cdrom,if=ide,index=2,readonly=on")
    return run(system, floppy, commands, timeout=120, extra=extra), hd1, hd2, iso


def extract(hd, start, name, out):
    """A file of the FAT partition from sector start on"""
    mt("mcopy", f"{hd}@@{start * 512}", "::" + name, out)
    return out.read_bytes()


LISTING = """Disk     Kind              Size  Drives
#0       diskette       1440 KB  A:
#1       diskette       1440 KB  B:
#2       hard disk        49 MB
  #2:1   FAT16            14 MB  C:
  #2:2   extended         34 MB
  #2:5   FAT16            34 MB  D:
#3       hard disk      4032 KB
#4       CD-ROM          678 KB  E:"""


class WholeDisks(unittest.TestCase):
    def test_copies(self):
        """LSBLK; a CD and a partition to image files; the partition back
        (with its letter), a disk image onto the empty disk; what is refused"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out, hd1, hd2, iso = session(tmp, [
                "lsblk",
                "diskcopy e: d:\\cd.iso", "diskcopy #4 d:\\cd2.iso",
                "diskcopy #2:1 d:\\p1.img", "del c:\\hello.txt", "dir c:\\hello.txt",
                "diskcopy d:\\p1.img c:|y", "type c:\\hello.txt",
                "diskcopy d:\\small.img #3|n", "lsblk",
                "diskcopy d:\\small.img #3|y", "lsblk", "type f:\\new.txt", "vol e:",
                "diskcopy #2:5 c:\\p5.img", "diskcopy #2 d:\\all.img", "diskcopy #2:1 c:\\x.img",
                "diskcopy d:\\p1.img e:", "diskcopy #9 x.img", "diskcopy #2:2 x.img",
                "diskcopy #2:7 x.img", "diskcopy e: #3", "diskcopy #3", "diskcopy d:\\p1.img #3:1"])
            self.assertEqual(out[0], LISTING)
            self.assertIn("Copying E: to D:\\CD.ISO\n100% copied", out[1])
            self.assertIn("100% copied", out[3])
            self.assertIn("File not found", out[5])
            self.assertIn("All data on C: will be lost!\nProceed with copy (Y/N)? y\n100% copied",
                          out[6])
            self.assertEqual(out[7], "Hello from C:")
            self.assertIn("Proceed with copy (Y/N)? n", out[8])
            self.assertEqual(out[9], LISTING)
            self.assertIn("100% copied", out[10])
            self.assertEqual(out[11], LISTING.replace(
                "4032 KB\n", "4032 KB\n  #3:1   FAT12          1984 KB  F:\n"))
            self.assertEqual(out[12], "A new disk.")
            self.assertEqual(out[13], " Volume in drive E is LIONSTEST")
            self.assertEqual(out[14:], [
                "Not enough room for the image file",       # 34 MB on 15
                "The image file is on the disk copied",
                "The image file is on the disk copied",
                "A CD cannot be written",
                "No such disk or partition (LSBLK lists them)",
                "No such disk or partition (LSBLK lists them)",     # extended
                "No such disk or partition (LSBLK lists them)",
                "One side must be an image file, the other a disk",
                "One side must be an image file, the other a disk",
                "The image is larger than the disk"])

            disk = hd1.read_bytes()
            for name in "CD.ISO", "CD2.ISO":
                with self.subTest(image=name):
                    self.assertEqual(extract(hd1, LOGICAL[0], name, tmp / name), iso.read_bytes())
            p1 = extract(hd1, LOGICAL[0], "P1.IMG", tmp / "p1.img")
            self.assertEqual(len(p1), FIRST[1] * 512)
            self.assertEqual(disk[FIRST[0] * 512:sum(FIRST) * 512], p1)
            image = (tmp / "small.img").read_bytes()
            written = hd2.read_bytes()
            self.assertEqual(written[:len(image)], image)
            self.assertEqual(written[len(image):], bytes(len(written) - len(image)))

    def test_chs(self):
        """The same through INT 13h's CHS calls, as on a BIOS without its
        extensions (an XT's): a partition to a file and back"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out, hd1, _, _ = session(tmp, ["diskcopy #2:1 d:\\p1.img", "del c:\\hello.txt",
                                           "diskcopy d:\\p1.img #2:1|y", "type c:\\hello.txt"],
                                  tool="dcchs.com")
            self.assertIn("100% copied", out[0])
            self.assertEqual(out[3], "Hello from C:")
            disk = hd1.read_bytes()
            p1 = extract(hd1, LOGICAL[0], "P1.IMG", tmp / "p1.img")
            self.assertEqual(disk[FIRST[0] * 512:sum(FIRST) * 512], p1)


class OnTheXT(unittest.TestCase):
    def test_lsblk(self):
        """The IBM XT's BIOS: no AH=08h for diskette drives (their size not
        known), no hard disk, no CD; #0 copies as A: does"""
        from vm import XT, keynames
        with tempfile.TemporaryDirectory() as tmp:
            boot = pathlib.Path(tmp) / "boot.img"
            build(boot, "360", B / "boot.bin", B / "mbr.bin",
                  [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                   (B / "lsblk.com", "LSBLK.COM"), (B / "diskcopy.com", "DISKCOPY.COM")])
            with XT(str(boot), "360k") as xt:
                xt.wait_for("A:\\>")
                xt.type(keynames("cls\nlsblk\ndiskcopy #0 #0\n"))
                screen = xt.wait_for("Insert SOURCE diskette in drive A:")
        self.assertIn("Disk     Kind              Size  Drives\n"
                      "#0       diskette          ?     A:  B:\n", screen)      # one drive: both


if __name__ == "__main__":
    unittest.main()
