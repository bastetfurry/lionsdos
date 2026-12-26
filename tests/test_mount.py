# SPDX-License-Identifier: GPL-3.0-only
"""MOUNT, IMGDISK.KMD and IMGCD.KMD: image files on a hard disk as drives.

What DOS reads from a mounted image is compared with what mtools and the ISO
9660 tools put into it, what it wrote to one with mtools and fsck."""
import pathlib, subprocess, tempfile, unittest
from reference import B, MSDOS5, run
from mkimage import build
import test_share
from test_redir import make_cd, pattern, second_cd
from test_tools import fsck
from vm import VM, XT, XT_IDE, keynames

CHS = (65, 16, 63)
PART = f"@@{CHS[2] * 512}"
AUTO = b"@echo off\r\nprompt $p$g\r\npath c:\\dos\r\n"
MODULES = ["loadmod.com", "mount.com", "imgdisk.kmd", "imgcd.kmd", "cdex.kmd", "comp.com", "fc.com", "xcopy.com",
           "chkdsk.com", "diskcopy.com", "mem.com", "lsblk.com", "cdapi.com"]


class Mount(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self.dir.name)

    def tearDown(self):
        self.dir.cleanup()

    def floppy(self, name, files, size="720"):
        """An image of a diskette with files (name: bytes)"""
        out = []
        for n, data in files.items():
            path = self.tmp / f"src-{name}-{n.replace('/', '-')}"
            path.write_bytes(data)
            out.append((path, n))
        build(self.tmp / name, size, B / "boot.bin", B / "mbr.bin", out)
        return self.tmp / name

    def disk(self, images, auto=AUTO, config=b"FILES=30\r\n", fragment=False):
        """A hard disk LionsDOS starts from, with the images (name: path)"""
        for name, data in ("AUTOEXEC.BAT", auto), ("CONFIG.SYS", config):
            (self.tmp / name).write_bytes(data)
        self.hd = self.tmp / "hd.img"
        build(self.hd, "hd", B / "boot.bin", B / "mbr.bin",
              [(path, name) for name, path in images.items()]       # first: into the gaps
              + [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                 (self.tmp / "AUTOEXEC.BAT", "AUTOEXEC.BAT"), (self.tmp / "CONFIG.SYS", "CONFIG.SYS")]
              + [(B / m, "DOS/" + m.upper()) for m in MODULES], chs=CHS, fragment=fragment)

    def run_on(self, commands, timeout=60):
        """What each command prints, on that disk"""
        blank = self.floppy("blank.img", {})
        return run(self.hd, blank, commands, timeout=timeout, pc=lambda img, **kw: VM(str(img), hd=True, **kw))

    def get(self, name, where=None):
        """A file on the hard disk, or on the image where"""
        return subprocess.run(["mcopy", "-n", "-i", str(where) if where else f"{self.hd}{PART}",
                               "::" + name, "-"], check=True, capture_output=True).stdout

    def test_disk(self):
        """A diskette image: read, written, in pieces on the disk, taken away"""
        data = pattern(200000, ord("D"))
        img = self.floppy("disk.img", {"BIG.DAT": data, "SUB/A.TXT": b"in a directory\r\n"})
        self.disk({"DISK.IMG": img}, fragment=True)
        got = self.run_on([
            "c:\\dos\\mount c:\\disk.img", "mount", "dir d: /b", "type d:\\sub\\a.txt",
            "copy d:\\big.dat c:\\copy.dat", "copy c:\\copy.dat d:\\sub\\new.dat", "del d:\\big.dat",
            "md d:\\made", "chkdsk d:", "mount d: /d", "mount", "dir d:", "mount x: /d"])
        self.assertIn("IMGDISK loaded", got[0])
        self.assertIn("D: C:DISK.IMG", got[0])
        self.assertEqual(got[1], "D: C:DISK.IMG")
        self.assertEqual(got[2].split(), ["SUB", "BIG.DAT"] if got[2].startswith("SUB") else ["BIG.DAT", "SUB"])
        self.assertEqual(got[3], "in a directory")
        self.assertIn("730,112 bytes total disk space" if "," in got[8] else "730112 bytes total", got[8])
        self.assertEqual(got[9], "")
        self.assertEqual(got[10], "No images mounted")
        self.assertIn("Invalid drive", got[11])
        self.assertIn("No image in that drive", got[12])
        self.assertEqual(self.get("COPY.DAT"), data)
        fsck(self, self.hd, CHS[2])
        out = self.tmp / "out.img"
        out.write_bytes(self.get("DISK.IMG"))
        self.assertEqual(self.get("SUB/NEW.DAT", out), data)
        self.assertEqual(sorted(subprocess.run(["mdir", "-b", "-i", str(out), "::"], capture_output=True,
                                        text=True).stdout.split()), ["::/MADE/", "::/SUB/"])
        subprocess.run(["fsck.fat", "-n", str(out)], check=True, capture_output=True)

    def test_read_only(self):
        """/RO, a read-only file; another image in the same drive; both units"""
        one = self.floppy("one.img", {"ONE.TXT": b"one\r\n"})
        two = self.floppy("two.img", {"TWO.TXT": b"two\r\n"}, "1440")
        self.disk({"ONE.IMG": one, "TWO.IMG": two, "THREE.IMG": one})
        got = self.run_on([
            "mount c:\\one.img /ro", "copy c:\\config.sys d:\\|f", "mount e: c:\\two.img", "mount",
            "type e:\\two.txt", "mount c:\\three.img", "mount d: c:\\two.img", "type d:\\two.txt",
            "mount e: /d", "attrib +r c:\\one.img", "mount e: c:\\one.img", "mount c: c:\\one.img"])
        self.assertIn("D: C:ONE.IMG, read-only", got[0])
        self.assertIn("rite protect", got[1])
        self.assertEqual(got[3], "D: C:ONE.IMG, read-only\nE: C:TWO.IMG")
        self.assertEqual(got[4], "two")
        self.assertIn("No more images", got[5])
        self.assertEqual(got[6], "D: C:TWO.IMG")
        self.assertEqual(got[7], "two")
        self.assertIn("No such free drive letter", got[11])
        self.assertEqual(self.get("ONE.IMG"), one.read_bytes())

    def test_xt(self):
        """On an 8088: a diskette image and an ISO file, read, compared and
        written"""
        data = pattern(100000, ord("X"))
        img = self.floppy("disk.img", {"BIG.DAT": data}, "360")
        iso = make_cd(self.tmp)
        hd = self.tmp / "hd.img"
        (self.tmp / "AUTOEXEC.BAT").write_bytes(AUTO)
        build(hd, "hd", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
               (self.tmp / "AUTOEXEC.BAT", "AUTOEXEC.BAT"), (img, "DISK.IMG"), (iso, "CD.ISO")]
              + [(B / m, "DOS/" + m.upper()) for m in MODULES], chs=(615, 4, 17))
        with XT(str(hd), XT_IDE) as xt:
            xt.wait_for("C:\\>", 60)
            for command, want in (("mount disk.img", "D: C:DISK.IMG"), ("copy d:\\big.dat big.dat", "1 file"),
                                  ("fc /b big.dat d:\\big.dat", "no differences"),
                                  ("copy big.dat d:\\two.dat", "1 file"), ("fc /b d:\\two.dat big.dat", "no differences"),
                                  ("chkdsk d:", "available allocation units"), ("mount cd.iso", "C:CD.ISO"),
                                  ("dir e:", "file(s)")):
                with self.subTest(command=command):
                    xt.type(keynames("cls\n"))
                    xt.run(1000)
                    xt.type(keynames(command + "\n"))
                    screen = xt.wait_for(want, 180)
                    self.assertNotIn("rror", screen)
                    xt.wait_for("C:\\>", 60)

    def test_partition(self):
        """A hard disk's image: its first partition, 16 bits"""
        big = self.tmp / "part.img"
        files = self.tmp / "file.dat"
        files.write_bytes(pattern(100000, ord("P")))
        build(big, "hd", B / "boot.bin", B / "mbr.bin", [(files, "FILE.DAT")], chs=(20, 16, 63))
        self.disk({"PART.IMG": big})
        got = self.run_on(["mount h: c:\\part.img", "comp h:\\file.dat h:\\file.dat|n",
                           "copy h:\\file.dat c:\\", "copy h:\\file.dat h:\\two.dat", "mount h: /d"])
        self.assertIn("H: C:PART.IMG", got[0])
        self.assertEqual(self.get("FILE.DAT"), files.read_bytes())
        out = self.tmp / "out.img"
        out.write_bytes(self.get("PART.IMG"))
        self.assertEqual(self.get("TWO.DAT", f"{out}{PART}"), files.read_bytes())
        fsck(self, out, CHS[2])

    def test_cd(self):
        """An ISO file, IMGCD and CDEX loaded for it; the next disc; a CD-ROM's calls"""
        iso, second = make_cd(self.tmp), second_cd(self.tmp)
        self.disk({"GAME.ISO": iso, "CD2.ISO": second}, fragment=True)
        got = self.run_on([
            "mount c:\\game.iso", "vol d:", "copy d:\\big.dat c:\\", "type d:\\dir1\\sub\\deep.txt",
            "mount c:\\cd2.iso", "mount d: c:\\cd2.iso", "vol d:", "type d:\\second.txt", "mount",
            "mount d: /d", "mount", "dir d:|f", "mount c:\\game.iso", "vol d:", "diskcopy d: c:\\again.iso|y"])
        self.assertIn("IMGCD loaded", got[0])
        self.assertIn("CDEX loaded", got[0])
        self.assertIn("D: C:GAME.ISO, read-only", got[0])
        self.assertIn("LIONSTEST", got[1])
        self.assertEqual(self.get("BIG.DAT"), (self.tmp / "cd/BIG.DAT").read_bytes())
        self.assertEqual(got[3], "deep")
        self.assertIn("There is a CD in it", got[4])
        self.assertEqual(got[5], "D: C:CD2.ISO, read-only")
        self.assertIn("SECONDCD", got[6])
        self.assertEqual(got[7], "The second disc.")
        self.assertEqual(got[10], "D: empty")
        self.assertIn("not found", got[11])
        self.assertIn("LIONSTEST", got[13])
        again = self.get("AGAIN.ISO")
        self.assertEqual(again, iso.read_bytes()[:len(again)])
        self.assertGreater(len(again), 300000)

    def test_pieces(self):
        """More pieces than the module has room for, and just enough"""
        self.disk({"DISK.IMG": self.floppy("disk.img", {"A.TXT": b"a\r\n"})}, fragment=True,
                  config=b"FILES=30\r\nMODULE=C:\\DOS\\IMGDISK.KMD /U:1 /F:16\r\n")
        got = self.run_on(["mount c:\\disk.img", "copy c:\\disk.img c:\\new.img", "mount c:\\new.img",
                           "type d:\\a.txt"])
        self.assertIn("in too many pieces", got[0])
        self.assertEqual(got[2:], ["D: C:NEW.IMG", "a"])

    @unittest.skipUnless(MSDOS5.exists(), "SHARE.EXE is MS-DOS 5's")
    def test_share(self):
        """With SHARE the file cannot go while it is mounted, but after"""
        self.disk({"DISK.IMG": self.floppy("disk.img", {}), "DOS/SHARE.EXE": test_share.share(self.tmp)},
                  auto=AUTO + b"share\r\n")
        got = self.run_on(["mount c:\\disk.img", "copy c:\\config.sys d:\\", "del c:\\disk.img|f",
                           "mount d: /d", "mount c:\\disk.img", "type d:\\config.sys", "mount d: /d",
                           "del c:\\disk.img", "dir c:\\*.img"])
        self.assertIn("Access denied", got[2])
        self.assertEqual(got[4:7], ["D: C:DISK.IMG", "FILES=30", ""])
        self.assertIn("File not found", got[8])

    def test_autoexec(self):
        """Loaded at the start, two CDs, an ISO on a mounted image"""
        iso = make_cd(self.tmp)
        img = self.floppy("disk.img", {"IN.ISO": iso.read_bytes()}, "1440")
        self.disk({"GAME.ISO": iso, "DISK.IMG": img},
                  auto=AUTO + b"loadmod c:\\dos\\imgcd /u:2\r\nloadmod c:\\dos\\cdex\r\n",
                  config=b"FILES=30\r\nMODULE=C:\\DOS\\IMGDISK.KMD /U:1\r\n")
        got = self.run_on(["mount", "mount c:\\game.iso", "mount c:\\disk.img", "mount f:\\in.iso",
                           "type e:\\readme.txt", "mount f: /d", "mount e: /d", "mount f: /d", "mount"])
        self.assertEqual(got[0], "D: empty\nE: empty")
        self.assertEqual(got[1], "D: C:GAME.ISO, read-only")
        self.assertEqual(got[2], "F: C:DISK.IMG")
        self.assertEqual(got[3], "E: F:IN.ISO, read-only")
        self.assertIn("A CD for LionsDOS", got[4])
        self.assertIn("A file is open on that drive", got[5])   # the ISO
        self.assertEqual(got[7], "")
        self.assertEqual(got[8], "D: C:GAME.ISO, read-only\nE: empty")

    def test_refused(self):
        """What is no image, or not where one can be"""
        img = self.floppy("disk.img", {"A.TXT": b"a\r\n"})
        for name, data in (("TEXT.IMG", b"no image\r\n" * 5000), ("SHORT.IMG", img.read_bytes()[:300000]),
                           ("RAW.BIN", (b"\0" + b"\xff" * 10 + b"\0" + bytes(2340)) * 40), ("EMPTY.IMG", b"")):
            (self.tmp / name).write_bytes(data)
        inner = self.floppy("outer.img", {"IN.IMG": self.floppy("in.img", {}, "360").read_bytes()})
        self.disk({"DISK.IMG": img, "OUTER.IMG": inner,
                   **{n: self.tmp / n for n in ("TEXT.IMG", "SHORT.IMG", "RAW.BIN", "EMPTY.IMG")}})
        got = self.run_on(["mount c:\\none.img", "mount c:\\text.img", "mount c:\\short.img",
                           "mount c:\\raw.bin", "mount c:\\empty.img", "copy c:\\config.sys b:\\",
                           "mount b:\\config.sys", "mount c:\\outer.img", "mount d:\\in.img",
                           "mount /x", "mount", "mount c:\\disk.img /rx", "mount/r c:\\disk.img"])
        for g, text in zip(got, ("Cannot open", "Neither an ISO", "cut off", "raw CD", "Neither an ISO",
                                 None, "must be on a hard disk", "D: C:OUTER.IMG", "on a mounted image",
                                 "MOUNT [[d:] file", "D: C:OUTER.IMG",
                                 "MOUNT [[d:] file", "E: C:DISK.IMG, read-only")):
            if text:
                self.assertIn(text, g)


if __name__ == "__main__":
    unittest.main()
