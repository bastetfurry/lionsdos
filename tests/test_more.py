# SPDX-License-Identifier: GPL-3.0-only
"""MORE, compared with MS-DOS 5's MORE.COM: the same text and keys give the
same screen at every "-- More --" and at the end."""
import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

MSMORE = reference.MSTOOLS / "MORE.COM"

FILES = {
    "LONG.TXT": b"".join(b"Line %d of the long file\r\n" % i for i in range(1, 61)),
    "WIDE.TXT": b"".join((b"%02d" % i) + b"x" * (70 + i * 7) + b"\r\n" for i in range(1, 30)),
    "EXACT.TXT": b"x" * 80 + b"\r\n" * 2 + b"".join(b"x" * 80 + b"\r\n" for i in range(30)),
    "TABS.TXT": b"a\tb\tc\r\n\tindented\r\n12345678\tnine\r\n" * 3
                + b"x" * 75 + b"\tafter\r\n",
    "CTRLZ.TXT": b"before\r\n\x1aafter\r\n",
    "EMPTY.TXT": b"",
    "NOEND.TXT": b"one\r\ntwo",
    "LF.TXT": b"".join(b"lf line %d\n" % i for i in range(1, 40)),
    "P23.TXT": b"".join(b"p23 line %d\r\n" % i for i in range(1, 24)),
    "P24.TXT": b"".join(b"p24 line %d\r\n" % i for i in range(1, 25)),
    "CTRL.TXT": b"bell\x07here\r\nback\x08\x08up\r\n" + b"z" * 79 + b"\x08\x08ab\r\n",
}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    for name, data in FILES.items():
        f = path.with_name(name)
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


SP = "!<spc>"
PAGES = [f"more < long.txt|{SP}|{SP}", f"more < wide.txt|{SP}|{SP}|{SP}|{SP}",
         f"more < exact.txt|{SP}|{SP}|{SP}", "more < p23.txt|!x", f"more < p24.txt|{SP}",
         f"type lf.txt | more|{SP}"]
TEXTS = ["more < tabs.txt", "more < ctrlz.txt", "more < empty.txt", "more < noend.txt",
         "more < ctrl.txt"]
KEYS = ["more < long.txt|!<up>|!<f1>", "more < long.txt|!<ret>|!x", "more < long.txt|!a|!b",
        "more < long.txt|!<ctrl+c>"]


@unittest.skipUnless(MSDOS5.exists() and MSMORE.exists(), f"no {MSMORE}")
class More(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["MORE.COM"], ["more"], snap=True)

    def test_pages(self):
        self.compare(PAGES)

    def test_texts(self):
        self.compare(TEXTS)

    def test_keys(self):
        self.compare(KEYS)


if __name__ == "__main__":
    unittest.main()
