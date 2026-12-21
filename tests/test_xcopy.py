# SPDX-License-Identifier: GPL-3.0-only
"""XCOPY, compared with MS-DOS 5's XCOPY.EXE: the same commands and answers
give the same screens, and the same files, directories, attributes and
dates afterwards."""
import hashlib, os, pathlib, re, subprocess, sys, time, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5

MSXCOPY = reference.MSTOOLS / "XCOPY.EXE"
OLD = time.mktime((2020, 1, 2, 10, 30, 0, 0, 0, -1))
OLDER = time.mktime((2019, 6, 7, 8, 9, 10, 0, 0, -1))
TEXT = b"Hello World\r\nline two\r\nline three\r\n"
FILES = {
    "A.TXT": TEXT,
    "B.TXT": b"Hello world\r\nline two\r\nline 3hree\r\n",
    "C.TXT": TEXT + b"extra\r\n",
    "EMPTY.TXT": b"",
    "BIG.BIN": bytes(range(256)) * 300,
    "HID.TXT": b"hidden\r\n",
    "SYS.TXT": b"system\r\n",
    "RO.TXT": b"readonly\r\n",
    "NOARC.TXT": b"noarc\r\n",
    "OLD.TXT": b"old\r\n",
    "SUB/S1.TXT": b"s1\r\n",
    "SUB/S2.DAT": b"s2\r\n",
    "SUB/HS.TXT": b"hs\r\n",
    "SUB/DEEP/D1.TXT": b"d1\r\n",
    "SUB/DEEP/DEEPER/D2.TXT": b"d2\r\n",
    "EL.BAT": b"@echo off\r\n" + b"".join(
        b"if errorlevel %d if not errorlevel %d echo level %d\r\n" % (n, n + 1, n)
        for n in range(9)),
}
DIRS = ["SUB", "SUB/DEEP", "SUB/DEEP/DEEPER", "SUB/EMPTY", "EMPTYD", "DEST"]
ATTRS = {"HID.TXT": "+h", "SYS.TXT": "+s", "RO.TXT": "+r", "NOARC.TXT": "-a",
         "SUB/HS.TXT": "+h"}
DATES = {"OLD.TXT": OLD, "SUB/S1.TXT": OLDER}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    for d in DIRS:
        mt("mmd", str(path), "::" + d)
    for name, data in FILES.items():
        f = path.with_name(name.replace("/", "_"))
        f.write_bytes(data)
        if name in DATES:
            os.utime(f, (DATES[name], DATES[name]))
        mt("mcopy", str(path), "-m", f, "::" + name)
    for name, a in ATTRS.items():
        mt("mattrib", str(path), a, "::" + name)


def tree(path):
    """Every file and directory, with its attributes, what is in a file and
    its date when that is not today's (new files and directories get the
    time they were made, which differs between runs)."""
    run = lambda *a: subprocess.run(a, check=True, capture_output=True)
    attrs = run("mattrib", "-/", "-i", str(path), "::").stdout.decode().splitlines()
    state = {}
    for line in attrs:
        if line.strip():
            state[line[12:].strip()] = line[:12].strip()
    listing = run("mdir", "-/", "-a", "-i", str(path), "::").stdout.decode("latin1")
    today = time.strftime("%Y-%m-%d")
    where = ""
    for line in listing.splitlines():
        if line.startswith("Directory for "):
            where = line[len("Directory for "):].rstrip("/") + "/"
        m = re.match(r"(\S+)\s+(\S*)\s+(\d+) (\d{4}-\d\d-\d\d)\s+(\d+:\d\d)", line)
        if m and m.group(4) != today:
            name = m.group(1) + ("." + m.group(2) if m.group(2) else "")
            state[where + name] += " " + m.group(4) + " " + m.group(5)
    for name in state:
        if "D" not in state[name].split(" ")[0] and not name.endswith("/"):
            try:
                data = run("mtype", "-i", str(path), name).stdout
                state[name] += " " + (repr(data) if len(data) < 80 else
                                      hashlib.md5(data).hexdigest())
            except subprocess.CalledProcessError:
                pass                    # a directory
    return state


COPY = [
    "xcopy a.txt dest", "xcopy sub dest", "xcopy sub\\*.* dest2\\", "xcopy *.txt dest",
    "xcopy a.txt new.txt|!f", "xcopy b.txt new.txt|!F", "xcopy sub new2|!x|!d",
    "xcopy sub dest3 /s|!d", "xcopy sub dest4 /s /e|!D", "xcopy sub\\*.txt dest5\\ /s",
    "xcopy b:sub b:dest6\\ /s", "xcopy \\ dest7\\", "xcopy b: dest8\\",
    "xcopy a.txt dest\\x\\y\\z.txt|!f", "xcopy a.txt sub\\deep\\", "xcopy a*.t* dest9\\",
    "xcopy /s/e sub dest10\\", "xcopy sub/s dest11\\", "xcopy *.txt *.bak",
    "xcopy *.txt dest12\\*.x", "xcopy sub\\deep\\d1.txt sub", "xcopy big.bin dest",
    "xcopy ro.txt dest", "xcopy hid.txt dest", "xcopy sub\\hs.txt dest", "xcopy sub",
    "xcopy emptyd dest13 /s /e|!d", "xcopy emptyd dest14 /s|!d", "xcopy *.txt one.txt|!f",
    # the root, from a directory below it: \ and b:\ are not the current one
    "cd sub", "xcopy deep\\d1.txt \\", "del \\d1.txt", "xcopy deep\\d1.txt b:\\",
    "xcopy \\ ..\\dest15\\", "xcopy b:\\ \\dest16\\", "cd \\",
    "xcopy sub\\*.txt dest17\\*.x /s", "xcopy sub dest18\\*.x /s /e", "xcopy sub sub\\*.y /s",
]

FILTERS = [
    "xcopy *.txt dest /a", "xcopy *.txt dest2\\ /m", "xcopy *.txt dest3\\ /m",
    "xcopy *.txt dest4\\ /d:01-01-2021", "xcopy *.* dest5\\ /d:1-1-2020",
    "xcopy *.txt dest6\\ /d:01-01-2030", "el",
    "xcopy *.txt dest7\\ /p|!y|!n|!Y|!N|!x|!y|!n|!y", "xcopy a.txt dest8\\ /w|!x",
    "xcopy a.txt dest9\\ /v", "xcopy a.txt dest10\\ /a /m /v /w /p|!x", "xcopy big.bin dest10\\ /a /m /v /w /p|!x|!y",
    "xcopy sub dest11\\ /s /p|!y|!n|!y|!y", "xcopy sub dest12\\ /s /a",
    "xcopy *.txt dest13\\ /d:1/1/2021", "xcopy *.txt dest14\\ /d:1/1/2021/s", "el",
]

ERRORS = [
    "xcopy a.txt b.txt|!d", "el", "xcopy a.txt a.txt|!f", "el", "xcopy a.txt", "el",
    "xcopy . dest6 /s|!d", "el", "xcopy *.* dest /s /e", "el", "xcopy nofile dest", "el",
    "xcopy *.xyz dest", "xcopy sub\\no*.* dest", "xcopy emptyd\\*.* dest", "el",
    "xcopy /x a b", "el", "xcopy a.txt dest /x", "xcopy a.txt dest /sx", "xcopy a b c",
    "el", "xcopy", "el", "xcopy a.txt q:\\", "el", "xcopy q:a.txt dest", "xcopy sub\\ dest",
    "el", "xcopy *.txt dest /d:xx", "el", "xcopy *.txt dest /d:13-45-2020", "el",
    "xcopy *.txt dest /d", "xcopy *.txt dest /d:1-1-20", "xcopy sub dest /e", "el",
    "xcopy a.txt con|!f", "el", "xcopy ro.txt dest", "attrib +r dest\\ro.txt",
    "xcopy *.txt dest", "el", "xcopy hid.txt dest", "el",
    "xcopy *.txt dest > o1.txt", "xcopy nofile dest > o2.txt", "xcopy a.txt > o3.txt",
    "xcopy /x a b > o4.txt", "xcopy a.txt newdir > o5.txt|!d", "xcopy a.txt q:\\ > o6.txt",
    "xcopy . dest7 /s > o7.txt|!d", "xcopy a.txt dest /w > o8.txt|!x",
    "xcopy *.bin dest /p > o9.txt|!y", "xcopy ro.txt dest > oa.txt",
    "xcopy a.txt b.txt > ob.txt|!d", "xcopy sub dest /e > oc.txt",
    # an error before the copying leaves VERIFY as it was
    "verify on", "xcopy a b c", "verify", "xcopy q:a.txt dest", "verify", "verify off",
]


DEEP = "/".join(c * 8 for c in "ABCDEFGHIJKLMNOP")


def deep(path):
    """Sixteen directories of eight letters, one in the other, a file in each"""
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "::")
    for d in "DE":                      # (MS-DOS makes its target first)
        mt("mmd", str(path), "::" + d)
    parts = DEEP.split("/")
    f = path.with_name("f.txt")
    f.write_bytes(b"f\r\n")
    for n in range(1, len(parts) + 1):
        mt("mmd", str(path), "::" + "/".join(parts[:n]))
        mt("mcopy", str(path), f, "::" + "/".join(parts[:n]) + "/F.TXT")


@unittest.skipUnless(MSDOS5.exists() and MSXCOPY.exists(), f"no {MSXCOPY}")
class Xcopy(unittest.TestCase):
    def compare(self, commands):
        self.maxDiff = None
        reference.compare(self, disk, commands, ["XCOPY.EXE", "ATTRIB.EXE"],
                          ["xcopy", "attrib"], state=tree)

    def test_copy(self):
        self.compare(COPY)

    def test_filters(self):
        self.compare(FILTERS)

    def test_errors(self):
        self.compare(ERRORS)

    def test_deep(self):
        """Paths longer than DOS takes: as far as MS-DOS's XCOPY goes"""
        self.maxDiff = None
        reference.compare(self, deep, ["xcopy aaaaaaaa d\\ /s", "el",
                                       "xcopy aaaaaaaa\\bbbbbbbb\\cccccccc\\dddddddd\\eeeeeeee\\ffffffff\\gggggggg e\\ /s",
                                       "el"],
                          ["XCOPY.EXE"], ["xcopy"], state=tree)


if __name__ == "__main__":
    unittest.main()
