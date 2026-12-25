# SPDX-License-Identifier: GPL-3.0-only
"""PRINT, compared with MS-DOS 5's: the same commands give the same screen
and the printer the same bytes (tabs, ^Z, a form feed after each file, the
notes when files are canceled). The big file prints while the commands go
on; where a cancel cuts it differs, so its lines are left out before the
printers are compared.

Left out of the comparison: the errorlevel (MS-DOS 5's PRINT: always 0;
ours: 1 when it stops on an error) and /? (our own words)."""
import pathlib, re, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import B, mt
from test_dos import MSDOS5
from vm import QEMU, VM

MS = reference.MSTOOLS
BIG = b"".join(b"line %05d of the big file, some text to fill it up a bit\r\n" % i
               for i in range(4000))
LINE = BIG[:BIG.index(b"\r")]
FILES = {"A.TXT": b"hello\tworld\r\nab\tc\r\n", "B.TXT": b"bee\fpage2\r\n",
         "C.TXT": b"see\r\n\x1aafter z\r\n", "BIG.TXT": BIG}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    for name, data in FILES.items():
        f = path.with_name("x")
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)
    mt("mmd", str(path), "::DIR")


SMALL = [
    "print|", "print", "print a.txt", "print", "print nothere.txt", "print a.txt b.txt c.txt",
    "print", "print /t", "print ?.txt", "print /c a.txt b.txt", "print /p a.txt /c b.txt",
    "print /d:lpt2", "print /x", "print /b:1000", "print c:\\x.txt", "print dir",
    "print b:\\", "print > o1.txt", "print nothere.txt > o2.txt", "print /c x > o3.txt",
    "print nul", "print a.txt > o4.txt", "print *.zzz", "print dir\\", "t /Q"]

QUEUE = [
    "print /d:prn /q:4 big.txt a.txt > o1.txt", "print", "print b.txt a.txt", "print a.txt",
    "print a.txt > o2.txt", "print /c a.txt", "print /c nothere.txt > o3.txt", "print /c big.txt",
    "print", "print big.txt a.txt b.txt", "print /t", "print", "print big.txt /c", "print /p",
    "print big.txt", "print c:\\x.txt", "print b:\\", "print /c b.txt /p a.txt", "print"]

OPTIONS = [
    "print /q:2 a.txt", "print /q:33 a.txt", "print /q:32 /b:100 a.txt", "print /b:20000 a.txt",
    "print /u:256 a.txt", "print /s:0 /m:300 a.txt", "print /d: a.txt", "print /d:lpt1 /x",
    "print /x /d:lpt1", "print /q:x", "print /B:512X", "print /m:1x", "print /dlpt1",
    "print /d:prn /q:4 /q:5", "print|foo", "print /d:foo",
    "print /d:lpt1: /b:4096 /u:5 /m:10 /s:20 /q:5 /t:3 /c:1 /p a.txt b.txt", "print a.txt",
    "print /u:0 a.txt", "print /d:prn", "print /t /c /p", "print /q"]


def lines(data):
    """The printer's bytes without the big file's lines, whole or cut: each
    run of them is one NUL, "big", NUL"""
    data = re.sub(rb"[ -~]*(?=\r\n\n(?:File|All))", b"", data)    # cut by a note
    data = re.sub(rb"(?:line \d{5}[ -~]*\r\n)+", b"\0big\0", data)
    end = re.search(rb"[ -~]*\Z", data).group()                   # cut at the end
    if end and re.fullmatch(re.escape(LINE[:len(end)]).replace(b"0", rb"\d"), end):
        data = data[:-len(end)].removesuffix(b"\0big\0") + b"\0big\0"
    return data


@unittest.skipUnless(MSDOS5.exists() and (MS / "PRINT.EXE").exists(), "no MS-DOS 5 PRINT")
class Print(unittest.TestCase):
    def compare(self, commands):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            t = tmp / "T.COM"                       # the test helper, on both
            shutil.copyfile(B / "t.com", t)
            reference.compare(self, disk, commands, [MS / "PRINT.EXE", t], ["print", t],
                              extra=lambda side: ["-parallel", f"file:{tmp}/{side}-lpt1"])
            return [lines((tmp / f"{side}-lpt1").read_bytes()) for side in ("ms", "ours")]

    def test_small(self):
        ms, ours = self.compare(SMALL)
        self.assertEqual(ours, ms)
        self.assertIn(b"hello   world\r\nab      c\r\n\x0c", ours)

    def test_queue(self):
        ms, ours = self.compare(QUEUE)
        self.assertEqual(ours, ms)
        if VM is not QEMU:                  # 86Box's printer is done before that
            return
        self.assertIn(b"\r\n\nFile B:\\BIG.TXT canceled by operator\r\x0c\x07", ours)
        self.assertIn(b"\r\n\nAll files canceled by operator\r\x0c\x07", ours)

    def test_options(self):
        ms, ours = self.compare(OPTIONS)
        self.assertEqual(ours, ms)


class Ours(unittest.TestCase):
    def test_ours(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = reference.lionsdos(tmp, ["print", "mem"])
            work = tmp / "work.img"
            disk(work)
            lpt = tmp / "lpt1"
            out = reference.run(boot, work, [
                "print /x", "if errorlevel 1 echo EL1", "print|foo", "if errorlevel 1 echo EL1",
                "print /?", "print /d:lpt1 a.txt", "if errorlevel 1 echo EL1", "mem /v",
                "print a.txt", "print"], extra=["-parallel", f"file:{lpt}"])
            printed = lpt.read_bytes()
        self.assertEqual(out[1], "EL1")
        self.assertEqual(out[3], "EL1")
        self.assertIn("PRINT [/D:device]", out[4])
        self.assertEqual(out[6], "")
        size = next(int(l.split()[0]) for l in out[7].splitlines() if "PRINT" in l)
        self.assertLess(size, 4096)             # with the queue and the buffer
        self.assertEqual(printed, 2 * b"hello   world\r\nab      c\r\n\x0c")


class OnTheXT(unittest.TestCase):
    """On MartyPC's IBM XT: a file printed (to NUL) on the timer while DIR
    and TYPE read the same diskette in front, and at the prompt."""
    def test_xt(self):
        from reference import build
        from vm import XT, keynames
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            files = []
            for name, data in (("BIG.TXT", BIG[:8000]), ("A.TXT", FILES["A.TXT"])):
                (tmp / name).write_bytes(data)
                files.append((tmp / name, name))
            boot = tmp / "boot.img"
            build(boot, "360", reference.B / "boot.bin", reference.B / "mbr.bin",
                  [(reference.B / "lionsdos.sys", "LIONSDOS.SYS"),
                   (reference.B / "command.com", "COMMAND.COM"),
                   (reference.B / "print.com", "PRINT.COM")] + files)
            with XT(str(boot), "360k") as xt:
                def until(text, ms=60000):
                    for _ in range(ms // 100):
                        if xt.screen().rstrip().endswith(text):
                            return xt.screen()
                        xt.run(100)
                    self.fail(f"no {text!r}:\n{xt.screen()}")

                xt.wait_for("A:\\>")
                xt.type(keynames("print /d:nul big.txt big.txt\n"))
                self.assertIn("BIG.TXT is in queue", until("A:\\>"))
                xt.type(keynames("cls\ndir\n"))
                screen = until("A:\\>")
                self.assertIn("COMMAND  COM", screen)
                self.assertRegex(screen, r"5 file\(s\)")
                xt.type(keynames("cls\ntype a.txt\n"))
                self.assertIn("hello   world", until("A:\\>"))
                for _ in range(60):             # and done, at the prompt
                    xt.type(keynames("cls\nprint\n"))
                    if "PRINT queue is empty" in until("A:\\>"):
                        break
                    xt.run(2000)
                else:
                    self.fail(xt.screen())


if __name__ == "__main__":
    unittest.main()
