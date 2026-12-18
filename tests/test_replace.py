# SPDX-License-Identifier: GPL-3.0-only
"""REPLACE, compared with MS-DOS 5's REPLACE.EXE: the same commands and
answers give the same screens, and the same files, attributes and dates
afterwards."""
import os, pathlib, sys, time, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from test_xcopy import tree

MSREPLACE = reference.MSTOOLS / "REPLACE.EXE"
OLD = time.mktime((2020, 1, 2, 10, 30, 0, 0, 0, -1))
NEW = time.mktime((2024, 5, 6, 7, 8, 10, 0, 0, -1))
FILES = {
    "A.TXT": b"new a\r\n",
    "B.TXT": b"new b\r\n",
    "C.TXT": b"new c\r\n",
    "EMPTY.TXT": b"",
    "RO.TXT": b"new ro\r\n",
    "HID.TXT": b"hidden\r\n",
    "VIS.TXT": b"visible\r\n",
    "SAME.TXT": b"same date\r\n",
    "BIG.BIN": bytes(range(256)) * 300,
    "SUB/A.TXT": b"old a\r\n",
    "SUB/B.TXT": b"old b\r\n",
    "SUB/RO.TXT": b"old ro\r\n",
    "SUB/HID.TXT": b"old hidden\r\n",
    "SUB/VIS.TXT": b"old visible, hidden\r\n",
    "SUB/SAME.TXT": b"same date too\r\n",
    "SUB/BIG.BIN": b"small\r\n",
    "SUB/DEEP/A.TXT": b"deep old a\r\n",
    "SUB/DEEP/C.TXT": b"deep newer c\r\n",
    "SUB/DEEP/DEEPER/B.TXT": b"deeper old b\r\n",
    "SUB/ZZ/A.TXT": b"zz a\r\n",
    "DEST/C.TXT": b"newer c\r\n",
    "EL.BAT": b"@echo off\r\n" + b"".join(
        b"if errorlevel %d if not errorlevel %d echo level %d\r\n" % (n, n + 1, n)
        for n in range(16)),
}
DIRS = ["SUB", "SUB/DEEP", "SUB/DEEP/DEEPER", "SUB/ZZ", "EMPTYD", "DEST"]
ATTRS = {"SUB/RO.TXT": "+r", "HID.TXT": "+h", "SUB/HID.TXT": "+h", "SUB/VIS.TXT": "+h"}
DATES = {"SUB/A.TXT": OLD, "SUB/B.TXT": OLD, "SUB/DEEP/A.TXT": OLD, "SUB/RO.TXT": OLD,
         "SUB/DEEP/DEEPER/B.TXT": OLD, "SUB/BIG.BIN": OLD, "SAME.TXT": OLD,
         "SUB/SAME.TXT": OLD, "SUB/DEEP/C.TXT": NEW, "DEST/C.TXT": NEW}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    for d in DIRS:
        mt("mmd", str(path), "::" + d)
    for name, data in FILES.items():
        f = path.with_name(name.replace("/", "_"))
        f.write_bytes(data)
        when = DATES.get(name, time.time() - 3600)
        os.utime(f, (when, when))
        mt("mcopy", str(path), "-m", f, "::" + name)
    for name, a in ATTRS.items():
        mt("mattrib", str(path), a, "::" + name)


REPLACING = [
    "replace a.txt sub", "replace *.txt sub", "el", "replace ro.txt sub /r", "el",
    "replace big.bin sub", "replace *.txt sub /s", "replace vis.txt sub",
    "replace a.txt b:\\sub\\", "replace sub\\a.txt b:\\", "replace *.txt dest /a",
    "replace c.txt sub /a", "el", "replace *.* emptyd /a",
]

TREES = [
    "replace a.txt sub /s", "replace *.txt b:\\ /s", "el", "replace b.txt sub /s /r",
    "replace *.txt sub /s /u", "replace *.* emptyd /s",
]

ASKING = [
    "replace *.txt sub /p|!y|!n|!x|!y", "replace c.txt sub /s /p|!y",
    "replace *.txt dest /a /p|!y|!N|!Y|!n|!y|!n", "replace a.txt sub /w|!x",
    "replace b.txt sub /p > o1.txt|!y", "replace c.txt sub /p /s > o2.txt|!n",
    "replace a.txt sub /w > o3.txt|!x", "replace ro.txt sub /p|!y", "el",
]

ERRORS = [
    "replace a.txt", "el", "replace nofile sub", "el", "replace a.txt nodir", "el",
    "replace", "el", "replace a.txt sub /x", "el", "replace a.txt sub /sx", "el",
    "replace a.txt q:\\", "el", "replace q:a.txt sub", "el", "replace a.txt b.txt", "el",
    "replace a.txt sub c.txt", "el", "replace sub sub2", "el", "replace hid.txt sub",
    "el", "replace *.zzz sub", "replace *.txt dest /a /s", "el", "replace *.txt sub /u /a",
    "el", "replace a.txt sub\\a.txt", "replace a.txt sub/s", "replace a.txt sub\\",
    "replace *.txt sub > o1.txt", "replace nofile sub > o2.txt",
    "replace a.txt nodir > o3.txt", "replace a.txt sub /x > o4.txt", "replace > o5.txt",
    "replace a.txt > o6.txt", "replace a.txt sub /a > o7.txt", "el",
]


@unittest.skipUnless(MSDOS5.exists() and MSREPLACE.exists(), f"no {MSREPLACE}")
class Replace(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["REPLACE.EXE"], ["replace"],
                          state=tree)

    def test_replacing(self):
        self.compare(REPLACING)

    def test_trees(self):
        self.compare(TREES)

    def test_asking(self):
        self.compare(ASKING)

    def test_errors(self):
        self.compare(ERRORS)


if __name__ == "__main__":
    unittest.main()
