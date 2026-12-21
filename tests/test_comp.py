# SPDX-License-Identifier: GPL-3.0-only
"""COMP, compared with MS-DOS 5's COMP.EXE: the same commands and answers
give the same screens, and what they wrote into files byte for byte the
same."""
import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from test_find import contents

MSCOMP = reference.MSTOOLS / "COMP.EXE"
TEXT = b"Hello World\r\nline two\r\nline three\r\n"
FILES = {
    "A.TXT": TEXT,
    "B.TXT": b"Hello world\r\nline two\r\nline 3hree\r\n",
    "C.TXT": TEXT + b"extra\r\n",
    "SAME.TXT": TEXT,
    "EMPTY.TXT": b"",
    "BIN1.BIN": bytes(range(256)) * 4,
    "BIN2.BIN": bytes((b ^ (0x55 if i % 97 == 3 else 0))
                      for i, b in enumerate(bytes(range(256)) * 4)),
    "MANY1.BIN": bytes(40),
    "MANY2.BIN": bytes(range(1, 41)),
    "L1.TXT": b"".join(b"line %d\r\n" % i for i in range(1, 30)),
    "L2.TXT": b"".join((b"LINE %d\r\n" if i in (3, 17) else b"line %d\r\n") % i
                       for i in range(1, 30)),
    "BIG1.BIN": bytes(70000),
    "BIG2.BIN": bytes(69999) + b"\x01",
    "N1.TXT": b"aa\r\nbb\r\ncc\r\ndd\r\n",          # a line end that differs
    "N2.TXT": b"aa\r*bb\r\ncX\r\ndd\r\n",
    "Z1.TXT": b"abc\x1a",
    "Z2.TXT": b"abd\x1a",
    "A.BAK": TEXT,
    "B.BAK": b"xx",
    "SUB/A.TXT": TEXT,
}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    mt("mmd", str(path), "::SUB")
    for name, data in FILES.items():
        f = path.with_name(name.replace("/", "_"))
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


N = "|n"
COMPARE = [c + N for c in [
    "comp a.txt same.txt", "comp a.txt b.txt", "comp a.txt c.txt", "comp bin1.bin bin2.bin",
    "comp many1.bin many2.bin", "comp a.txt b.txt /a", "comp a.txt b.txt /d /l",
    "comp a.txt b.txt /c", "comp a.txt c.txt /n=2", "comp a.txt b.txt /a /d",
    "comp a.txt b.txt /a /c", "comp a.txt b.txt /c /l", "comp a.txt b.txt /N=1",
    "comp a.txt b.txt /n=0", "comp a.txt b.txt /n", "comp l1.txt l2.txt /l",
    "comp l1.txt l2.txt /n=2", "comp l1.txt l2.txt /n=5 /l", "comp big1.bin big2.bin",
    "comp z1.txt z2.txt", "comp a.txt empty.txt", "comp a.txt c.txt /n=9",
    "comp c.txt a.txt /n=9", "comp a.txt/a b.txt", "comp n1.txt n2.txt /l",
    "comp n1.txt n2.txt /n=3"]]

FILENAMES = [c + N for c in [
    "comp a.txt nofile", "comp nofile a.txt", "comp *.xyz a.txt", "comp *.txt sub",
    "comp a.* sub", "comp a.txt sub", "comp sub\\a.txt a.txt", "comp sub a.txt",
    "comp b:a.txt b:\\sub\\", "comp *.txt *.bak", "comp b:\\sub\\a.txt b:\\a.txt"]]

BYTES = [c + N for c in [
    "comp a.txt b.txt > o1.txt", "comp bin1.bin bin2.bin > o2.txt",
    "comp a.txt c.txt > o3.txt", "comp a.txt nofile > o4.txt",
    "comp l1.txt l2.txt /l > o5.txt", "comp *.txt *.bak > o6.txt",
    "comp a.txt same.txt > o7.txt", "comp a.txt b.txt /n > o8.txt",
    "comp a.txt c.txt /n=9 > o9.txt"]] + [
    "comp a.txt b.txt /x > oa.txt", "comp a b c > ob.txt"]

ASKING = ["type nul > e.txt", "comp < e.txt", "if errorlevel 34 if not errorlevel 35 echo EL",
          "comp a.txt same.txt < e.txt > o.txt", "type o.txt", "comp|a.txt|b.txt||n", "comp a.txt|b.txt||n", "comp a.txt|b.txt|/a||n",
          "comp a.txt|b.txt|/a|/d||n", "comp a.txt|b.txt|/x",
          "comp a.txt same.txt|y|a.txt|b.txt||n",
          "comp a.txt same.txt|y|xyz|b.txt|same.txt||n",
          "comp a.txt b.txt /a|y|a.txt|b.txt||n",
          "comp a.txt same.txt|x||N", "comp a.txt|||n", "comp||||n",
          "comp a.txt same.txt|!n|!q|!<backspace>|!y|!e|!<ret>||||n",
          "comp /x a b", "comp a b  /x", "comp a b c",
          "comp a.txt same.txt|n", "if errorlevel 1 echo one",
          "comp a.txt b.txt|n", "if errorlevel 1 echo one",
          "comp a.txt nofile|n", "if errorlevel 1 echo one",
          "comp a.txt b.txt /x", "if errorlevel 1 echo one"]


@unittest.skipUnless(MSDOS5.exists() and MSCOMP.exists(), f"no {MSCOMP}")
class Comp(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["COMP.EXE"], ["comp"], state=contents,
                          snap=True)

    def test_compare(self):
        self.compare(COMPARE)

    def test_filenames(self):
        self.compare(FILENAMES)

    def test_bytes(self):
        self.compare(BYTES)

    def test_asking(self):
        self.compare(ASKING)


if __name__ == "__main__":
    unittest.main()
