# SPDX-License-Identifier: GPL-3.0-only
"""The network redirector, INT 2Fh AH=11h: drives a program serves.

Microsoft's MSCDEX with a vendor's CD-ROM driver (OAKCDROM.SYS) on a CD made
here, on MS-DOS 5 and on LionsDOS side by side: REDIR.COM's calls one by one,
then what COMMAND.COM and the tools do with the drive. MSCDEX.EXE and
OAKCDROM.SYS come from testprograms/cdrom (never in git: MS-DOS 6.22's and
Windows 98's), the CD from xorriso. Then the same on LionsDOS with our own
driver, ATAPI.KMD or ATA8086.KMD, in place of OAKCDROM.SYS, and with our
CDEX.KMD in place of MSCDEX: CDAPI.COM and CDENT.COM for the calls of AH=15h.
"""
import concurrent.futures, pathlib, shutil, subprocess, tempfile, unittest
from reference import B, MSDOS5, ROOT, lionsdos, msdos, mt, run
from mkimage import build
import mkhsg

CD = ROOT / "testprograms/cdrom"
DRIVER, MSCDEX = CD / "OAKCDROM.SYS", CD / "MSCDEX.EXE"
HAVE = DRIVER.exists() and MSCDEX.exists() and MSDOS5.exists() and shutil.which("xorriso")
CONFIG = b"DEVICE=A:\\OAKCDROM.SYS /D:MSCD001\r\n"
MODULE = b"MODULE=A:\\%s\r\n"         # LDCDEX, the device's name
AUTOEXEC = b"@echo off\r\nprompt $p$g\r\npath a:\\\r\nMSCDEX /D:MSCD001 /L:D\r\n"


def pattern(size, seed):
    """Text that shows where in the file it is: "<seed>0000000 <seed>0000016 ..." """
    return b"".join(b"%c%07d " % (seed, i) for i in range(0, size, 9))[:size]


def make_cd(tmp, hs=False):
    """A CD with a label, directories in directories, files of many sectors;
    ISO 9660, or with hs High Sierra"""
    root = tmp / "cd"
    (root / "DIR1/SUB").mkdir(parents=True)
    (root / "DIR2").mkdir()
    (root / "README.TXT").write_bytes(b"A CD for LionsDOS's tests.\r\nSecond line.\r\n")
    (root / "BIG.DAT").write_bytes(pattern(300000, ord("B")))
    (root / "DIR1/FILE.BIN").write_bytes(pattern(10000, ord("F")))
    (root / "DIR1/SUB/DEEP.TXT").write_bytes(b"deep\r\n")
    (root / "DIR1/SUB/OTHER.TXT").write_bytes(b"other\r\n" * 400)
    iso = tmp / "test.iso"
    if hs:
        mkhsg.make(root, iso, "LIONSTEST")
    else:
        subprocess.run(["xorriso", "-as", "mkisofs", "-quiet", "-iso-level", "1", "-V",
                        "LIONSTEST", "-o", str(iso), str(root)], check=True, capture_output=True)
    return iso


def second_cd(tmp):
    """Another CD, for a second drive"""
    root = tmp / "cd2"
    (root / "SUB").mkdir(parents=True)
    (root / "SECOND.TXT").write_bytes(b"The second disc.\r\n")
    (root / "SUB/IN.TXT").write_bytes(b"in\r\n" * 700)
    iso = tmp / "second.iso"
    subprocess.run(["xorriso", "-as", "mkisofs", "-quiet", "-V", "SECONDCD", "-o", str(iso),
                    str(root)], check=True, capture_output=True)
    return iso


def system(tmp, ours, tools, atapi=None, cdex=False):
    """A system diskette with the CD-ROM driver and MSCDEX started; ours with
    the module atapi (as "atapi.kmd") in place of OAKCDROM.SYS if given, and
    with CDEX.KMD in place of MSCDEX if cdex"""
    tmp = tmp / f"{'ours' if ours else 'ms'}-{atapi}-{cdex}"
    tmp.mkdir()
    config = MODULE % atapi.upper().encode() if atapi else CONFIG
    autoexec = AUTOEXEC.replace(b"MSCD001", b"LDCDEX") if atapi else AUTOEXEC
    if cdex:
        autoexec = autoexec.replace(b"MSCDEX /D:LDCDEX", b"LOADMOD A:\\CDEX")
    files = []
    for name, data in ("CONFIG.SYS", config), ("AUTOEXEC.BAT", autoexec):
        (tmp / name).write_bytes(data)
        files.append(tmp / name)
    tools = tools + [B / atapi if atapi else DRIVER, B / "redir.com", B / "cdapi.com", B / "cdent.com"]
    tools += [B / "cdex.kmd", B / "loadmod.com"] if cdex else [MSCDEX]
    img = lionsdos(tmp, tools) if ours else msdos(tmp, tools)
    for path in files:
        mt("mcopy", str(img), "-o", path, "::" + path.name)
    return img


def side_by_side(test, commands, copied=(), atapi=None, cdex=False, theirs=None,
                 config=None, autoexec=None, hs=False, iso=None):
    """Run commands on both with the CD in D:; compare what they print and
    what B: holds afterwards, and the files named in copied (on B:, on the
    CD) on our B: with the CD's. atapi, cdex: ours with them (system).
    theirs: MS-DOS 5 with OAKCDROM.SYS and MSCDEX, or LionsDOS with that
    module and MSCDEX. config, autoexec: ours with these instead, and a
    second CD in the secondary slave. hs: the CD High Sierra; iso: that one
    instead"""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        iso = iso or make_cd(tmp, hs)
        disks = []
        for name in "theirs.img", "ours.img":
            build(tmp / name, "720", B / "boot.bin", B / "mbr.bin", [])
            disks.append(tmp / name)
        ms = system(tmp, bool(theirs), [], theirs)
        lions = system(tmp, True, [], atapi, cdex)
        cd = ("-drive", f"file={iso},media=cdrom,if=ide,index=2,readonly=on")
        if config:
            for name, data in ("CONFIG.SYS", config), ("AUTOEXEC.BAT", autoexec):
                (tmp / name).write_bytes(data)
                mt("mcopy", str(lions), "-o", str(tmp / name), "::" + name)
            cd += ("-drive", f"file={second_cd(tmp)},media=cdrom,if=ide,index=3,readonly=on")
        with concurrent.futures.ThreadPoolExecutor(2) as both:
            want = both.submit(run, ms, disks[0], commands, timeout=120, extra=cd)
            got = both.submit(run, lions, disks[1], commands, timeout=120, extra=cd)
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
        want, got = side_by_side(self, ["redir", "cdapi"])
        self.assertIn("\\\\D.\\A.\\DIR1\\FILE.BIN", got[0])     # it did run
        self.assertIn("DEEP    TXT", got[0])
        self.assertIn("LIONSTEST", got[0])

    # CDENT.COM's paths: files and directories, as they are and as the uniform
    # structure ("+"); versions, wildcards; what is not there; no CD ("-")
    ENTRIES = ["/", "!", "\\README.TXT", "+\\README.TXT", "\\readme.txt", "\\DIR1\\SUB\\DEEP.TXT",
               "+\\DIR1\\SUB", "\\DIR1.", "\\DIR1\\.", "+\\DIR1\\..", "\\README.TXT;1",
               "\\README.TXT;2", "\\README?.TXT", "\\*.TXT", "\\", "+\\", "\\.", "\\DIR1\\",
               "\\NOTHERE.TXT", "\\NO\\FILE.TXT", "\\README.TXT\\X", "\\DIR1\\..\\README.TXT",
               "\\DIR1/FILE.BIN", "README.TXT", "D:\\README.TXT", "-\\README.TXT"]

    def test_entries(self, hs=False):
        """CDEX.KMD's seldom used calls as MSCDEX's: 1506h, 1507h, 1509h,
        150Eh, and 150Fh, directory records"""
        want, got = side_by_side(self, ["cdent " + e for e in self.ENTRIES],
                                 atapi="atapi.kmd", cdex=True, hs=hs)
        self.assertIn("52 45 41 44 4D 45 2E 54 58 54", got[2])         # README.TXT
        self.assertIn(f"150F 0000 : 000{int(not hs)} ", got[2])

    def test_entries_high_sierra(self):
        self.test_entries(hs=True)

    def test_entries_long(self):
        """The same for names longer than 8.3: by the short name or the long one"""
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp) / "long"
            (root / "LONGDIRECTORY").mkdir(parents=True)
            for name in ("LONGFILENAME.TEXT", "A.C", "NOEXT", "LONGDIRECTORY/X.Y",
                         "ABCDEFGHIJKLMNOPQRSTUVWXYZ.ABC"):
                (root / name).write_text(name)
            iso = pathlib.Path(tmp) / "long.iso"
            subprocess.run(["xorriso", "-as", "mkisofs", "-quiet", "-iso-level", "3", "-V", "LONG",
                            "-o", str(iso), str(root)], check=True, capture_output=True)
            side_by_side(self, ["cdent " + e for e in (
                "\\LONGFILE.TEX", "+\\LONGFILENAME.TEXT;1", "+\\ABCDEFGH.ABC", "+\\NOEXT",
                "\\NOEXT;1", "\\A.C;1", "\\LONGDIRECTORY\\X.Y", "+\\LONGDIRE")],
                atapi="atapi.kmd", cdex=True, iso=iso)

    def test_commands(self, atapi=None, cdex=False, hs=False):
        """COMMAND.COM and the tools on the drive"""
        side_by_side(self, ["dir d:\\", "vol d:", "dir d:\\dir1", "type d:\\readme.txt",
                            "d:", "cd dir1\\sub", "cd", "dir /w", "type deep.txt", "cd \\",
                            "copy d:\\big.dat b:\\", "copy d:\\dir1\\file.bin b:\\",
                            "b:", "copy d:\\dir1\\sub\\*.txt", "dir"],
                     [("BIG.DAT", "BIG.DAT"), ("FILE.BIN", "DIR1/FILE.BIN"),
                      ("OTHER.TXT", "DIR1/SUB/OTHER.TXT")], atapi, cdex, hs=hs)

    def test_atapi(self):
        """ATAPI.KMD: MSCDEX on our driver as on OAKCDROM.SYS"""
        want, got = side_by_side(self, ["redir"], atapi="atapi.kmd")
        self.assertIn("DEEP    TXT", got[0])
        self.test_commands("atapi.kmd")

    def test_ata8086(self):
        """ATA8086.KMD, the same for an 8086: without REP INSW"""
        self.test_commands("ata8086.kmd")


    def test_cdex(self):
        """CDEX.KMD on ATAPI.KMD as MSCDEX on OAKCDROM.SYS: each call, AH=15h,
        the commands"""
        want, got = side_by_side(self, ["redir", "cdapi"], atapi="atapi.kmd", cdex=True)
        self.assertIn("DEEP    TXT", got[0])
        self.assertIn("CD001LIONSTEST", got[1])
        self.test_commands("atapi.kmd", True)

    def test_high_sierra(self):
        """A High Sierra disc, CDEX.KMD as MSCDEX: AH=15h, the commands"""
        want, got = side_by_side(self, ["cdapi"], atapi="atapi.kmd", cdex=True, hs=True)
        self.assertIn("CPYRIGHT.TXT", got[0])
        self.test_commands("atapi.kmd", True, hs=True)

    @unittest.skipUnless((BOOKSHELF := ROOT / "testprograms/BOOKSHELF.img").exists(),
                         "no testprograms/BOOKSHELF.img (Microsoft Bookshelf, 1987, raw sectors)")
    def test_bookshelf(self):
        """Microsoft Bookshelf, a High Sierra disc of 1987, as with MSCDEX"""
        with tempfile.TemporaryDirectory() as tmp:
            iso = pathlib.Path(tmp) / "bookshelf.iso"
            with open(self.BOOKSHELF, "rb") as raw, open(iso, "wb") as out:
                while sector := raw.read(2352):         # mode 1: the 2048 data bytes
                    out.write(sector[16:16 + 2048])
            want, got = side_by_side(self, ["vol d:", "dir d:\\", "dir d:\\book", "dir d:\\sampler /w",
                                            "type d:\\setup.bat", "copy d:\\readme.doc b:\\",
                                            "cd d:\\software", "cdapi"],
                                     atapi="atapi.kmd", cdex=True, iso=iso)
            self.assertIn("WORLD87  DB    8337128", got[2])

    def test_cdex_denied(self):
        """What would write to the CD, as MSCDEX on LionsDOS refuses it (its
        COMMAND.COM words it as ours does)"""
        side_by_side(self, ["md d:\\x", "rd d:\\dir2", "del d:\\readme.txt",
                            "copy b:\\nul d:\\", "ren d:\\readme.txt x", "type d:\\dir1",
                            "echo hi > d:\\new.txt", "attrib +r d:\\readme.txt",
                            "dir d:\\nothere", "cd d:\\readme.txt", "type d:\\readme.txt\\x"],
                     atapi="atapi.kmd", cdex=True, theirs="atapi.kmd")


    TWO = ["vol d:", "vol e:", "dir d:\\dir1", "dir e:\\sub", "type e:\\second.txt",
           "copy e:\\sub\\in.txt b:\\", "copy d:\\dir1\\file.bin b:\\", "cdapi"]
    START = b"@echo off\r\nprompt $p$g\r\npath a:\\\r\n"

    def test_two_units(self):
        """Two drives, two units of ATAPI.KMD, D: and E: through CDEX.KMD, as
        MSCDEX's two on OAKCDROM.SYS"""
        side_by_side(self, self.TWO, [("IN.TXT", "../cd2/SUB/IN.TXT")], "atapi.kmd", True,
                     config=b"MODULE=A:\\ATAPI.KMD\r\n",
                     autoexec=self.START + b"LOADMOD A:\\CDEX /L:D\r\n")

    def test_two_drivers(self):
        """The same with ATAPI.KMD twice, one drive each, and CDEX.KMD on both"""
        side_by_side(self, self.TWO, [("IN.TXT", "../cd2/SUB/IN.TXT")], "atapi.kmd", True,
                     config=b"MODULE=A:\\ATAPI.KMD /P:2\r\n"
                            b"MODULE=A:\\ATAPI.KMD /P:3 /D:LDCDEX2\r\n",
                     autoexec=self.START + b"LOADMOD A:\\CDEX /D:LDCDEX /D:LDCDEX2 /L:D\r\n")


if __name__ == "__main__":
    unittest.main()
