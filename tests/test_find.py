# SPDX-License-Identifier: GPL-3.0-only
"""FIND, compared with MS-DOS 5's FIND.EXE: the same commands give the same
screen, and what they wrote into files byte for byte the same."""
import pathlib, subprocess, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

MSFIND = reference.MSTOOLS / "FIND.EXE"

FILES = {
    "A.TXT": b"Hello World\r\nhello again\r\nno match here\r\nHELLO caps\r\n"
             b"say \"hi\" there\r\nlast line no end",
    "B.TXT": b"one\r\ntwo hello\r\n\x1aafter z hello\r\n",
    "LF.TXT": b"lf hello\nsecond\nthird hello\n",
    "CR.TXT": b"cr only\rhello\rmore\r\n",
    "TAB.TXT": b"a\thello\r\n",
    "EMPTY.TXT": b"",
    "MIDZ.TXT": b"one hello\r\nabc hello\x1adef\r\n",
    "ZEROS.TXT": b"x\r\na\x00b hello\r\na\x00hello\r\n\x00\r\n",
    "HUGE.TXT": b"y" * 5000 + b"hello\r\nnext hello\r\n",
    "GIANT.TXT": b"z" * 40000 + b"hello\r\nafter hello\r\n",
    "L4096.TXT": b"w" * 4095 + b"\r\nhello\r\n" + b"v" * 4096 + b"\r\nhello\r\n"
                 + b"u" * 4094 + b"\r\nhello\r\n",
    "HI.TXT": "Grüße hello\r\nGRÜSSE\r\nàçé\r\n".encode("cp437"),
    "U.BAT": "@echo off\r\nfind /i \"grüsse\" hi.txt\r\nfind /i \"grüße\" hi.txt\r\n"
             "find /i \"GRÜ\" hi.txt\r\nfind /i \"ACE\" hi.txt\r\n".encode("cp437"),
}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    for name, data in FILES.items():
        f = path.with_name(name)
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)
    mt("mmd", str(path), "::SUB")


def contents(path):
    """Every file in the root directory, with what is in it."""
    names = subprocess.run(["mdir", "-b", "-i", str(path), "::"], check=True,
                           capture_output=True, text=True).stdout.split()
    return {n: subprocess.run(["mtype", "-i", str(path), n], check=True,
                              capture_output=True).stdout
            for n in sorted(names) if not n.endswith("/SUB")}


SEARCH = ['find "hello" a.txt', 'find /i "hello" a.txt', 'find /c "hello" a.txt',
          'find /n "hello" a.txt', 'find /v "hello" a.txt', 'find /v /c /n "hello" a.txt',
          'find /N "hello" a.txt', 'find "hello" /n a.txt', 'find /I "Hello" A.TXT',
          'find "hello" a.txt b.txt', 'find "hello" a.txt,b.txt', 'find "hello";a.txt',
          'find "hello" a.txt;b.txt', 'find/c "hello" a.txt', 'find /c/n "hello" a.txt',
          'find "hello"a.txt', 'find "hello" a.txt/c', 'find "hello" b:a.txt',
          'find "hello" b:\\a.txt', 'find /c "q" a.txt a.txt', 'find "" a.txt',
          'find /v "" a.txt', 'find /c /v "" a.txt', 'find """hi""" a.txt',
          'find "hello" lf.txt', 'find "hello" cr.txt', 'find "hello" tab.txt',
          'find "hello" empty.txt', 'find /c "hello" empty.txt', 'find /c "hello" b.txt',
          'find /v /n "hello" lf.txt', 'find /c "hello" nul', 'u']

BYTES = ['find /v "hello" a.txt > o1.txt', 'find "hello" lf.txt > o2.txt',
         'find /n "hello" a.txt b.txt > o3.txt', 'find "hello" nofile.txt > o4.txt',
         'find > o5.txt', 'find /c "x" a.txt nofile b.txt > o6.txt',
         'type a.txt | find /v "hello" > o7.txt', 'find "hello" huge.txt > o8.txt',
         'find "hello" giant.txt > o9.txt', 'find "hello" midz.txt > oa.txt',
         'find /n /v "q" zeros.txt > ob.txt', 'find /n "hello" zeros.txt > oc.txt',
         'find /n /v "zz" huge.txt > od.txt', 'find /n /v "q" l4096.txt > oe.txt',
         'find /n "hello" l4096.txt > of.txt', 'find /c "hello" < a.txt > og.txt',
         'find "hello" sub > oh.txt', 'find /c "y" huge.txt > oi.txt',
         'find /c "yyyy" giant.txt > oj.txt', 'find /v "hello" > ok.txt < cr.txt']

ERRORS = ['find "hello" *.txt', 'find "hello" nofile.txt', 'find "hello" \\nodir\\a.txt',
          'find "hello" a.txt nofile.txt b.txt', 'find hello a.txt', 'find', 'find "hello',
          'find /x "hello" a.txt', 'find /nc "hello" a.txt', 'find "a" /', 'find /v',
          'find /c', 'find "x" /x a.txt', 'find hello /x', 'find "hello" a.txt=b.txt',
          'find "hello" sub', 'find "hello" nofile', 'if errorlevel 1 echo one',
          'find', 'if errorlevel 1 echo one', 'find /x "a"', 'if errorlevel 1 echo one',
          'find "zzz" a.txt', 'if errorlevel 1 echo one', 'find "hello" a.txt "b.txt"']

INPUT = ['find "hello" < a.txt', 'type b.txt | find /n "hello"',
         'find /c "hello" < a.txt', 'find "h" con|hello|!<ctrl+z>|!<ret>',
         'find /v "hello" con|abc|hello|!<ctrl+z>|!<ret>']


@unittest.skipUnless(MSDOS5.exists() and MSFIND.exists(), f"no {MSFIND}")
class Find(unittest.TestCase):
    def compare(self, commands):
        reference.compare(self, disk, commands, ["FIND.EXE"], ["find"], state=contents)

    def test_search(self):
        self.compare(SEARCH)

    def test_bytes(self):
        self.compare(BYTES)

    def test_errors(self):
        self.compare(ERRORS)

    def test_input(self):
        self.compare(INPUT)


if __name__ == "__main__":
    unittest.main()
