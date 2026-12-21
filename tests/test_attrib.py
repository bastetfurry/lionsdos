# SPDX-License-Identifier: GPL-3.0-only
"""ATTRIB, compared with MS-DOS 5's ATTRIB.EXE: the same commands on the same
disk give the same screen and leave the same attributes behind.

One difference is left on purpose: when ATTRIB changes the file its own
output is redirected into, MS-DOS writes the old attribute back as the file
is closed. LionsDOS keeps the change.
"""
import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

MSATTRIB = reference.MSTOOLS / "ATTRIB.EXE"


def disk(path):
    """Plain, read-only, hidden, system and unarchived files, directories."""
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    text = path.with_suffix(".txt")
    text.write_bytes(b"hello\r\n")
    for name in ["A.TXT", "B.TXT", "C.DAT", "RO.TXT", "HID.TXT", "SYS.BIN",
                 "SO.BIN", "H2.TXT", "EIGHTCHR.TXT"]:
        mt("mcopy", str(path), text, "::" + name)
    mt("mmd", str(path), "::SUB")
    mt("mmd", str(path), "::SUB/DEEP")
    mt("mcopy", str(path), text, "::SUB/D.TXT")
    mt("mcopy", str(path), text, "::SUB/DEEP/E.TXT")
    for attr, name in [("+r", "RO.TXT"), ("+h", "HID.TXT"), ("+h", "H2.TXT"),
                       ("+s", "SO.BIN"), ("-a", "C.DAT")]:
        mt("mattrib", str(path), attr, "::" + name)
    mt("mattrib", str(path), "+s", "+h", "::SYS.BIN")


SHOW = ["attrib", "attrib *.txt", "attrib eightchr.txt", "attrib eightchrxyz.txtxyz", "attrib /s", "attrib b:", "attrib *.*",
        "attrib sub", "attrib \\sub", "attrib sub\\*.txt", "attrib \\sub\\*.* /s",
        "attrib a.txt /s", "attrib d.txt /s", "attrib a.txt b.txt",
        "cd sub", "attrib", "attrib ..\\a.txt", "cd \\",
        "attrib *.txt>sub\\o.lst", "type sub\\o.lst"]

ERRORS = ["attrib nofile.x", "attrib nothing /s", "attrib sub\\nothing",
          "attrib nodir\\x", "attrib x:\\a", "attrib sub\\", "attrib \\",
          "attrib b:\\", "attrib +x a.txt", "attrib +rh a.txt", "attrib +r+h a.txt",
          "attrib +r -r a.txt", "attrib /x", "attrib a.txt/s",
          "attrib nofile>sub\\o.lst", "attrib +q>sub\\o.lst",
          "attrib nodir\\x>sub\\o.lst", "type sub\\o.lst",
          "attrib sub\\deep\\eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee.txt",
          "attrib sub\\deep\\e.txtxxxxxxxxxxxxxxxxxxxx /s",
          "attrib sub\\*.txt????????????????????????????????????????????????????",
          "attrib sub\\deep\\e.t.x /s"]

CHANGE = ["attrib +r a.txt", "attrib -a c.dat", "attrib +h -a b.txt",
          "attrib +R A.TXT", "attrib +r", "attrib +r so.bin", "attrib -s so.bin",
          "attrib +r -h hid.txt", "attrib +r +h h2.txt", "attrib +s sub",
          "attrib +a sub\\deep", "attrib +r>sub\\o.lst", "type sub\\o.lst",
          "attrib -h hid.txt", "attrib +a *.* /s", "attrib /s"]


@unittest.skipUnless(MSDOS5.exists() and MSATTRIB.exists(), f"no {MSATTRIB}")
class Attrib(unittest.TestCase):
    def test_show(self):
        reference.compare(self, disk, SHOW, ["ATTRIB.EXE"], ["attrib"])

    def test_errors(self):
        reference.compare(self, disk, ERRORS, ["ATTRIB.EXE"], ["attrib"])

    def test_change(self):
        reference.compare(self, disk, CHANGE, ["ATTRIB.EXE"], ["attrib"])


if __name__ == "__main__":
    unittest.main()
