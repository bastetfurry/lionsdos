# SPDX-License-Identifier: GPL-3.0-only
"""SORT, compared with MS-DOS 5's SORT.EXE: the same commands give the same
screen, and what they wrote into files byte for byte the same.

Different on purpose, and tested on its own:
- A text that does not end with CR LF. MS-DOS adds a LF to its last line,
  and after a lone LF at the end sorts a line from its buffer that was never
  in the text. LionsDOS ends the last line like the others.
- More than about 63 KB. MS-DOS gives up; LionsDOS sorts as much as fits.
- /+n past the end of every line: MS-DOS reads from before the line when n
  is near 65535; LionsDOS takes them all as alike.

MS-DOS's SORT.EXE itself runs on LionsDOS too (it needs AH=65h) and gives
the same as on MS-DOS.
"""
import pathlib, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from test_find import contents

MSSORT = reference.MSTOOLS / "SORT.EXE"
ALL = [c for c in range(256) if c not in (0x0A, 0x0D, 0x1A)]

FILES = {
    "A.TXT": b"pear\r\nApple\r\napple\r\nBanana\r\n10\r\n9\r\n 2\r\n\r\nzebra\r\n_under\r\n"
             b"[brack\r\n~tilde\r\nAPPLE\r\n",
    "ACC.TXT": "Éve\r\neve\r\nEva\r\nétoile\r\nEtoile\r\nzorro\r\nÄpfel\r\nApfel\r\nÆon\r\n"
               "ñu\r\nnu\r\nob\r\nöl\r\nÖl\r\nß\r\nss\r\nst\r\n".encode("cp437"),
    "COL.TXT": b"x  3 c\r\ny  1 a\r\nz  2 b\r\nshort\r\nab\r\n",
    "Z.TXT": b"b\r\na\r\n\x1ac\r\n",
    "EMPTY.TXT": b"",
    "TAB.TXT": b"b\tx\r\nb x\r\nb\x01y\r\na\x7f\r\n",
    "CR.TXT": b"b\rx\r\na\r\n",
    "STAB.TXT": b"Same 3\r\nsame 1\r\nSAME 2\r\nsame 0\r\n",
    "ASC.TXT": b"".join(bytes([c]) + b"\r\n" for c in ALL),
    "DESC.TXT": b"".join(bytes([c]) + b"\r\n" for c in reversed(ALL)),
    "TIE.TXT": b"".join(b"%02d key\r\n" % ((i * 37) % 50) for i in range(50)),
    "TIE2.TXT": b"Ab\r\naA\r\nab\r\nAB\r\naB\r\nAa\r\n",
    "E1.TXT": b"abc\x1a",
    "E2.TXT": b"\r\n",
    "E3.TXT": b"a\r\n\r\n",
    "E7.TXT": b"b\r\n\na\r\n",
    "E8.TXT": b"\x1a",
    "E9.TXT": b"b\x00c\r\na\x00\r\nb\r\n",
    "LL.TXT": b"b" + b"x" * 3000 + b"\r\na" + b"y" * 300 + b"\r\n",
    "N3K.TXT": b"".join(b"%d\r\n" % ((i * 7919) % 3000) for i in range(3000)),
    "N300.TXT": b"".join(b"%d\r\n" % ((i * 7919) % 300) for i in range(300)),
    "S40.TXT": b"".join(b"%-30d\r\n" % ((i * 389) % 1280) for i in range(1280)),
}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    for name, data in FILES.items():
        f = path.with_name(name)
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


ORDER = ["sort < a.txt", "sort /r < a.txt", "sort /R < a.txt", "sort < acc.txt",
         "sort /+3 < col.txt", "sort /+20 < col.txt", "sort /R /+2 < col.txt",
         "sort /r/+2 < col.txt", "sort/+2 < col.txt", "sort < stab.txt", "sort /r < stab.txt",
         "type a.txt | sort", "sort < tie2.txt"]

BYTES = ["sort < asc.txt > o1.txt", "sort < desc.txt > o2.txt", "sort /+4 < tie.txt > o3.txt",
         "sort /r /+4 < tie.txt > o4.txt", "sort < e1.txt > o5.txt", "sort < e2.txt > o6.txt",
         "sort < e3.txt > o7.txt", "sort < e7.txt > o8.txt", "sort < e8.txt > o9.txt",
         "sort < e9.txt > oa.txt", "sort < z.txt > ob.txt", "sort < empty.txt > oc.txt",
         "sort < tab.txt > od.txt", "sort < cr.txt > oe.txt", "sort < ll.txt > of.txt",
         "sort < n3k.txt > og.txt", "sort /r < s40.txt > oh.txt", "sort /x > oi.txt",
         "sort /+7 < n300.txt > oj.txt"]

ERRORS = ["sort /+0 < col.txt", "sort /+ < col.txt", "sort /+a < col.txt", "sort a.txt",
          "sort /x", "sort /+65536 < a.txt", "sort /+99999 < a.txt", "sort a.txt b.txt",
          "sort /rr < a.txt", "sort /+2x < a.txt", "sort nofile", "if errorlevel 1 echo one",
          "sort /x", "if errorlevel 1 echo one", "sort < a.txt > nul",
          "if errorlevel 1 echo one"]

INPUT = ["sort|pear|apple|!<ctrl+z>|!<ret>", "sort /r|b|a|c|!<ctrl+z>|!<ret>"]


@unittest.skipUnless(MSDOS5.exists() and MSSORT.exists(), f"no {MSSORT}")
class Sort(unittest.TestCase):
    def compare(self, commands, ours=("sort",)):
        reference.compare(self, disk, commands, ["SORT.EXE"], list(ours), state=contents)

    def test_order(self):
        self.compare(ORDER)

    def test_bytes(self):
        self.compare(BYTES)

    def test_errors(self):
        self.compare(ERRORS)

    def test_input(self):
        self.compare(INPUT)

    def test_theirs_on_ours(self):
        """MS-DOS's SORT.EXE on LionsDOS: the same as on MS-DOS."""
        self.compare(ORDER[:5] + BYTES[:2], ours=[MSSORT])


class Ours(unittest.TestCase):
    """Where LionsDOS's SORT does more than MS-DOS's, or ends a text otherwise."""

    TEXTS = {"NOEND.TXT": (b"b\r\nc\r\na", b"a\r\nb\r\nc\r\n"),
             "LFEND.TXT": (b"b\r\na\n", b"a\n\r\nb\r\n"),
             "LF.TXT": (b"b\nc\na\n", b"b\nc\na\n\r\n"),
             "CREND.TXT": (b"b\r\na\r", b"a\r\r\nb\r\n"),
             "X.TXT": (b"x", b"x\r\n")}

    def test_texts(self):
        def make(path):
            disk(path)
            for name, (data, _) in self.TEXTS.items():
                f = path.with_name(name)
                f.write_bytes(data)
                mt("mcopy", str(path), f, "::" + name)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = tmp / "work.img"
            make(img)
            commands = [f"sort < {n} > o{i}.txt" for i, n in enumerate(self.TEXTS)]
            commands += ["sort /+65535 < a.txt > ox.txt"]
            reference.run(reference.lionsdos(tmp, ["sort"]), img, commands)
            got = contents(img)
            for i, (name, (_, want)) in enumerate(self.TEXTS.items()):
                self.assertEqual(got[f"::/O{i}.TXT"], want, name)
            self.assertEqual(got["::/OX.TXT"], FILES["A.TXT"])

    def test_big(self):
        """Nearly 200 KB, 6000 lines: far past MS-DOS's 63 KB."""
        lines = [b"%05d %s line of the big file" % ((i * 7919) % 6000, b"Ab"[i % 2:i % 2 + 1])
                 for i in range(6000)]
        lines = [l + b"x" * (i % 7) for i, l in enumerate(lines)]
        text = b"\r\n".join(lines) + b"\r\n"
        self.assertGreater(len(text), 190000)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = tmp / "work.img"
            img.write_bytes(bytes(737280))
            mt("mformat", str(img), "-f", "720", "::")
            (tmp / "big.txt").write_bytes(text)
            mt("mcopy", str(img), tmp / "big.txt", "::BIG.TXT")
            reference.run(reference.lionsdos(tmp, ["sort"]), img,
                          ["sort /+7 < big.txt > out.txt", "sort /r < big.txt > rev.txt"],
                          timeout=120)
            got = contents(img)
        want = sorted(lines, key=lambda l: l[6:].upper())
        self.assertEqual(got["::/OUT.TXT"], b"".join(l + b"\r\n" for l in want))
        want = sorted(lines, key=lambda l: l.upper())[::-1]
        self.assertEqual(got["::/REV.TXT"], b"".join(l + b"\r\n" for l in want))


if __name__ == "__main__":
    unittest.main()
