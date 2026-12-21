# SPDX-License-Identifier: GPL-3.0-only
"""DOSKEY, compared with MS-DOS 5's: its messages, the macros, and the keys
(screen by screen). Then what is ours alone: Tab completes file names."""
import pathlib, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import B, mt
from test_dos import MSDOS5


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    for name, text in (("ALPHA.TXT", b"first\r\n"), ("ALPINE.TXT", b"second\r\n")):
        f = path.with_name(name)
        f.write_bytes(text)
        mt("mcopy", str(path), f, "::" + name)
    mt("mmd", str(path), "::SUBDIR")


MESSAGES = [
    "doskey /history", "doskey /macros", "doskey", "if errorlevel 1 echo EL", "doskey",
    "doskey /reinstall", "doskey ls=dir /w $*", "doskey d=echo one $T echo two $1 $2 $$ $g x",
    "doskey /macros", "doskey /m", "doskey /h", "doskey LS", "doskey /x", "doskey /bufsize=100",
    "doskey /insert", "doskey /overstrike", "doskey a=b c=d", "doskey =x", "doskey dd= echo hi",
    "doskey /history /macros", "d a b", "type x", "dd", " dd", "doskey dd=", "doskey /m",
    "doskey e=echo [$1] [$2] [$*] $9.", "e  x   y  z", "doskey f=echo f$Techo g$T$Techo h", "f",
    "doskey g=echo $q $", "g"]

KEYS = [
    "doskey", "echo one", "echo two", "echo three", "echo two",
    "rem|!<up>|!<up>|!<up>|",
    "rem a|!<up>|!<down>|!<down>|!<esc>|echo esc",
    "rem b|!<pgup>|!<esc>|",               # (the oldest: a CLS)
    "rem c|!<pgdn>|",
    "rem d|!<f7>|!<esc>|",
    "rem e|!e|!<f8>|!<f8>|!<f8>|!<esc>",
    "rem f|!<f9>|!4||",                     # (F9 only puts it there)
    "rem g|!echo abcdef|!<home>|!<right>|!X|!<insert>|!Y|!<end>|!Z|",
    "rem h|!echo abc def ghi|!<ctrl+left>|!<ctrl+left>|!<ctrl+end>|",
    "rem i|!echo abc def|!<left>|!<left>|!<delete>|!<backspace>|",
    "doskey /h"]


class Doskey(unittest.TestCase):
    def setUp(self):
        if not (MSDOS5.exists() and (reference.MSTOOLS / "DOSKEY.COM").exists()):
            self.skipTest("no MS-DOS 5 DOSKEY")

    def test_messages(self):
        reference.compare(self, disk, MESSAGES, [reference.MSTOOLS / "DOSKEY.COM"], ["doskey"])

    def test_keys(self):
        reference.compare(self, disk, KEYS, [reference.MSTOOLS / "DOSKEY.COM"], ["doskey"],
                          snap=True)

    def test_no_room(self):
        """INT 2Fh 4810h with a buffer that takes nothing: refused, AX as it
        was, nothing written behind the buffer's head (T /K)"""
        with tempfile.TemporaryDirectory() as tmp:
            t = pathlib.Path(tmp) / "T.COM"
            shutil.copyfile(B / "t.com", t)
            reference.compare(self, disk, ["doskey", "t /K|!abc|"],
                              [reference.MSTOOLS / "DOSKEY.COM", t], ["doskey", t])


class Ours(unittest.TestCase):
    def test_tab(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = reference.lionsdos(tmp, ["doskey"])
            work = tmp / "work.img"
            disk(work)
            out = reference.run(boot, work, [
                "doskey",
                "rem|!type al|!<tab>|",             # the first that fits
                "rem|!type AL|!<tab>|!<tab>|",      # the next; as typed: capitals
                "rem|!type al|!<tab>|!<tab>|!<tab>|",   # and round again
                "rem|!type b:\\alp zz|!<left>|!<left>|!<left>|!<tab>|!<tab>|",   # inside
                "rem|!cd su|!<tab>|",               # directories too
                "cd", "cd \\",
                "rem|!type nothing|!<tab>|",
                "doskey /h"])
        self.assertEqual(out[1].splitlines()[-1], "first")
        self.assertIn("type ALPINE.TXT", out[2])
        self.assertEqual(out[2].splitlines()[-1], "second")
        self.assertEqual(out[3].splitlines()[-1], "first")
        self.assertIn("type b:\\alpine.txt zz", out[4])
        self.assertEqual(out[6], "B:\\SUBDIR")
        self.assertIn("File not found", out[8])
        self.assertIn("cd subdir", out[9].splitlines())

    def test_small(self):
        """Resident, with its 512 byte buffer: less than MS-DOS 5's 4,128 bytes."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = reference.lionsdos(tmp, ["doskey", "mem"])
            work = tmp / "work.img"
            disk(work)
            out = reference.run(boot, work, ["doskey", "mem /v"])
        size = next(int(l.split()[0]) for l in out[1].splitlines() if "DOSKEY" in l)
        self.assertLess(size, 4128)


if __name__ == "__main__":
    unittest.main()
