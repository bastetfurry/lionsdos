# SPDX-License-Identifier: GPL-3.0-only
"""SUBST, JOIN, ASSIGN and APPEND, compared with MS-DOS 5's: the same
commands give the same screen, and the work disk ends up the same.

ASSIGN's errorlevel is left out: MS-DOS's leaves any number. Nothing goes
beyond E:, MS-DOS's LASTDRIVE without CONFIG.SYS (ours is H:)."""
import pathlib, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

B = reference.B
TOOLS = ["SUBST.EXE", "JOIN.EXE", "ASSIGN.COM", "APPEND.EXE"]


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    for d in ["SUB", "SUB/DEEP", "EMPTY", "DATA"] + [LONG[:i] for i in range(4, 50, 9)] + [
            LONG + "/FF", LONG + "/FFFFFFFF", LONG + "/FFFFFFFF/GGGGGGGG"]:
        mt("mmd", str(path), "::" + d)
    f = path.with_name("x")
    f.write_bytes(b"hello\r\n")
    for name in ["ROOT.TXT", "SUB/S.TXT", "SUB/DEEP/D.TXT", "DATA/FIND.ME"]:
        mt("mcopy", str(path), f, "::" + name)


LONG = "LONG/AAAAAAAA/BBBBBBBB/CCCCCCCC/DDDDDDDD/EEEEEEEE"  # 49 characters


def el(commands):
    """Each command, then whether it gave an errorlevel"""
    return [c for command in commands for c in (command, "if errorlevel 1 echo EL")]


SUBST = el(["subst", "subst e: b:\\sub", "subst"]) + [
    "dir e:", "e:", "cd", "cd deep", "cd", "dir", "cd ..", "cd ..", "cd", "b:", "cd e:",
    "type e:\\deep\\d.txt", "copy root.txt e:", "dir /b e:\\", "vol e:"] + el([
    "subst e: b:\\data", "subst g: b:\\data\\find.me", "subst f: b:\\nodir",
    "subst e: /d", "subst", "subst e: /d", "subst q: b:\\sub", "subst b: b:\\sub",
    "subst e: b:\\", "subst", "subst e: /d", "subst e: sub", "subst", "subst e: /d",
    "subst x", "subst e: b:\\sub extra", "subst e:", "subst e:b:\\sub", "subst e: b:\\sub\\",
    "subst e: b:\\x\\y", "subst e: B:\\Sub\\Deep", "subst", "subst e: /D x",
    "subst e: b:\\sub/deep", "subst e: ..", "subst e: nul", "subst e: b:\\*.*",
    "subst e: b:\\su?", "subst e: b:\\sub\\deep\\..\\..\\..", "subst e: /x"]) + [
    "e:", "subst e: /d", "b:"] + el(["subst e: /d", "subst e: /d", "subst e:/d",
                                     "subst e: \"b:\\sub\"", "subst", "subst e: /d"]) + [
    "cd \\" + LONG.replace("/", "\\")] + el([            # past what a drive's path holds
    "subst e: b:ffffffff\\gggggggg", "subst e: b:ffffffff\\gggggggg\\hhhhhhhh\\iiiiiiii",
    "subst e: b:ff", "subst", "subst e: /d"]) + ["cd \\"]

JOIN = el(["join", "join b: a:\\mnt"]) + ["a:"] + el(["join b: a:\\mnt", "join"]) + [
    "dir /b a:\\mnt", "dir b:", "cd mnt", "cd", "cd sub", "cd", "dir /b", "type s.txt", "t /F s.txt",
    "cd \\", "md a:\\mnt\\new", "dir /b a:\\mnt", "copy a:\\mnt\\root.txt a:\\mnt\\data\\r2.txt",
    "t /J b", "join b: /d", "t /J b", "join", "dir /b b:\\", "dir /b a:\\mnt"] + el([
    "join b: a:\\command.com", "join b: a:\\", "join b: a:\\autoexec.bat\\x"]) + [
    "md a:\\full", "copy a:\\autoexec.bat a:\\full"] + el([
    "join b: a:\\full", "join b: a:\\x\\y", "join e: a:\\x", "join b: a:\\x\\",
    "join b:  a:x", "join", "join b: a:\\x", "join b: /d", "join b: a:\\x extra",
    "join b: /d x", "join b:/d", "join b: /x", "join"]) + ["b:"]

ASSIGN = ["assign /status", "assign b=a", "assign /status", "dir /b *.bat", "cd",
          "md newdir", "cd newdir", "cd", "cd a:", "cd \\", "dir /b a:\\newdir",
          "rd a:\\newdir", "assign", "assign /status", "dir /b", "assign a=b c=d",
          "assign /status", "assign b=e", "assign b=a b=b", "assign /status", "assign B = A",
          "assign /status", "assign", "assign b: = a:", "assign /s", "assign", "assign b=a /status",
          "assign /S", "assign", "assign /stat", "assign /statusx", "assign b", "assign =a",
          "assign b==a", "assign b=", "assign 2=a", "assign b:a", "assign x", "assign /x",
          "assign a=b,b=a", "dir /b a:"]

APPEND = ["append", "append", "append sub;nodir", "append", "type s.txt",
          "append b:\\data", "t /F find.me", "t /F s.txt", "t /F b:\\sub\\find.me",
          "type nodir\\find.me", "copy find.me x.txt", "append /x", "dir find.me",
          "copy find.me y.txt", "cd sub", "t /F find.me", "dir *.me", "cd \\", "append /x:off",
          "dir find.me", "copy find.me z.txt", "append /path:off /x:on", "append",
          "type sub\\find.me", "t /F b:\\sub\\find.me", "append /path:on",
          "type sub\\find.me", "append b:\\sub;b:\\data", "t /F d.txt", "append",
          "append ;", "append", "type find.me", "t /F find.me", "append ;b:\\data", "append",
          "append b:\\data\\", "append", "type find.me", "append /x:maybe", "append /path",
          "append b:\\data b:\\sub", "append b:\\data /e", "append /y", "append b:\\data",
          "append b:\\data\\..\\data\\..\\data\\..\\data\\..\\data\\..\\data\\..\\data",
          "append", "type " + "a" * 100, "t /D " + "b" * 100, "type find.me"]

APPEND_E = ["append /e", "append", "set", "append b:\\data;b:\\sub", "set", "append",
            "type find.me", "t /F s.txt", "append ;", "set", "append", "type find.me",
            "append b:\\data /e", "append b:\\sub", "set"]


@unittest.skipUnless(MSDOS5.exists() and all((reference.MSTOOLS / t).exists() for t in TOOLS),
                     "no MS-DOS 5 SUBST, JOIN, ASSIGN, APPEND")
class Drives(unittest.TestCase):
    def compare(self, commands, ms, ours):
        with tempfile.TemporaryDirectory() as tmp:
            t = pathlib.Path(tmp) / "T.COM"         # the test helper, on both
            shutil.copyfile(B / "t.com", t)
            reference.compare(self, disk, commands, [ms, t], [ours, t])

    def test_subst(self):
        self.compare(SUBST, "SUBST.EXE", "subst")

    def test_join(self):
        self.compare(JOIN, "JOIN.EXE", "join")

    def test_assign(self):
        self.compare(ASSIGN, "ASSIGN.COM", "assign")

    def test_append(self):
        self.compare(APPEND, "APPEND.EXE", "append")

    def test_append_env(self):
        self.compare(APPEND_E, "APPEND.EXE", "append")


class Ours(unittest.TestCase):
    def test_append_backwards(self):
        """A caller with the direction flag set: our APPEND looks anyway
        (MS-DOS 5's does not find the file then)."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            work = tmp / "work.img"
            disk(work)
            boot = reference.lionsdos(tmp, ["append", B / "t.com"])
            out = reference.run(boot, work, ["append b:\\data", "t /D find.me", "t /D s.txt"])
        self.assertEqual(out[1:], ["hello", "?"])


if __name__ == "__main__":
    unittest.main()
