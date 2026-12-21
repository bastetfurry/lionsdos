# SPDX-License-Identifier: GPL-3.0-only
"""FC, compared with MS-DOS 5's FC.EXE: the same commands give the same
screens, and what they wrote into files byte for byte the same."""
import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from test_find import contents

MSFC = reference.MSTOOLS / "FC.EXE"


def T(*lines):
    return b"".join(l.encode() + b"\r\n" for l in lines)


TEXT = T("Hello World", "line two", "line three")
FILES = {
    "A.TXT": TEXT,
    "B.TXT": T("Hello world", "line two", "line 3hree"),
    "C.TXT": TEXT + b"extra\r\n",
    "SAME.TXT": TEXT,
    "EMPTY.TXT": b"",
    "A.BAK": TEXT,
    "SUB/A.TXT": TEXT,
    "BIN1.BIN": bytes(range(256)) * 4,
    "BIN2.BIN": bytes((b ^ (0x55 if i % 97 == 3 else 0))
                      for i, b in enumerate(bytes(range(256)) * 4)),
    "F.TXT": T(*"abcde"),
    "V1.TXT": T("a", "X", "c", "d", "e"),
    "V2.TXT": T("a", "b", "c", "d", "X"),
    "V3.TXT": T(*"abcdef"),
    "V4.TXT": T("X", "b", "c", "d", "e"),
    "V5.TXT": T("a", "b", "d", "e"),
    "V6.TXT": T("a", "X", "Y", "c", "d", "e"),
    "V7.TXT": T("a", "b", "c", "X", "e"),
    "V8.TXT": T("a", "X", "c", "X", "e"),
    "V9.TXT": T("p", "q", "r"),
    "V10.TXT": T("a", "b", "c"),
    "G.TXT": T("a", "b", "a", "b", "c", "d"),
    "G2.TXT": T("a", "b", "c", "d"),
    "E1A.TXT": T(*"abcdefg"),
    "E1B.TXT": T("a", "d", "e", "X", "b", "c", "Y"),
    "E3A.TXT": T("a", "b", "c", "x", "y"),
    "E3B.TXT": T("a", "x", "y", "b", "c"),
    "E4A.TXT": T("a", "b", "c", "q", "x", "y"),
    "E4B.TXT": T("a", "x", "y", "b", "c", "q"),
    "E5A.TXT": T("a", "b", "c", "q", "r", "x", "y"),
    "E5B.TXT": T("a", "x", "y", "s", "b", "c", "q"),
    "Q1.TXT": T("a", "b", "c", "m", "n", "p", "z"),
    "Q2.TXT": T("a", "n", "p", "m", "n", "z"),
    "R1.TXT": T("a", "b", "c", "d", "Q", "R", "z"),
    "R2.TXT": T("a", "Q", "R", "x", "c", "d", "z"),
    "H1.TXT": T(*"abcdefgh"),
    "H2.TXT": T("a", "X", "c", "Y", "e", "f", "g", "h"),
    "H3.TXT": T("a", "X", "c", "d", "Y", "f", "g", "h"),
    "H4.TXT": T("a", "b", "X", "Y", "Z", "f", "g", "h"),
    "K1.TXT": T(*"abcdefghij"),
    "K2.TXT": T("a", "c", "b", "d", "e", "f", "g", "h", "i", "j"),
    "K3.TXT": T("a", *"XXXXXXXX", "b", "c", "d"),
    "LB2.TXT": T("a", "X", "Y", "Z", "W", "V", "U", "g", "h"),
    "LB3.TXT": T("a", "X", "g", "h"),
    "DUP1.TXT": T("a", "x", "x", "b", "c"),
    "DUP2.TXT": T("a", "x", "b", "c"),
    "BL1.TXT": T("a", "", "", "b", "c"),
    "BL2.TXT": T("a", "", "b", "c"),
    "L1.TXT": b"".join(b"line %d\r\n" % i for i in range(1, 30)),
    "L2.TXT": b"".join(b"line %d\r\n" % i for i in range(1, 30) if i not in (5, 6, 20)),
    "LONG1.TXT": b"x" * 200 + b"\r\nend\r\n",
    "LONG2.TXT": b"x" * 199 + b"y\r\nend\r\n",
    "E127.TXT": b"y" * 127 + b"\r\nz\r\n",
    "E128.TXT": b"y" * 127 + b"\r\nq\r\n",
    "TAB1.TXT": b"a\tb\r\nsame\r\nsame2\r\n",
    "TAB2.TXT": b"a b\r\nsame\r\nsame2\r\n",
    "W1.TXT": b"a  b\tc\r\n  x y\r\nsame\r\nsame2\r\n",
    "W2.TXT": b"a b c\r\nx y  \r\nsame\r\nsame2\r\n",
    "W3.TXT": b"a\r\n   \r\nB  c\r\nd\r\n",
    "W4.TXT": b"a\r\n\r\nb c \t\r\nd\r\n",
    "NOEND.TXT": b"a\r\nb\r\nc\r\nd\r\ne",
    "LF.TXT": b"a\nb\nc\nd\ne\n",
    "MID.TXT": b"a\r\nb\rq\r\nc\r\n",
    "Z1.TXT": b"a\r\nb\r\n\x1ajunk\r\n",
    "M1.TXT": T("a", "X", "c"),
    "M2.TXT": T("a", "X", "c", "d"),
    "M3.TXT": T("a", "X", "Y", "c"),
    "N3.TXT": T("a", "b", "X", "c", "d", "e"),
    "Z2.TXT": b"a\r\nb\r\n",
    "P.COM": b"\x01\x02\x03",
    "P.EXE": b"\x01\x02\x04",
    "P.SYS": b"\x01\x02\x03",
    "P.OBJ": b"\x01\x02\x03",
    "P.LIB": b"\x01\x02\x03",
    "P.DAT": b"\x01\x02\x03",
    "Q.DAT": b"\x01\x02\x04",
}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    mt("mmd", str(path), "::SUB")
    for name, data in FILES.items():
        f = path.with_name(name.replace("/", "_"))
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


RESYNC = ["fc " + c for c in [
    "f.txt v1.txt", "f.txt v2.txt", "f.txt v3.txt", "v3.txt f.txt", "f.txt v4.txt",
    "f.txt v5.txt", "f.txt v6.txt", "f.txt v7.txt", "f.txt v8.txt", "f.txt v9.txt",
    "f.txt v10.txt", "v10.txt f.txt", "g.txt g2.txt", "/1 f.txt v7.txt", "/3 f.txt v1.txt",
    "/1 f.txt v8.txt", "e1a.txt e1b.txt", "e1b.txt e1a.txt", "e3a.txt e3b.txt",
    "e3b.txt e3a.txt", "e4a.txt e4b.txt", "e4b.txt e4a.txt", "e5a.txt e5b.txt",
    "e5b.txt e5a.txt", "q1.txt q2.txt", "r1.txt r2.txt", "r2.txt r1.txt", "h1.txt h2.txt",
    "h1.txt h3.txt", "h1.txt h4.txt", "/1 h1.txt h3.txt", "/3 h1.txt h3.txt",
    "k1.txt k2.txt", "dup1.txt dup2.txt", "dup2.txt dup1.txt", "bl1.txt bl2.txt",
    "m1.txt f.txt", "f.txt m1.txt", "m3.txt f.txt", "f.txt m3.txt", "/3 m2.txt f.txt",
    "/3 n3.txt f.txt", "/3 f.txt n3.txt", "a.txt b.txt", "a.txt c.txt", "c.txt a.txt", "a.txt same.txt", "a.txt empty.txt",
    "empty.txt a.txt"]]

BYTES = ["fc " + c for c in [
    "k1.txt k3.txt > o1.txt", "k3.txt k1.txt > o2.txt", "/lb2 f.txt v9.txt > o3.txt",
    "/lb3 k1.txt k3.txt > o4.txt", "/lb4 h1.txt lb2.txt > o5.txt",
    "/lb4 lb2.txt h1.txt > o6.txt", "/lb4 h1.txt lb3.txt > o7.txt",
    "/lb4 lb3.txt h1.txt > o8.txt", "/n /a k1.txt k3.txt > o9.txt",
    "/a e1a.txt e1b.txt > oa.txt", "/n f.txt v1.txt > ob.txt", "l1.txt l2.txt > oc.txt",
    "/n l1.txt l2.txt > od.txt", "long1.txt long2.txt > oe.txt",
    "/n e127.txt e128.txt > of.txt", "tab1.txt tab2.txt > og.txt",
    "/t tab1.txt tab2.txt > oh.txt", "w1.txt w2.txt > oi.txt", "/w w1.txt w2.txt > oj.txt",
    "/w w3.txt w4.txt > ok.txt", "/w /c w3.txt w4.txt > ol.txt",
    "/c h1.txt h2.txt > om.txt", "f.txt noend.txt > on.txt", "f.txt lf.txt > oo.txt",
    "mid.txt f.txt > op.txt", "z1.txt z2.txt > oq.txt", "/b bin1.bin bin2.bin > or.txt",
    "/b a.txt c.txt > os.txt", "/b c.txt a.txt > ot.txt", "/b z1.txt z2.txt > ou.txt",
    "bin1.bin bin2.bin > ov.txt", "p.com p.exe > ow.txt", "p.exe p.sys > ox.txt",
    "p.obj p.lib > oy.txt", "p.dat q.dat > oz.txt", "p.com q.dat > o0.txt",
    "/l p.com p.exe > o_1.txt", "/b a.txt b.txt > o_2.txt",
    "/a /lb2 f.txt v9.txt > o_3.txt", "/a /lb2 k1.txt k3.txt > o_4.txt",
    "/0 f.txt v1.txt > o_5.txt", "/0 k1.txt k3.txt > o_6.txt"]]

NAMES = ["fc " + c for c in [
    "a.txt b.txt c.txt", "a.txt", "", "/b a.txt", "/l /b a.txt b.txt", "nofile a.txt",
    "a.txt nofile", "a.txt sub", "sub a.txt", "a.txt sub\\", "f.txt *.txt",
    "f.txt sub\\*.*", "a*.txt *.bak", "a.txt sub\\a.txt", "/x a.txt same.txt",
    "f.txt v1.txt /n", "f.txt /n v1.txt", "/ab f.txt v1.txt", "/lb f.txt v1.txt",
    "b:a.txt b:\\sub\\a.txt", "*.xyz a.txt",
    "a.txt b.txt c.txt > o1.txt", "a.txt > o2.txt", "nofile a.txt > o3.txt",
    "a.txt nofile > o4.txt", "/x f.txt f.txt > o5.txt", "/l /b a.txt b.txt > o6.txt",
    "v*.txt f.txt > o7.txt", "/axyz f.txt v1.txt", "/nq f.txt v1.txt", "/lb2x f.txt v1.txt",
    "/2x f.txt v1.txt"]] + [
    "fc a.txt b.txt c.txt", "if errorlevel 1 echo one", "fc a.txt",
    "if errorlevel 1 echo one", "fc nofile a.txt", "if errorlevel 1 echo one",
    "fc a.txt b.txt", "if errorlevel 1 echo one", "fc /l /b a.txt b.txt",
    "if errorlevel 1 echo one"]


@unittest.skipUnless(MSDOS5.exists() and MSFC.exists(), f"no {MSFC}")
class Fc(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["FC.EXE"], ["fc"], state=contents)

    def test_resync(self):
        self.compare(RESYNC)

    def test_bytes(self):
        self.compare(BYTES)

    def test_names(self):
        self.compare(NAMES)


if __name__ == "__main__":
    unittest.main()
