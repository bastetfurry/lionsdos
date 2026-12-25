# SPDX-License-Identifier: GPL-3.0-only
"""COMMAND.COM's edges, compared with MS-DOS 5's: the same commands give the
same screen, and the work disk ends up the same. Wording may differ: MS-DOS
says "Content of destination lost" three times, we once."""
import pathlib, re, sys, tempfile, time, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from vm import VM, keynames


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    files = {
        "A.TXT": b"aaa\r\n",
        "B.TXT": b"bbb\r\n",
        "EOF.TXT": b"eof\r\n\x1a",
        # bytes 256 on of an overlong line are no command of their own
        "LONG.BAT": b"@rem " + b"x" * 251 + b"echo SPLIT\r\necho after\r\n",
        "TWO.BAT": b"@echo off\r\necho one\r\necho two\r\n",
        "REMOFF.BAT": b"@echo off\r\nrem > d.txt\r\nrem text>e.txt\r\nrem < nofile.txt\r\n"
                      b"echo after\r\n",
        "REMON.BAT": b"rem > f.txt\r\nrem text >> g.txt\r\n",
        # memory from the top from now on (AX=5801h BX=2), for whatever follows
        "LAST.COM": bytes.fromhex("B80158 BB0200 CD21 CD20"),
        "CT.BAT": b"@echo off\r\nctty nul > out.txt\r\necho hidden\r\nctty con\r\necho shown\r\n",
        "PIPE.BAT": b"@echo off\r\ntype a.txt | find \"a\"\r\ntype b.txt | find \"b\"\r\n",
        # MS-DOS says other things here; only ours is checked, to survive
        "OURS.BAT": b"@echo off\r\n"
                    b"for %%a in (" + b"a" * 60 + b") do echo %%a %%a %%a %%a %%a\r\n"
                    b"for %%a in (" + b"a" * 100 + b") do echo " + b"%%a" * 30 + b"\r\n"
                    b"copy " + b"y" * 150 + b" " + b"z" * 150 + b"\r\n"
                    b"copy a" + b"+a" * 100 + b"\r\n"
                    b"echo still here\r\n",
        # lines that grow past every buffer
        "OVER.BAT": b"@echo off\r\n"
                    b"type " + b"x" * 200 + b"\r\n"
                    b"call two " + b"q" * 200 + b"\r\n"
                    b"dir " + b"d" * 140 + b"\r\n"
                    b"echo still here\r\n",
        "ECHOS.BAT": b"echo.on\r\necho.off\r\necho\r\necho off \r\necho\r\necho on\r\necho\r\n",
        # INT 2Eh from a batch file, and a batch file it stops
        "IN.BAT": b"@echo off\r\na:int2e echo from batch\r\necho after\r\n",
        "P.BAT": b"@echo off\r\npause\r\necho not stopped\r\n",
        "Q.BAT": b"@echo off\r\na:int2e p\r\necho outer goes on\r\n",
        # an extension is the whole of it, not its first letter; and for
        # EXECUTEWITH: a script, a handler that shows its arguments
        "X.BAS": b"x\r\n",
        "X.CMD": bytes.fromhex("B8004C CD21"),
        "HI.LUA": b"print\r\n",
        "NOTE.TXT": b"note\r\n",
        "SHOW.BAT": b"@echo off\r\necho got %1 %2 %3 %4\r\n",
    }
    for name, data in files.items():
        f = path.with_name("x")
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


COPY = ["copy a.txt+*.txt all.txt", "type all.txt", "copy *.txt cat.txt", "type cat.txt",
        "copy b.txt+a.txt a.txt", "type a.txt", "copy .\\b.txt+eof.txt b.txt", "type b.txt",
        "copy eof.txt+eof.txt e2.txt", "type e2.txt", "copy a.txt /y c.txt", "dir /b"]

BATCH = ["over", "long", "two > out.txt", "type out.txt", "two | find \"one\"", "type a.txt | find \"a\" | find \"a\"", "command /c pipe | find \"a\"", "dir /b /a", "dir /b *.xyz", "ct", "type out.txt", "< nofile", "> made.txt", ">> made.txt", "dir /b made.txt",
         "> made.txt echo hi", "type made.txt", "echo x < nofile", "for %", "for %a", "for % in (x) do echo y",
         "echos",
         "if errorlevel 256 echo yes", "if errorlevel foo echo yes",
         "if errorlevelxyz 0 echo yes", "if errorlevel 0 echo yes",
         "date 257-257-2026|", "date 2-30-2026|", "time 300:15|", "time 25:00|",
         "time 12:30:61|", "ren *.txt *.bak", "dir /b"]


def wording(text):
    text = re.sub(r"(Content of destination lost before copy\n)+", r"\1", text)
    text = re.sub(r"Microsoft\(R\) MS-DOS\(R\) Version 5.00\n *\(C\)Copyright.*", "", text)
    return text.replace("Invalid switch -  /", "Invalid switch - /")


@unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
class Command(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["FIND.EXE"], ["find"], normalize=wording)

    def test_lastfit(self):
        """A program took a block at the top of memory and ended: its header
        stays in TRANS's place, which RES must not load over."""
        lastfit = reference.B / "lastfit.com"
        reference.compare(self, disk, ["a:lastfit", "a:lastfit", "a:lastfit"],
                          [lastfit], [lastfit])

    def test_overlong(self):
        """Lines longer than any buffer do no harm."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.lionsdos(tmp, []), work, ["ours", "echo alive"])
        self.assertIn("still here", out[0])
        self.assertEqual(out[1], "alive")

    def test_break_leaks(self):
        """Ctrl-C in the middle of TYPE and COPY, again and again: no file
        stays open, no memory stays taken."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            big = tmp / "BIG.TXT"
            big.write_bytes(b"".join(b"line %d of a long file\r\n" % i for i in range(4000)))
            boot = reference.lionsdos(tmp, [big, "mem"])
            with VM(boot) as vm:
                vm.wait_for("A:\\>")
                for command in ["type big.txt", "copy big.txt con"] * 12:
                    vm.type(keynames("cls\n" + command + "\n"))
                    time.sleep(0.4)
                    vm.type("ctrl+c")
                    reference.settle(vm)
                vm.type(keynames("cls\ntype autoexec.bat\nmem\n"))
                screen = vm.wait_for("largest", 30)
        self.assertNotIn("not found", screen)
        self.assertNotIn("Too many", screen)
        return screen

    def test_copy(self):
        self.compare(COPY)

    def test_batch(self):
        self.compare(BATCH)

    def test_dir(self):
        """Paths that are not there, and /A with attributes."""
        reference.compare(self, disk, [
            "dir \\nodir\\*.*", "dir nodir\\x\\y", "dir /b \\nodir\\*.*", "dir /b *.xyz",
            "attrib +h a.txt", "attrib +r b.txt", "md sub", "dir /a:h", "dir /ah /b",
            "dir /a-d /b", "dir /a:-h-d /b", "dir /ad", "dir /a /b", "dir /a:r /w",
            "dir /a:s", "dir /a:-a",
            "for %%a in (%s) do copy b.txt f%%a.x > nul" % " ".join(map(str, range(1, 36))),
            "dir /p|!x|!x", "dir /b /p|!x|!x", "dir /w /p"],
            ["FIND.EXE", "ATTRIB.EXE"], ["find", "attrib"],
            normalize=wording)

    def test_dir_tree(self):
        """DIR /S: subdirectories by name, not into hidden ones, a header only
        where something is listed (also with /A), full names with /B."""
        reference.compare(self, disk, [
            r"md p", r"md q", r"md p\p1", r"md p\p2", r"md p\p1\x", r"copy a.txt p",
            r"copy a.txt p\p1", r"copy a.txt q", r"copy b.txt p\p1\x\x.txt", r"md sub",
            r"md sub\deep", r"md empty", r"copy a.txt sub", r"attrib +h q",
            r"dir /s a.txt", r"dir /s /b", r"dir /s x.txt", r"dir /s /b x.txt", r"dir p /s",
            r"dir p /s /w", r"dir /s *.zzz", r"dir /s /b *.zzz", r"dir /s /ad /b",
            r"dir p\p1\*.* /s", r"cd p", r"dir /s /b", r"dir /a /s /b", r"dir b:\sub /s",
            r"dir /s /ah"],                         # (the minute may change meanwhile)
            ["ATTRIB.EXE"], ["attrib"],
            normalize=lambda text: re.sub(r" [ \d]\d:\d\d[ap]\b", " time", wording(text)))

    def test_int2e(self):
        """A program hands lines to the shell with INT 2Eh. MS-DOS 5 loses
        the caller's DTA after some commands and its INT 23h always; ours
        keeps both."""
        int2e, clobber = reference.B / "int2e.com", reference.B / "clobber.com"
        kept = lambda text: text.replace("DTA lost", "kept").replace(
            "INT 23h changed", "INT 23h kept")
        _, ours = reference.compare(self, disk, [
            "a:int2e echo hello", "a:int2e set ZZ=1", "set", "a:int2e two",
            "a:int2e dir /b a.txt", "a:int2e nosuch", "a:int2e", "a:int2e exit",
            "a:int2e copy a.txt c.txt", "a:int2e cd \\nodir", "a:int2e a:clobber",
            "echo alive"],
            [int2e, clobber], [int2e, clobber], normalize=kept)
        for out in ours:
            self.assertNotIn("lost", out)
            self.assertNotIn("changed", out)

    def test_int2e_ours(self):
        """Where MS-DOS 5 goes wrong: called from a batch file, it runs the
        rest of that first; called again from a program it started, it
        returns to the wrong one. Ours runs the line, then the batch file
        goes on; the second call is refused with AX=FFFFh, as is one from a
        program that owns the memory of COMMAND's transient part. Ctrl-C
        stops only the batch files the line started."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.lionsdos(tmp, [reference.B / "int2e.com"]), work, [
                "in", "a:int2e a:int2e echo nested", "a:int2e p|!<ctrl+c>|y",
                "q|!<ctrl+c>|y", "a:int2e *echo not run", "echo alive"])
        report = "AX=0000\nkept\nPSP kept\nINT 23h kept\nHandle kept"
        self.assertEqual(out[0], "from batch\n" + report + "\nafter")
        self.assertEqual(out[1], report.replace("0000", "FFFF") + "\n" + report)
        for text in out[2:4]:
            self.assertIn("Terminate batch job", text)
            self.assertNotIn("not stopped", text)
            self.assertIn(report, text)
        self.assertIn(report + "\nouter goes on", out[3])
        self.assertEqual(out[4], report.replace("0000", "FFFF"))
        self.assertEqual(out[5], "alive")

    def test_truename(self):
        reference.compare(self, disk, [
            "truename", "truename a.txt", "truename x\\..\\y.z", "truename c:", "truename b:",
            "truename *.txt", "truename f?.*", "truename a:\\q\\w", "truename z:\\", "truename ..\\..",
            "truename a.txt b.txt", "truename /x", "truename a.txt /x", "truename averylongname.extension",
            "truename > t", "type t", "truename .", "truename a:.", "truename a.txt,", "md d",
            "subst e: b:\\d", "truename e:x", "truename e:", "truename e:\\x\\y"],
            ["SUBST.EXE"], ["subst"], normalize=wording)

    def test_devices(self):
        """A device's full name is "B:/NUL", but only without a path; \\DEV\\NUL
        is one, whether there is a \\DEV or not; COPY takes "CON:", others do
        not."""
        names = ("nul b:nul \\nul nul.txt con aux prn com1 lpt3 clock$ config$ nul\\x nul\\ \\nul\\ nodir\\nul "
                 "\\dev\\nul \\dev\\con.x b:\\dev\\nul dev\\con .\\nul nu? nul* a:nul a:\\x\\nul nullx nul: xyz: "
                 "nul.x.y d.x.y d.x.y\\z").split()
        reference.compare(self, disk, [
            *("truename " + n for n in names), "type nul:", "type d.x.y", "copy a.txt nul:", "copy a.txt con:",
            "copy a.txt prn:", "copy con: q.txt|hello|!<ctrl+z>|", "type q.txt", "copy a.txt+con: r.txt|x|!<ctrl+z>|",
            "copy z:a.txt x", "copy a.txt z:", "dir z:", "echo x > \\dev\\nul", "type \\dev\\nul",
            "copy a.txt \\dev\\con", "type \\dev\\a.txt", "if exist \\dev\\nul echo yes", "dir nul", "md dev",
            "truename \\dev\\nul", "truename \\dev\\dev\\nul", "truename \\dev\\\\nul", "cd dev", "truename nul",
            "truename .\\nul", "copy a.txt nul", "cd nul", "md nul", "rd nul", "cd \\", "ren a.txt nul", "ren nul a.x",
            "rd dev", "cd \\dev", "copy a.txt \\dev", "dir \\dev /b", "type \\dev"], [], [], normalize=wording)

    def test_errors(self):
        """The errors of ten calls for a name (tests/progs/doserr.asm): one no
        file can have is a missing path for some and a missing file for others."""
        tool = [reference.B / "doserr.com"]
        reference.compare(self, disk, ["md sub", *("a:doserr " + n for n in (
            r"d.x.y sub\d.x.y sub\d.x.y\z d.x.y\z b:d.x.y nodir\d.x.y sub\nul.x.y a..b a. sub\.. d.x. a:b.c:d sub\x:y "
            r".x sub\.x new x?.y.z sub\ z:x z:x.y.z nul \nul \dev\nul sub\nul nodir\nul a.txt a.txt work b:\ sub nodir\x"
            ).split()), "a:doserr"], tool, tool)

    def test_del(self):
        """/P asks for each file, and what is wrong is said before anything
        goes."""
        reference.compare(self, disk, [
            "del ?.txt /p|!n|!y", "dir /b *.txt", "del a.txt/p|!y", "del nothing /p", "copy eof.txt c.txt",
            "copy eof.txt c2.txt", "copy eof.txt c3.txt", "del c*.txt /p|!n|!<ctrl+c>", "dir /b *.txt",
            "attrib +r c.txt", "del c.txt /p|!y", "md d", "copy c2.txt d\\x", "copy c2.txt d\\y",
            "del d /p|!n|!y", "dir /b d", "del /q c2.txt", "del c2.txt /px", "del /p", "del c2.txt c3.txt",
            "del c2.txt /p c3.txt", "del c2.txt /p/p", "dir /b"],
            ["ATTRIB.EXE"], ["attrib"], normalize=wording)

    def test_del_first(self):
        """/P before the name (ours: MS-DOS 5 says "File not found"), and
        any other key asks again."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.lionsdos(tmp, []), work, ["del /p a.txt|!x|!y", "dir /b a.txt"])
        self.assertEqual(out[0].count("B:\\A.TXT,    Delete (Y/N)?"), 2)
        self.assertEqual(out[1], "")

    def test_direxist(self):
        """IF DIREXIST A:\\ (ours) is false without a disk that can be read,
        and nobody is asked; everything else is, as before."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work, empty, blank = (tmp / n for n in ("work.img", "empty.img", "blank.img"))
            disk(work)
            empty.write_bytes(bytes(737280))
            mt("mformat", str(empty), "-f", "720", "::")
            blank.write_bytes(bytes(737280))
            ask = "if direxist a:\\ echo yes"
            out = reference.run(reference.lionsdos(tmp, []), work, [
                ask, "echo out|@A=-", ask, "if not direxist a:\\ echo no", "if direxist a:\\x echo yes",
                "dir a:|!a", "echo in|@A=empty", ask, "if direxist a: echo yes", "if direxist a:\\x echo yes",
                "echo in|@A=blank", ask, "echo in|@A=boot", ask, "if direxist z:\\ echo yes",
                "if direxist b:\\a.txt echo yes"], media={"empty": empty, "blank": blank})
        self.assertEqual([out[i] for i in (0, 2, 3, 4, 7, 8, 9, 11, 13, 14, 15)],
                         ["yes", "", "no", "", "yes", "yes", "", "", "yes", "", ""], out)
        self.assertIn("Abort, Retry", out[5])

    def test_rem(self):
        """REM does nothing, but its line's redirections and pipes work, as
        in MS-DOS 5: "REM > X" empties X, a missing file for < is an error,
        a pipe's other side runs. In batch files too."""
        reference.compare(self, disk, ["rem > a.txt", "rem hi there>b.txt", "rem >> c.txt",
                                       "rem>h.txt", "rem < nofile.txt", "rem < eof.txt",
                                       "rem | echo yes", "rem <-- a note", "rem -->", "rem>",
                                       "rem > nodir\\x.txt", "remoff", "remon"], [], [])

    def test_extensions(self):
        """Only .COM, .EXE and .BAT run, by their whole extension."""
        reference.compare(self, disk, ["x.bas", "x.cmd", "x", "two.bat"], [], [])

    def test_executewith(self):
        """EXECUTEWITH (ours): files with these extensions run with the
        program named for them, given the file's full path and then its
        arguments. Looked for after .COM, .EXE and .BAT, in each directory
        of PATH too; a program found so is not itself run that way."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            sub = tmp / "INPATH.TXT"
            sub.write_bytes(b"in path\r\n")
            out = reference.run(reference.lionsdos(tmp, [sub]), work, [
                "set EXECUTEWITH=%EXECUTEWITH%;;txt,show /q;LUA,show;BAS,nosuch;long,show;xyz",
                "note 1 2", "NOTE.Txt 3", "hi", "inpath", "x", "a:\\inpath", "hi.lua",
                "set EXECUTEWITH=LUA,hi", "hi", "set EXECUTEWITH=", "hi", "note"])
        self.assertEqual(out[1:8], ["got /q B:\\NOTE.TXT 1 2", "got /q B:\\NOTE.TXT 3",
                                    "got B:\\HI.LUA", "got /q A:\\INPATH.TXT",
                                    "Bad command or file name", "got /q A:\\INPATH.TXT",
                                    "got B:\\HI.LUA"])
        self.assertEqual(out[9:], ["Bad command or file name", "",
                                   "Bad command or file name", "Bad command or file name"])

    def test_last_fit(self):
        """A program left the strategy at last fit: a new COMMAND still finds
        memory below its TRANS, which lies at the top."""
        self.compare(["last", "command /e:2048", "echo inner", "set", "exit",
                      "command /c echo once"])

    def test_last_fit_batch(self):
        """The same for batch files, which MS-DOS 5 cannot do: after one it
        halts with "Cannot load COMMAND"."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            out = reference.run(reference.lionsdos(tmp, []), work, [
                "last", "two", "command /e:2048", "two", "exit", "command /c two",
                "for %a in (x y) do echo %a", "echo alive"])
        self.assertEqual(out[1:], ["one\ntwo", "", "one\ntwo", "", "one\ntwo",
                                   "B:\\>echo x\nx\n\nB:\\>echo y\ny", "alive"])



class Lite(Command):
    """All of the above with CMDLITE.COM as COMMAND.COM"""
    def setUp(self):
        reference.SHELL = "cmdlite.com"
        self.addCleanup(setattr, reference, "SHELL", "command.com")


if __name__ == "__main__":
    unittest.main()
