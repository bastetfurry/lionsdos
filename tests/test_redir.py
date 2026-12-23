# SPDX-License-Identifier: GPL-3.0-only
"""The network redirector, INT 2Fh AH=11h: drives a program serves.

Microsoft's MSCDEX with a vendor's CD-ROM driver (OAKCDROM.SYS) on a CD made
here, on MS-DOS 5 and on LionsDOS side by side: REDIR.COM's calls one by one,
then what COMMAND.COM and the tools do with the drive. MSCDEX.EXE and
OAKCDROM.SYS come from testprograms/cdrom (never in git: MS-DOS 6.22's and
Windows 98's), the CD from xorriso. Then the same on LionsDOS with our own
driver, ATAPI.KMD or ATA8086.KMD, in place of OAKCDROM.SYS.
"""
import concurrent.futures, pathlib, shutil, subprocess, tempfile, unittest
from reference import B, MSDOS5, ROOT, lionsdos, msdos, mt, run
from mkimage import build

CD = ROOT / "testprograms/cdrom"
DRIVER, MSCDEX = CD / "OAKCDROM.SYS", CD / "MSCDEX.EXE"
HAVE = DRIVER.exists() and MSCDEX.exists() and MSDOS5.exists() and shutil.which("xorriso")
CONFIG = b"DEVICE=A:\\OAKCDROM.SYS /D:MSCD001\r\n"
MODULE = b"MODULE=A:\\%s /D:MSCD001\r\n"
AUTOEXEC = b"@echo off\r\nprompt $p$g\r\npath a:\\\r\nMSCDEX /D:MSCD001 /L:D\r\n"


def pattern(size, seed):
    """Text that shows where in the file it is: "<seed>0000000 <seed>0000016 ..." """
    return b"".join(b"%c%07d " % (seed, i) for i in range(0, size, 9))[:size]


def make_cd(tmp):
    """A CD with a label, directories in directories, files of many sectors"""
    root = tmp / "cd"
    (root / "DIR1/SUB").mkdir(parents=True)
    (root / "DIR2").mkdir()
    (root / "README.TXT").write_bytes(b"A CD for LionsDOS's tests.\r\nSecond line.\r\n")
    (root / "BIG.DAT").write_bytes(pattern(300000, ord("B")))
    (root / "DIR1/FILE.BIN").write_bytes(pattern(10000, ord("F")))
    (root / "DIR1/SUB/DEEP.TXT").write_bytes(b"deep\r\n")
    (root / "DIR1/SUB/OTHER.TXT").write_bytes(b"other\r\n" * 400)
    iso = tmp / "test.iso"
    subprocess.run(["xorriso", "-as", "mkisofs", "-quiet", "-iso-level", "1", "-V", "LIONSTEST",
                    "-o", str(iso), str(root)], check=True, capture_output=True)
    return iso


def system(tmp, ours, tools, atapi=None):
    """A system diskette with the CD-ROM driver and MSCDEX started; ours with
    the module atapi (as "atapi.kmd") in place of OAKCDROM.SYS if given"""
    files = []
    for name, data in ("CONFIG.SYS", MODULE % atapi.upper().encode() if atapi else CONFIG), ("AUTOEXEC.BAT", AUTOEXEC):
        path = tmp / ("ours" if ours else "ms") / name
        path.parent.mkdir(exist_ok=True)
        path.write_bytes(data)
        files.append(path)
    if ours:
        img = lionsdos(tmp, tools + [B / atapi if atapi else DRIVER, MSCDEX,
                                     B / "redir.com"])
    else:
        img = msdos(tmp, tools + [DRIVER, MSCDEX, B / "redir.com"])
    for path in files:
        mt("mcopy", str(img), "-o", path, "::" + path.name)
    return img


def side_by_side(test, commands, copied=(), atapi=None):
    """Run commands on both with the CD in D:; compare what they print and
    what B: holds afterwards, and the files named in copied (on B:, on the
    CD) on our B: with the CD's. atapi: ours with that module"""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        iso = make_cd(tmp)
        disks = []
        for name in "theirs.img", "ours.img":
            build(tmp / name, "720", B / "boot.bin", B / "mbr.bin", [])
            disks.append(tmp / name)
        ms, lions = system(tmp, False, []), system(tmp, True, [], atapi)
        cd = ("-drive", f"file={iso},media=cdrom,if=ide,index=2,readonly=on")
        with concurrent.futures.ThreadPoolExecutor(2) as both:
            want = both.submit(run, ms, disks[0], commands, timeout=60, extra=cd)
            got = both.submit(run, lions, disks[1], commands, timeout=60, extra=cd)
            want, got = want.result(), got.result()
        for command, w, g in zip(commands, want, got):
            with test.subTest(command=command):
                test.assertEqual(g, w)
        listing = [subprocess.run(["mdir", "-/", "-b", "-i", str(d), "::"], capture_output=True,
                                  text=True).stdout for d in disks]
        test.assertEqual(listing[1], listing[0])
        for name, source in copied:
            with test.subTest(copied=name):
                subprocess.run(["mcopy", "-n", "-i", str(disks[1]), "::" + name, str(tmp / "got")],
                               check=True)
                test.assertEqual((tmp / "got").read_bytes(), (tmp / "cd" / source).read_bytes())
                (tmp / "got").unlink()
        return want, got


@unittest.skipUnless(HAVE, "no MSCDEX.EXE and OAKCDROM.SYS in testprograms/cdrom, or no xorriso")
class Redirector(unittest.TestCase):
    def test_calls(self):
        """Each call on its own: what it returns, its errors"""
        want, got = side_by_side(self, ["redir"])
        self.assertIn("\\\\D.\\A.\\DIR1\\FILE.BIN", got[0])     # it did run
        self.assertIn("DEEP    TXT", got[0])
        self.assertIn("LIONSTEST", got[0])

    def test_commands(self, atapi=None):
        """COMMAND.COM and the tools on the drive"""
        side_by_side(self, ["dir d:\\", "vol d:", "dir d:\\dir1", "type d:\\readme.txt",
                            "d:", "cd dir1\\sub", "cd", "dir /w", "type deep.txt", "cd \\",
                            "copy d:\\big.dat b:\\", "copy d:\\dir1\\file.bin b:\\",
                            "b:", "copy d:\\dir1\\sub\\*.txt", "dir"],
                     [("BIG.DAT", "BIG.DAT"), ("FILE.BIN", "DIR1/FILE.BIN"),
                      ("OTHER.TXT", "DIR1/SUB/OTHER.TXT")], atapi)

    def test_atapi(self):
        """ATAPI.KMD: MSCDEX on our driver as on OAKCDROM.SYS"""
        want, got = side_by_side(self, ["redir"], atapi="atapi.kmd")
        self.assertIn("DEEP    TXT", got[0])
        self.test_commands("atapi.kmd")

    def test_ata8086(self):
        """ATA8086.KMD, the same for an 8086: without REP INSW"""
        self.test_commands("ata8086.kmd")


if __name__ == "__main__":
    unittest.main()
