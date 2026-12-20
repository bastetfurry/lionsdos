# SPDX-License-Identifier: GPL-3.0-only
"""COMMAND.COM's edges, compared with MS-DOS 5's: the same commands give the
same screen, and the work disk ends up the same. Wording may differ: MS-DOS
says "Content of destination lost" three times, we once."""
import pathlib, re, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    files = {
        "A.TXT": b"aaa\r\n",
        "B.TXT": b"bbb\r\n",
        "EOF.TXT": b"eof\r\n\x1a",
        # bytes 256 on of an overlong line are no command of their own
        "LONG.BAT": b"@rem " + b"x" * 251 + b"echo SPLIT\r\necho after\r\n",
        "TWO.BAT": b"@echo off\r\necho one\r\necho two\r\n",
        "ECHOS.BAT": b"echo.on\r\necho.off\r\necho\r\necho off \r\necho\r\necho on\r\necho\r\n",
    }
    for name, data in files.items():
        f = path.with_name("x")
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


COPY = ["copy a.txt+*.txt all.txt", "type all.txt", "copy *.txt cat.txt", "type cat.txt",
        "copy b.txt+a.txt a.txt", "type a.txt", "copy .\\b.txt+eof.txt b.txt", "type b.txt",
        "copy eof.txt+eof.txt e2.txt", "type e2.txt", "copy a.txt /y c.txt", "dir /b"]

BATCH = ["long", "two > out.txt", "type out.txt", "two | find \"one\"", "type a.txt | find \"a\" | find \"a\"",
         "echos",
         "if errorlevel 256 echo yes", "if errorlevel foo echo yes",
         "if errorlevelxyz 0 echo yes", "if errorlevel 0 echo yes"]


def wording(text):
    text = re.sub(r"(Content of destination lost before copy\n)+", r"\1", text)
    return text.replace("Invalid switch -  /", "Invalid switch - /")


@unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
class Command(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["FIND.EXE"], ["find"], normalize=wording)

    def test_copy(self):
        self.compare(COPY)

    def test_batch(self):
        self.compare(BATCH)


if __name__ == "__main__":
    unittest.main()
