#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""/? on every command: its page of HELP.DAT (help/help.txt), or a line of
what it takes without that file. Where /? counts is compared with MS-DOS 5;
the words are ours. Different: help comes first, MS-DOS 5's tools stop at a
wrong argument before it, and its TREE /? gives errorlevel 1."""
import pathlib, re, subprocess, sys, tempfile, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import mkdist, mkhelp, reference
from mkimage import mt
B = ROOT / "build"
PAGES = {name: page for names, page in mkhelp.pages((ROOT / "help/help.txt").read_text()) for name in names}
# the shell's, from its own table
BUILTIN = re.findall(r"^\s+command '(\w+)'", (ROOT / "command/text.asm").read_text(), re.M)
TOOLS = sorted(f[:-4] for f in mkdist.FILES + mkdist.TOOLS + mkdist.NET
               if f.endswith(".com") and f not in ("command.com", "cmdlite.com"))


def empty(path):
    path.write_bytes(bytes(737280))
    subprocess.run(["mformat", "-i", path, "-f", "720", "::"], check=True)
    f = path.with_name("f.txt")
    f.write_bytes(b"a\r\n/? x\r\n")
    mt("mcopy", str(path), f, "::F.TXT")
    f.write_bytes(b"@echo arg %1\r\n")
    mt("mcopy", str(path), f, "::L.BAT")


def boot(tmp, tools, shell="command.com", help_dat=True):
    old, reference.SHELL = reference.SHELL, shell
    try:
        return reference.lionsdos(tmp, [*tools, *([B / "help.dat"] if help_dat else [])])
    finally:
        reference.SHELL = old


def asked(names, tools=(), **more):
    """What "name /?" writes for each, from a batch file; "" at the end if
    no errorlevel was other than 0."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        disk, bat = tmp / "work.img", tmp / "all.bat"
        empty(disk)
        bat.write_bytes(b"@echo off\r\n" + b"".join(
            f"{n} /? > {n}.OUT\r\nif errorlevel 1 echo {n} >> LEVEL.TXT\r\n".encode() for n in names))
        mt("mcopy", str(disk), bat, "::ALL.BAT")
        reference.run(boot(tmp, tools, **more), disk, ["all"], timeout=120)
        def text(name):
            return subprocess.run(["mtype", "-i", disk, "::" + name], capture_output=True,
                                  encoding="cp437").stdout.replace("\r\n", "\n")
        return [text(n + ".OUT") for n in names] + [text("LEVEL.TXT")]


def run(commands, tools, ms=False):
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        disk = tmp / "work.img"
        empty(disk)
        return reference.run((reference.msdos if ms else boot)(tmp, tools), disk, commands)


class Help(unittest.TestCase):
    def test_complete(self):
        """A page for every command, and none for what is not there."""
        self.assertEqual(sorted(PAGES), sorted(set(BUILTIN) | {t.upper() for t in TOOLS} | {"COMMAND", "LUA", "SSH"}))
        for name, page in PAGES.items():
            self.assertTrue(any(line.split()[:1] and line.split()[0] in PAGES for line in page[1:]), name)

    def pages(self, names, tools=(), **more):
        got = asked(names, tools, **more)
        for name, page in zip(names, got):
            with self.subTest(name=name):
                self.assertEqual(page, "\n".join(PAGES[name]) + "\n")
        self.assertEqual(got[-1], "")

    def test_shell(self):
        self.pages(BUILTIN + ["COMMAND"])

    def test_lite(self):
        self.pages(BUILTIN + ["COMMAND"], shell="cmdlite.com")

    def test_tools(self):
        self.pages([t.upper() for t in TOOLS], TOOLS)

    def test_without(self):
        """Without HELP.DAT one line: its name and what it takes."""
        names = BUILTIN + ["COMMAND"] + [t.upper() for t in TOOLS]
        got = asked(names, TOOLS, help_dat=False)
        for name, line in zip(names, got):
            with self.subTest(name=name):
                self.assertRegex(line, rf"^{name}( .{{,72}})?\n$")
                self.assertEqual(" " in line, name not in ("CLS", "EXIT", "PAUSE", "SHIFT", "VER", "LSBLK"))
        self.assertEqual(got[-1], "")
        self.assertEqual(asked(["DIR"], shell="cmdlite.com", help_dat=False), ["DIR: no HELP.DAT along PATH\n", ""])

    @unittest.skipUnless((B / "lua.exe").exists(), "no LUA.EXE")
    def test_lua(self):
        """Built in, as LUA.EXE may be alone on the tools disk."""
        self.assertEqual(run(["lua /?"], [B / "lua.exe"])[0].split("\n")[0], "LUA [options] [script [arguments]]")

    def test_where(self):
        """Where on the line /? counts, for the shell and for tools."""
        commands = ["dir x /? /w", "dir/?", 'dir "/?"', "dir x/?y", "copy f.txt /? g", "md x/?", "call l /?",
                    "l /?", "echo /?", "echo a /?", "echo hello/?", "rem /?", "rem a /?", "set /?", "set x=/?", "set",
                    "path /?", "if /?", "if a==a /?", "if a==b dir /?", "if a==a echo /?", "for /?", "lh mem /?",
                    "command /c dir /?", "/?", "dir /? > z", "type z", "type f.txt | more /?", "tree x/?", "tree /?x",
                    'find "/?" f.txt', 'find "a" f.txt /?', "xcopy a b /?", "sort /? < f.txt", "loadfix l /?"]
        ms = ["MORE.COM", "TREE.COM", "FIND.EXE", "XCOPY.EXE", "SORT.EXE", "LOADFIX.COM"]
        want = run(commands, ms, ms=True)
        got = run(commands, ["more", "tree", "find", "xcopy", "sort", "loadfix"])
        ours = {page[0] for page in PAGES.values()}
        for command, w, g in zip(commands, want, got):
            with self.subTest(command=command):
                help_ = g.split("\n")[0] in ours
                # MS-DOS 5's: a sentence, an empty line, the command in capitals
                self.assertEqual(help_, bool(re.match(r"[A-Z][^\n]*(\n[^\n]+)?\.\n\n( *[A-Z]+\b|\S)", w)), (w, g))
                if not help_:
                    self.assertEqual(g, w)


if __name__ == "__main__":
    unittest.main()
