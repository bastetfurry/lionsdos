# SPDX-License-Identifier: GPL-3.0-only
"""LABEL, compared with MS-DOS 5's LABEL.EXE: the same commands and answers on
the same disk give the same screen, and leave the same label in the root
directory and in the boot sector. VOL is compared along the way, with its
serial number.

One difference is left on purpose: an answer that begins with blanks.
MS-DOS deletes the old label, cannot make the new one and leaves the disk
without a label; LionsDOS leaves the blanks out.
"""
import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

MSLABEL = reference.MSTOOLS / "LABEL.EXE"


def disk(path, label="WORK"):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", *(["-v", label] if label else []), "::")


def unlabelled(path):
    disk(path, None)


SET = ["label|my disk", "vol", "label hello", "vol", "label b:new one", "dir",
       "label b: it", "label ok b:", "vol", "label|toolongname12", "vol",
       "label lower", "label b:abcdefghijk", "vol", "label a!b#c$d%e", "vol",
       "label a{b}~@'`-_", "vol"]

ASK = ["label||n", "vol", "label||y", "vol", "label||", "label|x", "vol"]

WRONG = ["label a*b|x", "label|a.b|y2", "vol", "label /x|q", "label x:",
         "label a.b.c|z", "label b:abcdefghijklm|q", "label [x]|q",
         "label a(b|q", "label a&b|q", "label a^b|q", "label a+b|q",
         "label a,b|q", "label a;b|q", "label a=b|q", "label a\"b|q",
         "label a?b|q", "label a\\b|q", "label ab:|q", "vol"]


@unittest.skipUnless(MSDOS5.exists() and MSLABEL.exists(), f"no {MSLABEL}")
class Label(unittest.TestCase):
    def compare(self, make, commands):
        reference.compare(self, make, commands, ["LABEL.EXE"], ["label"],
                          state=reference.labels)

    def test_set(self):
        self.compare(disk, SET)

    def test_ask(self):
        self.compare(disk, ASK)

    def test_unlabelled(self):
        self.compare(unlabelled, ["vol", "label||", "vol", "label|new|", "vol"])

    def test_wrong(self):
        self.compare(disk, WRONG)

    def test_redirected(self):
        """Questions answered from an empty file"""
        self.compare(disk, ["type nul > e.txt", "label < e.txt", "if errorlevel 1 echo EL",
                            "vol"])


if __name__ == "__main__":
    unittest.main()
