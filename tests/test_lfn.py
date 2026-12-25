# SPDX-License-Identifier: GPL-3.0-only
"""LFN.KMD: the long name calls of Windows 95 (INT 21h AH=71h) through
LFNTEST.COM, on a diskette whose long names mtools wrote; then what we
wrote, read by mtools and checked by fsck.fat. Without the module the calls
answer 7100h, and the kernel shows no long name as a volume label. A CD
from xorriso with Joliet's names, through ATAPI.KMD and CDEX.KMD."""
import pathlib, re, shutil, subprocess, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from reference import B, run, mt, build


def boot(tmp, module=True, shell="command.com"):
    img = tmp / ("boot.img" if module else "plain.img")
    bat = tmp / "autoexec.bat"
    bat.write_bytes(b"@echo off\r\nprompt $p$g\r\npath a:\\\r\n"
                    + (b"loadmod a:\\lfn.kmd\r\n" if module else b""))
    build(img, "720", B / "boot.bin", B / "mbr.bin",
          [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / shell, "COMMAND.COM"),
           (bat, "AUTOEXEC.BAT"), (B / "lfn.kmd", "LFN.KMD"),
           (B / "lfntest.com", "LFNTEST.COM"), (B / "loadmod.com", "LOADMOD.COM")])
    return img


def diskette(tmp, label="LFNTEST"):
    """1.44 MB: two files and a directory with long names, readme.txt in
    lower case without one (Windows NT's flags, as mtools writes it)"""
    disk = tmp / "b.img"
    disk.write_bytes(bytes(1474560))
    mt("mformat", disk, "-f", "1440", *(["-v", label] if label else []), "::")
    f = tmp / "x.txt"
    f.write_bytes(b"Long one\r\n")
    mt("mcopy", disk, f, "::A Long File Name.txt")
    mt("mmd", disk, "::My Documents")
    f.write_bytes(b"inside\r\n")
    mt("mcopy", disk, f, "::My Documents/Letter to Grandma.doc")
    mt("mcopy", disk, f, "::readme.txt")
    return disk


def mdir(disk, path="::"):
    """mtools' listing: short name, long name of each entry"""
    out = subprocess.run(["mdir", "-i", disk, path], capture_output=True,
                         text=True, check=True).stdout
    return [line for line in out.splitlines()[4:] if line[:1] not in ("", " ")]


def fsck(test, disk):
    r = subprocess.run(["fsck.fat", "-n", disk], capture_output=True, text=True)
    test.assertEqual(r.returncode, 0, r.stdout + r.stderr)
    test.assertEqual(r.stdout.count("\n"), 2, r.stdout)


class Calls(unittest.TestCase):
    def test_names(self):
        """Lists, lookups, new files and directories, renames (in place,
        to another directory, longer, only the case), deletes"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = diskette(tmp)
            out = run(boot(tmp), disk, [
                "lfntest l *", "lfntest l My Documents\\*",
                "lfntest c This is a new file.text",
                "lfntest o this is a NEW file.text",
                "lfntest m New Folder",
                "lfntest c New Folder\\Inner file name.txt",
                "lfntest h new folder", "lfntest g", "lfntest l *",
                "lfntest n Inner file name.txt^..\\Moved out and renamed.txt",
                "lfntest h ..", "lfntest g", "dir",
                "lfntest 0 my documents\\letter to grandma.doc",
                "lfntest 1 my documents\\letter to grandma.doc",
                "lfntest 2 MYDOCU~1\\LETTER~1.DOC",
                "lfntest 0 New Folder\\not there yet.txt",
                "lfntest 2 README.TXT",
                "lfntest v B:\\", "lfntest s Some long name.html", "lfntest s readme.txt",
                "lfntest a My Documents", "lfntest t",
                "lfntest c This is a new file.text2", "lfntest c This is a new file.textual",
                "lfntest l this*",
                "lfntest n README.TXT^readme.txt",
                "lfntest n readme.txt^A much much longer name for the readme file.txt",
                "lfntest d this is a new file.text2", "lfntest w *.textual",
                "lfntest r new folder", "lfntest r my documents",
                "lfntest o nothing here", "lfntest l nothing*", "lfntest h nowhere",
                "lfntest c nowhere\\x", "lfntest m a long file name.txt", "lfntest c bad:name",
                "lfntest l *"], timeout=20)
            self.assertEqual(out[0], "A Long File Name.txt|ALONGF~1.TXT|10|20\n"
                             "My Documents|MYDOCU~1|0|10\nreadme.txt||8|20")
            self.assertEqual(out[1], ".||0|10\n..||0|10\n"
                             "Letter to Grandma.doc|LETTER~1.DOC|8|20")
            self.assertEqual(out[3], "This is a new file.text")
            self.assertEqual(out[7], "New Folder")
            self.assertEqual(out[8], ".||0|10\n..||0|10\n"
                             "Inner file name.txt|INNERF~1.TXT|30|20")
            self.assertEqual(out[11], "")
            self.assertIn("MOVEDO~1 TXT        30", out[12])
            self.assertEqual(out[13:18], [
                "B:\\My Documents\\Letter to Grandma.doc",
                "B:\\MYDOCU~1\\LETTER~1.DOC",
                "B:\\My Documents\\Letter to Grandma.doc",
                "B:\\New Folder\\not there yet.txt",
                "B:\\readme.txt"])
            self.assertEqual(out[18:23], ["4006 255 260 FAT", "SOMELO~1.HTM", "README.TXT",
                                          "10", "01DA6B15A013FA40 6DBD585D32"])
            self.assertEqual(out[25], "This is a new file.text|THISIS~1.TEX|23|20\n"
                             "This is a new file.text2|THISIS~2.TEX|24|20\n"
                             "This is a new file.textual|THISIS~3.TEX|26|20")
            self.assertEqual(out[31:38], [  # not empty; and failures
                "error 0005", "error 0002", "error 0002", "error 0003", "error 0003",
                "error 0005", "error 0002"])
            self.assertEqual(out[38], "A Long File Name.txt|ALONGF~1.TXT|10|20\n"
                             "My Documents|MYDOCU~1|0|10\n"
                             "This is a new file.text|THISIS~1.TEX|23|20\n"
                             "Moved out and renamed.txt|MOVEDO~1.TXT|30|20\n"
                             "A much much longer name for the readme file.txt|AMUCHM~1.TXT|8|20")
            fsck(self, disk)
            names = [line.split(None, 5)[-1] for line in mdir(disk)]
            self.assertEqual(names[-3:], ["This is a new file.text", "Moved out and renamed.txt",
                                          "A much much longer name for the readme file.txt"])
            self.assertIn("AMUCHM~1 TXT", mdir(disk)[-1])     # no lower case left

    def test_growing(self):
        """Twenty long names in a directory: it grows by clusters, ~10 on;
        some deleted by wildcards"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = diskette(tmp)
            bat = tmp / "many.bat"
            bat.write_bytes(b"@echo off\r\nlfntest m Lots of files here\r\n"
                            b"for %%i in (01 02 03 04 05 06 07 08 09 10) do "
                            b"lfntest c Lots of files here\\File number %%i.text\r\n"
                            b"for %%i in (11 12 13 14 15 16 17 18 19 20) do "
                            b"lfntest c Lots of files here\\File number %%i.text\r\n")
            mt("mcopy", disk, bat, "::MANY.BAT")
            out = run(boot(tmp), disk, ["many", "lfntest l lots of files here\\*",
                                        "lfntest w lots of files here\\*1?.*",
                                        "lfntest l lots of files here\\*"], timeout=60)
            names = [f"File number {i:02}.text|FILENU~{i}.TEX|38|20" if i < 10 else
                     f"File number {i:02}.text|FILEN~{i}.TEX|38|20" for i in range(1, 21)]
            self.assertEqual(out[1].splitlines()[2:], names)
            self.assertEqual(out[3].splitlines()[2:], names[:9] + names[19:])
            fsck(self, disk)
            self.assertEqual(len(mdir(disk, "::Lots of files here")), 12)

    def test_without(self):
        """No module: AH=71h fails as without long names. A long name's
        entries are no volume label (DIR, VOL), also with /A"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = diskette(tmp, label=None)
            out = run(boot(tmp, module=False), disk,
                      ["vol", "dir /a", "lfntest v B:\\", "lfntest l *"], timeout=20)
            self.assertIn("Volume in drive B has no label", out[0])
            self.assertIn("ALONGF~1 TXT", out[1])
            self.assertEqual(len(out[1].splitlines()), 9)
            self.assertEqual(out[2:], ["error 7100", "error 7100"])


class Shell(unittest.TestCase):
    def test_commands(self):
        """COMMAND.COM with the module: DIR shows long names behind the short
        ones, /B and /S only them; the header, CD and the prompt the long
        path; quoted names with blanks for CD, TYPE, COPY, REN, MD, RD,
        DEL; wildcards found and merged on the long names"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = diskette(tmp)
            out = run(boot(tmp), disk, [
                "dir", 'cd "My Documents"', "cd",
                'type "letter to grandma.doc"',
                'copy "Letter to Grandma.doc" "..\\A copy of it.txt"', "cd ..",
                'ren "a copy of it.txt" "Renamed copy.txt"',
                'md "Another Folder"', 'copy "my documents\\*.*" "another folder"',
                'dir "another folder"', "ren *.txt *.bak", "dir /s /b",
                'del "another folder\\*.doc"', 'rd "another folder"',
                'ren "renamed copy.bak" ????.x', 'del "a long file name.bak"',
                "dir /b"], timeout=30)
            self.assertIn("ALONGF~1 TXT        10", out[0])
            self.assertTrue(out[0].splitlines()[4].endswith(" A Long File Name.txt"))
            self.assertTrue(out[0].splitlines()[5].endswith(" My Documents"))
            self.assertTrue(out[0].splitlines()[6].endswith(" readme.txt"))
            self.assertEqual(out[2], "B:\\My Documents")
            self.assertEqual(out[3], "inside")
            self.assertIn("1 file(s) copied", out[4])
            self.assertIn("my documents\\Letter to Grandma.doc", out[8])
            self.assertIn("Directory of B:\\Another Folder", out[9])
            self.assertIn(" Letter to Grandma.doc", out[9])
            self.assertEqual(out[11].splitlines(), [
                "B:\\A Long File Name.bak", "B:\\My Documents",
                "B:\\Renamed copy.bak", "B:\\Another Folder", "B:\\readme.bak",
                "B:\\Another Folder\\Letter to Grandma.doc",
                "B:\\My Documents\\Letter to Grandma.doc"])
            self.assertEqual(out[16].splitlines(),
                             ["My Documents", "Rena.x", "readme.bak"])
            for i in (1, 5, 6, 7, 10, 12, 13, 14, 15):
                self.assertEqual(out[i], "", (i, out[i]))
            fsck(self, disk)
            self.assertEqual(len(mdir(disk)), 3)

    def test_devices(self):
        """NUL and \\DEV\\NUL are devices with long names, too."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out = run(boot(tmp), diskette(tmp), [
                "truename nul", "truename \\dev\\con.txt", "echo x > \\dev\\nul", "type \\dev\\nul",
                "echo hello> long.name", "copy long.name con:", "cd \\dev"])
        self.assertEqual([o.strip() for o in out[:4]], ["B:/NUL", "B:/CON.TXT", "", ""])
        self.assertTrue(out[5].startswith("hello\n"), out[5])
        self.assertEqual(out[6], "Invalid directory")

    def test_deep(self):
        """A current directory of 230 characters, longer than the 127 of a
        short path: CD, CD B: and the prompt show it whole. The prompt has it
        on lines of its own, for run to see a prompt; the screen wraps it, so
        blanks are left out of the comparison."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = diskette(tmp)
            names = [f"Folder number {i} with a rather long name, to make it deep"
                     for i in range(1, 5)]
            for i in range(1, 5):
                mt("mmd", disk, "::" + "/".join(names[:i]))
            path = "B:\\" + "\\".join(names)
            self.assertEqual(len(path), 230)
            out = run(boot(tmp), disk, ["prompt $p$_B:\\$g"]
                      + ['cd "%s"' % n for n in names] + ["cd", "cd a:", "cd b:"],
                      timeout=30)
            squash = lambda s: re.sub(r"\s", "", s)
            for i in range(4):          # nothing, then the prompt's path
                self.assertEqual(squash(out[i + 1]),
                                 squash("B:\\" + "\\".join(names[:i + 1])), i)
            for i, said in ((5, path), (6, "A:\\"), (7, path)):
                self.assertEqual(squash(out[i]), squash(said + path), i)


class Lite(unittest.TestCase):
    def test_short(self):
        """CMDLITE.COM with the module loaded: short names, as MS-DOS 5's
        COMMAND.COM would see them; FOR as MS-DOS 5's, %~ left as it is"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out = run(boot(tmp, shell="cmdlite.com"), diskette(tmp), [
                "dir /b", "for %a in (*.txt) do rem %a", 'cd "My Documents"',
                "cd mydocu~1", "cd", "for /f %a in (x) do rem", "for /l %a in (1,1,2) do rem",
                "for %a in (x) do echo %~a"], timeout=30)
        self.assertEqual(out[0].splitlines(), ["ALONGF~1.TXT", "MYDOCU~1", "README.TXT"])
        self.assertIn("rem ALONGF~1.TXT", out[1])
        self.assertIn("rem README.TXT", out[1])
        self.assertEqual(out[2], "Invalid directory")
        self.assertEqual(out[3:5], ["", "B:\\MYDOCU~1"])
        self.assertEqual(out[5:7], ["Syntax error", "Syntax error"])
        self.assertTrue(out[7].endswith("\n%~a"), out[7])


def lines(outputs):
    """What the commands wrote, without the lines echo shows of FOR's"""
    return ["\n".join(l for l in o.splitlines()
                      if l and not re.match(r"B:\\[^>]*>echo ", l)) for o in outputs]


class For(unittest.TestCase):
    """FOR with Windows 2000's switches and %~ modifiers (our extension),
    long names by default and short ones with /S; batch files' %~1; a
    program started by its long name gets its short one; CD without
    quotes"""
    def disk(self, tmp):
        disk = diskette(tmp)
        f = tmp / "x.txt"
        mt("mmd", disk, "::My Documents/Sub Dir")
        f.write_bytes(b"deep\r\n")
        mt("mcopy", disk, f, "::My Documents/Sub Dir/deep.doc")
        f.write_bytes(b"; a comment\r\nfirst,second,third,fourth\r\n\r\n"
                      b"  alpha beta gamma\r\nlast line\r\n")
        mt("mcopy", disk, f, "::DATA.TXT")
        f.write_bytes(b"@echo off\r\necho [%~1][%~n1][%~x1][%~d1][%~p1][%~z1]\r\n"
                      b"echo [%~f1][%~s1][%~$PATH:2][%~$PATH:3]\r\n")
        mt("mcopy", disk, f, "::ARGS.BAT")
        mt("mcopy", disk, B / "lfntest.com", "::My Prog.com")
        return disk

    def test_long(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out = lines(run(boot(tmp), self.disk(tmp), [
                "for %f in (*.txt) do echo [%f]",
                "for /s %f in (*.txt) do echo [%f]",
                "for /d %f in (*) do echo [%f]",
                "for /r %f in (*.doc) do echo [%f]",
                'for /r "my documents" %f in (.) do echo [%f]',
                "for /l %i in (5,-2,0) do echo %i",
                "for /l %i in (-2147483647,-1,-2147483648) do echo %i",
                'for /f "tokens=2,3* delims=, " %a in (data.txt) do echo [%a][%b][%c]',
                'for /f "eol=f delims=" %a in (data.txt) do echo [%a]',
                'for /f "tokens=* skip=2" %a in (data.txt) do echo [%a]',
                'for /f "tokens=1,2" %a in ("one two three") do echo [%a][%b]',
                "for /f \"delims=\" %a in ('dir /b *.txt') do echo [%a]",
                'for /f "usebackq tokens=2" %a in (`echo x y z`) do echo [%a]',
                'for %f in ("A Long File Name.txt") do echo [%~nf][%~xf][%~zf][%~af][%~dpf]',
                'for %f in ("a long file name.txt") do echo [%~ff][%~sf][%~nxsf]',
                'args "A Long File Name.txt" lfntest.com nothing.com',
                '"My Prog" p', "My Prog", "cd my documents", "cd",
                "for %f in (.) do echo [%~ff]"], timeout=60))
            self.assertEqual(out[0].splitlines(), [
                "[A Long File Name.txt]", "[readme.txt]", "[DATA.TXT]"])
            self.assertEqual(out[1].splitlines(), [
                "[ALONGF~1.TXT]", "[README.TXT]", "[DATA.TXT]"])
            self.assertEqual(out[2].splitlines(), ["[My Documents]"])
            self.assertEqual(out[3].splitlines(), [
                "[B:\\My Documents\\Letter to Grandma.doc]",
                "[B:\\My Documents\\Sub Dir\\deep.doc]"])
            self.assertEqual(out[4].splitlines(), [
                "[B:\\My Documents\\.]", "[B:\\My Documents\\Sub Dir\\.]"])
            self.assertEqual(out[5].splitlines(), ["5", "3", "1"])
            self.assertEqual(out[6].splitlines(), ["-2147483647", "-2147483648"])
            self.assertEqual(out[7].splitlines(), [
                "[second][third][fourth]", "[beta][gamma][]", "[line][][]"])
            self.assertEqual(out[8].splitlines(), [
                "[; a comment]", "[  alpha beta gamma]", "[last line]"])
            self.assertEqual(out[9].splitlines(), ["[alpha beta gamma]", "[last line]"])
            self.assertEqual(out[10], "[one][two]")
            self.assertEqual(out[11].splitlines(), [
                "[A Long File Name.txt]", "[readme.txt]", "[DATA.TXT]"])
            self.assertEqual(out[12], "[y]")
            self.assertEqual(out[13], "[A Long File Name][.txt][10][--a------][B:\\]")
            self.assertEqual(out[14], "[B:\\a long file name.txt][B:\\ALONGF~1.TXT]"
                                      "[ALONGF~1.TXT]")
            self.assertEqual(out[15].splitlines(), [
                "[A Long File Name.txt][A Long File Name][.txt][B:][\\][10]",
                "[B:\\A Long File Name.txt][B:\\ALONGF~1.TXT][A:\\lfntest.com][]"])
            self.assertEqual(out[16], "B:\\MYPROG~1.COM")
            self.assertEqual(out[17], "Bad command or file name")
            self.assertEqual(out[18], "")
            self.assertEqual(out[19], "B:\\My Documents")
            self.assertEqual(out[20], "[B:\\My Documents]")

    def test_short(self):
        """Without the module: short names, and quotes are no quotes"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out = lines(run(boot(tmp, False), self.disk(tmp), [
                "for %f in (*.txt) do echo [%f]",
                "for /r %f in (*.doc) do echo [%f]",
                'for %a in ("a b") do echo [%a]',
                "for %f in (data.txt) do echo [%~ff][%~zf][%~sf]",
                "args data.txt"], timeout=40))
            self.assertEqual(out[0].splitlines(), [
                "[ALONGF~1.TXT]", "[README.TXT]", "[DATA.TXT]"])
            self.assertEqual(out[1].splitlines(), [
                "[B:\\MYDOCU~1\\LETTER~1.DOC]", "[B:\\MYDOCU~1\\SUBDIR~1\\DEEP.DOC]"])
            self.assertEqual(out[2].splitlines(), ['["a]', '[b"]'])
            self.assertEqual(out[3], "[B:\\data.txt][73][B:\\data.txt]")
            self.assertEqual(out[4].splitlines(), [
                "[data.txt][data][.txt][B:][\\][73]", "[B:\\data.txt][B:\\data.txt][][]"])


def joliet(tmp, *options):
    """A CD with long names in Joliet's tree (and the short ones mkisofs
    makes in the first): files, empty ones (which share their extent),
    directories found by a file in them, by their name, and empty"""
    root = tmp / "cd"
    (root / "Program Files/Some Program").mkdir(parents=True)
    (root / "Empty Folder").mkdir()
    (root / "Another Long Folder").mkdir()
    (root / "Another Long Folder/inside.txt").write_bytes(b"inside\r\n")
    (root / "Long File Name.txt").write_bytes(b"long one\r\n")
    (root / "Program Files/Some Program/readme first.txt").write_bytes(b"read me\r\n")
    (root / "DATA.DAT").write_bytes(b"x" * 5000)
    (root / "lower.txt").write_bytes(b"lower\r\n")
    (root / "empty one.txt").write_bytes(b"")
    (root / "empty two.txt").write_bytes(b"")
    (root / "Grüße.txt").write_bytes(b"gruss\r\n")
    if "-R" in options:                 # what only Rock Ridge has
        (root / ("x" * 190 + " end.txt")).write_bytes(b"long\r\n")
        (root / "time 12:30.txt").write_bytes(b"colon\r\n")
        (root / "Arrow \u2192.txt").write_bytes(b"arrow\r\n")       # not in 437
        (root / "Smile \U0001F600.txt").write_bytes(b"smile\r\n")   # past 16 bits
    iso = tmp / "j.iso"
    subprocess.run(["xorriso", "-as", "mkisofs", "-quiet", *options, "-V", "JOLIET",
                    "-o", str(iso), str(root)], check=True, capture_output=True)
    return iso


@unittest.skipUnless(shutil.which("xorriso"), "no xorriso")
class Joliet(unittest.TestCase):
    def cd(self, tmp, iso, commands):
        import test_redir
        img = test_redir.system(tmp, True, [B / "lfn.kmd", B / "lfntest.com"],
                                "atapi.kmd", True)
        bat = tmp / "AUTOEXEC.BAT"
        bat.write_bytes(b"@echo off\r\nprompt $p$g\r\npath a:\\\r\n"
                        b"LOADMOD A:\\CDEX /L:D\r\nLOADMOD A:\\LFN\r\n")
        mt("mcopy", img, "-o", bat, "::AUTOEXEC.BAT")
        disk = diskette(tmp, label=None)
        cd = ("-drive", f"file={iso},media=cdrom,if=ide,index=2,readonly=on")
        return run(img, disk, commands, timeout=60, extra=cd), disk

    def test_names(self):
        """The calls and COMMAND.COM on a Joliet CD: long names and short
        ones, paths both ways, CD, TYPE, DIR /S; COPY to a diskette keeps
        the long names; writing is denied as the old calls deny it"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out, disk = self.cd(tmp, joliet(tmp, "--norock", "-J", "-joliet-long"), [
                "lfntest l D:\\*", "lfntest v D:\\",
                "lfntest 2 D:\\program files\\some program\\readme first.txt",
                "lfntest 1 D:\\program files\\some program\\readme first.txt",
                "d:", 'cd "program files\\some program"', "cd", "lfntest 0 X",
                'type "readme first.txt"', "dir", "cd \\", "dir /s /b",
                'copy "long file name.txt" b:', "copy gr*.txt b:",
                "lfntest m D:\\New Folder", "lfntest c D:\\New File.txt",
                "lfntest r D:\\lower.txt^Lower.txt", "lfntest d D:\\lower.txt"])
            fsck(self, disk)
            names = mdir(disk)
        self.assertEqual(out[0].splitlines(), [
            "Another Long Folder|ANOTHER_|2048|10", "DATA.DAT||5000|01",
            "Empty Folder|EMPTY_FO|2048|10", "empty one.txt|EMPTY_ON.TXT|0|01",
            "empty two.txt|EMPTY_TW.TXT|0|01", "Grüße.txt|GR__E.TXT|7|01",
            "Long File Name.txt|LONG_FIL.TXT|10|01", "lower.txt|LOWER.TXT|7|01",
            "Program Files|PROGRAM_|2048|10"])
        self.assertEqual(out[1], "4006 255 260 CDFS")
        self.assertEqual(out[2], "D:\\Program Files\\Some Program\\readme first.txt")
        self.assertEqual(out[3], "\\\\D.\\A.\\PROGRAM_\\SOME_PRO\\README_F.TXT")
        self.assertEqual(out[6], "D:\\Program Files\\Some Program")
        self.assertEqual(out[7], "D:\\Program Files\\Some Program\\X")
        self.assertEqual(out[8], "read me")
        self.assertIn("Directory of D:\\Program Files\\Some Program", out[9])
        self.assertIn("README_F TXT         9", out[9])
        self.assertIn(" readme first.txt", out[9])
        self.assertIn("D:\\Another Long Folder\\inside.txt", out[11].splitlines())
        self.assertIn("D:\\Program Files\\Some Program\\readme first.txt",
                      out[11].splitlines())
        # as the old calls: MKDIR, rename, delete 41h, create 5 (as MSCDEX)
        self.assertEqual(out[14:], ["error 0041", "error 0005", "error 0041", "error 0041"])
        for name in "LONGFI~1 TXT        10", "GRÜßE    TXT         7":
            self.assertTrue(any(line.startswith(name) for line in names), names)
        self.assertTrue(any(line.endswith(" Long File Name.txt") for line in names), names)
        self.assertTrue(any(line.endswith(" Grüße.txt") for line in names), names)

    def test_rockridge(self):
        """Rock Ridge's names (with Joliet's too: they come first): exact,
        UTF-8, past Joliet's length through a continuation (CE), ":" as "_",
        what code page 437 has not as a diamond (04h)"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out, _ = self.cd(tmp, joliet(tmp, "-R", "-J"), [
                "lfntest l D:\\*", "d:", 'cd "program files\\some program"', "cd",
                'type "%s end.txt"' % ("x" * 30 + "*")])
        self.assertEqual(out[0].splitlines(), [
            "Another Long Folder|ANOTHER_|2048|10", "Arrow \x04.txt|ARROW__.TXT|7|01",
            "DATA.DAT||5000|01",
            "Empty Folder|EMPTY_FO|2048|10", "empty one.txt|EMPTY_ON.TXT|0|01",
            "empty two.txt|EMPTY_TW.TXT|0|01", "Grüße.txt|GR__E.TXT|7|01",
            "Long File Name.txt|LONG_FIL.TXT|10|01", "lower.txt|LOWER.TXT|7|01",
            "Program Files|PROGRAM_|2048|10", "Smile \x04.txt|SMILE__.TXT|7|01",
            "time 12_30.txt|TIME_12_.TXT|7|01",
            *(("x" * 190 + " end.txt|XXXXXXXX.TXT|6|01")[i:i + 80] for i in range(0, 211, 80))])
        self.assertEqual(out[3], "D:\\Program Files\\Some Program")

    def test_plain(self):
        """A CD with neither Joliet nor Rock Ridge: the short names only, as
        without LFN.KMD"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            out, _ = self.cd(tmp, joliet(tmp, "--norock"), ["lfntest l D:\\*", "d:", "dir /b"])
        self.assertIn("LONG_FIL.TXT||10|01", out[0].splitlines())
        self.assertIn("LONG_FIL.TXT", out[2].splitlines())


if __name__ == "__main__":
    unittest.main()
