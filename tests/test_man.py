# SPDX-License-Identifier: GPL-3.0-only
"""MAN.COM and MAN.DAT, the manual: every page as help/man.txt has it, shown
like LESS shows a text or printed."""
import pathlib, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / "tools"))
import mkdist, mkman
import reference
from reference import B, ROOT, mt
from test_help import empty
from vm import VM, XT, XT_BIN, keynames

HELP = (ROOT / "help" / "help.txt").read_text()
MAN = (ROOT / "help" / "man.txt").read_text()
PAGES = {name: "".join(line + "\n" for line in page) for names, page in mkman.pages(HELP, MAN) for name in names}
DISK = ["man", B / "man.dat"]


class Man(unittest.TestCase):
    def test_complete(self):
        """A page for every program and module of ours on the disks."""
        files = mkdist.FILES + mkdist.TOOLS
        parts = {"cmdlite", "lionsdos",                         # in COMMAND's and others' pages
                 "msmseser", "lgmseser", "whmseser", "msmseps2", "lgmseps2", "whmseps2"}
        for name in {f[:-4] for f in files if f.endswith((".com", ".exe", ".kmd"))} - parts:
            self.assertIn(name.upper(), PAGES)

    def test_pages(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk, bat = tmp / "work.img", tmp / "all.bat"
            empty(disk)
            bat.write_bytes(b"@echo off\r\nmd o\r\n" + b"".join(
                f"a:man {n.lower()} > o\\{n}.O\r\nif errorlevel 1 echo {n} >> LEVEL.TXT\r\n".encode() for n in PAGES))
            mt("mcopy", str(disk), bat, "::ALL.BAT")
            got = reference.run(reference.lionsdos(tmp, DISK), disk, ["all", "type level.txt"], timeout=300)
            self.assertEqual(got[1], "")
            out = tmp / "out"
            out.mkdir()
            mt("mcopy", str(disk), "::O/*", out)
            for name, page in PAGES.items():
                with self.subTest(name=name):
                    self.assertEqual((out / f"{name}.O").read_bytes().decode().replace("\r\n", "\n"), page)

    def test_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = tmp / "work.img"
            empty(disk)
            got = reference.run(reference.lionsdos(tmp, [*DISK, "more"]), disk, [
                "a:man config.sys | a:more|!<ctrl+c>", "a:man chdir > x", "type x", "a:man nosuch",
                "if errorlevel 1 echo 1", "copy a:man.com", "man ver", "a:man /?"])
        self.assertIn("CONFIG.SYS: how the system", got[0])
        self.assertIn("SEE ALSO: MD RD TREE PROMPT", got[2])
        self.assertEqual(got[3:5], ["No page about NOSUCH; MAN alone lists all", "1"])
        self.assertEqual(got[6], "No MAN.DAT next to MAN.COM")

    def look(self, vm):
        """Alone it lists the pages; the keys are LESS's."""
        vm.wait_for("A:\\>")
        vm.type(keynames("man\n"))
        screen = vm.wait_for("h help  q quit")
        self.assertTrue(screen.startswith("The manual of LionsDOS."), screen)
        self.assertRegex(screen, r"\n INDEX  line 1 of \d+ ")
        vm.type(keynames("/truename\n"))
        vm.wait_for("as DOS sees it.")
        vm.type("q")
        vm.wait_for("A:\\>man")
        vm.type(keynames("cls\nman xcopy\n"))
        screen = vm.wait_for("XCOPY  line 1")
        self.assertTrue(screen.startswith("XCOPY\n\nCopies files and directory trees."), screen)
        vm.type("q")

    def test_look(self):
        with tempfile.TemporaryDirectory() as tmp:
            with VM(reference.lionsdos(pathlib.Path(tmp), DISK)) as vm:
                self.look(vm)

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt(self):
        with tempfile.TemporaryDirectory() as tmp:
            with XT(str(reference.lionsdos(pathlib.Path(tmp), DISK)), "720k") as vm:
                self.look(vm)
                vm.wait_for("A:\\>man")
                vm.type(keynames("cls\nman emm386\n"))      # a long one: how long it takes
                start = vm.ms
                vm.wait_for("EMM386  line 1")
                self.assertLess(vm.ms - start, 5000)


if __name__ == "__main__":
    unittest.main()
