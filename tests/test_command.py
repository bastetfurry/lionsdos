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


if __name__ == "__main__":
    unittest.main()
