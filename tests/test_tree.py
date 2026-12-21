# SPDX-License-Identifier: GPL-3.0-only
"""TREE, compared with MS-DOS 5's TREE.COM: the same commands give the same
screen, and what they wrote into files byte for byte the same."""
import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from test_find import contents

MSTREE = reference.MSTOOLS / "TREE.COM"
DIRS = ["ALPHA", "ALPHA/ONE", "ALPHA/ONE/DEEP", "ALPHA/TWO", "BETA", "BETA/LONGNAME.EXT",
        "GAMMA", "EMPTY", "HID", "HID/INSIDE", "SYSDIR", "DEEPER"]
DIRS += ["DEEPER" + "".join(f"/L{j}" for j in range(i + 1)) for i in range(12)]
FILES = ["ROOT.TXT", "ALPHA/A1.TXT", "ALPHA/A2.COM", "ALPHA/ONE/DEEP/D.TXT", "BETA/B.TXT",
         "GAMMA/G.TXT", "GAMMA/H.TXT", "GAMMA/R.TXT", "HID/IN.TXT"]


def disk(path, label="WORK", serial=True):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", *(["-v", label] if label else []),
       "-N", "12345678", "::")
    if not serial:
        data = bytearray(path.read_bytes())
        data[38] = 0
        path.write_bytes(bytes(data))
    for d in DIRS:
        mt("mmd", str(path), "::" + d)
    f = path.with_name("x")
    f.write_bytes(b"x")
    for name in FILES:
        mt("mcopy", str(path), f, "::" + name)
    mt("mattrib", str(path), "+h", "::HID")
    mt("mattrib", str(path), "+s", "::SYSDIR")
    mt("mattrib", str(path), "+h", "::GAMMA/H.TXT")
    mt("mattrib", str(path), "+s", "::GAMMA/G.TXT")
    mt("mattrib", str(path), "+r", "::GAMMA/R.TXT")


def unlabelled(path):
    disk(path, label=None)


def noserial(path):
    disk(path, serial=False)


SHOW = ["tree alpha", "tree /f alpha", "tree /a alpha", "tree /F/A alpha", "tree  alpha   /A",
        "tree \\alpha\\one", "tree b:\\beta", "tree b:alpha", "tree alpha\\", "tree gamma /f",
        "tree empty", "tree empty /f", "tree alpha\\one\\deep /f", "tree hid", "tree hid /f",
        "tree beta\\longname.ext", "tree deeper", "tree deeper /a", "tree sysdir",
        "cd alpha", "tree", "tree ..", "cd \\"]

BYTES = ["tree > o1.txt", "tree /f > o2.txt", "tree /f /a > o3.txt", "tree \\ /a > o4.txt",
         "tree nodir > o5.txt", "tree empty > o6.txt", "tree alpha\\one\\deep /f > o7.txt",
         "tree /x > o8.txt", "tree q: > o9.txt"]

ERRORS = ["tree nodir", "tree b:nodir", "tree *.*", "tree gamma\\g.txt", "tree beta\\longname",
          "tree root.txt", "tree /x", "tree  /x", "tree alpha /x", "tree /a /x", "tree /a/x",
          "tree /F/A/F", "tree /a  /a", "tree /fa", "tree alpha/one", "tree a b",
          "tree alpha  b", "tree q:", "if errorlevel 1 echo one", "tree nodir",
          "if errorlevel 1 echo one", "tree /x", "if errorlevel 1 echo one", "tree a b",
          "if errorlevel 1 echo one", "tree alpha", "if errorlevel 1 echo one"]

VOLUMES = ["tree empty", "tree empty > o1.txt"]


def deep(path):
    """Past TREE's 32 levels: 40 directories, one in the other"""
    disk(path)
    for i in range(1, 41):
        mt("mmd", str(path), "::" + "/".join(["D"] * i))


DEEP = ["tree d > o1.txt", "tree d /a", "if errorlevel 1 echo one"]


@unittest.skipUnless(MSDOS5.exists() and MSTREE.exists(), f"no {MSTREE}")
class Tree(unittest.TestCase):
    def compare(self, commands, make=disk):
        reference.compare(self, make, commands, ["TREE.COM"], ["tree"], state=contents)

    def test_show(self):
        self.compare(SHOW)

    def test_bytes(self):
        self.compare(BYTES)

    def test_errors(self):
        self.compare(ERRORS)

    def test_unlabelled(self):
        self.compare(VOLUMES, unlabelled)

    def test_noserial(self):
        self.compare(VOLUMES, noserial)

    def test_deep(self):
        self.compare(DEEP, deep)


if __name__ == "__main__":
    unittest.main()
