#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""EDIT: what it does to files, what it shows, and how fast it is on an XT.

On the emulated 4.77 MHz 8088 with CGA, the time from a key to the last
change on the screen is measured: a key in a line must not cost a whole
screen.
"""
import pathlib, re, subprocess, sys, tempfile, time, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt
from vm import VM, XT, XT_BIN, keynames
B = ROOT / "build"
LINES = b"".join(b"line %03d: the quick brown fox jumps over the lazy dog\r\n" % i
                 for i in range(200))


class Edit(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)

    def disk(self, files, fmt="720"):
        img = self.tmp / "disk.img"
        extra = []
        for name, data in files.items():
            path = self.tmp / name
            path.write_bytes(data)
            extra.append((path, name.upper()))
        build(img, fmt, B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
               (B / "edit.com", "EDIT.COM")] + extra)
        return img

    def keys(self, vm, *steps):
        """Text to type (| is Enter), or @key for one key such as @ctrl+k."""
        for step in steps:
            vm.type(step[1:] if step.startswith("@") else keynames(step.replace("|", "\n")))
            time.sleep(0.3)
        time.sleep(0.5)
        return vm.screen()

    def file(self, img, name):
        return subprocess.run(["mtype", "-i", str(img), "::" + name], check=True,
                              capture_output=True).stdout

    def test_editing(self):
        """Cut, paste, join, search, insert, write: the file has the result."""
        img = self.disk({"t.txt": b"first line\r\nsecond\tline\r\nthird line\r\n"})
        with VM(img, keep=True) as vm:
            vm.wait_for(">")
            screen = self.keys(vm, "edit t.txt|")
            self.assertIn("[ Read 3 lines ]", screen)
            self.assertIn("second  line", screen)           # the tab to column 8
            screen = self.keys(vm, "@ctrl+k", "@down", "@ctrl+u", "@home", "@backspace",
                               "@ctrl+w", "third|", "X", "@ctrl+c")
            self.assertIn("Modified", screen.splitlines()[0])
            self.assertIn("line 2/3 (66%), col 12/22 (54%), char 23/34 (67%)", screen)
            screen = self.keys(vm, "@ctrl+o", "|")
            self.assertIn("[ Wrote 2 lines ]", screen)
            self.assertNotIn("Modified", screen.splitlines()[0])
            screen = self.keys(vm, "@ctrl+x")
            self.assertIn("A:\\>edit t.txt", screen)            # the old screen is back
        self.assertEqual(self.file(img, "T.TXT"), b"second\tline\r\nfirst lineXthird line\r\n")

    def test_new_file(self):
        """A new file, asked about when leaving; LF-only and ^Z files are read
        right; written lines end in CR LF, the last one too."""
        img = self.disk({"unix.txt": b"one\ntwo\r\nthree\x1aGARBAGE"})
        with VM(img, keep=True) as vm:
            vm.wait_for(">")
            screen = self.keys(vm, "edit new.txt|")
            self.assertIn("[ New File ]", screen)
            screen = self.keys(vm, "hello|world", "@ctrl+x")
            self.assertIn("Save modified buffer?", screen)
            screen = self.keys(vm, "y")
            self.assertIn("File Name to Write: NEW.TXT", screen)
            self.keys(vm, "|")
            vm.wait_for("A:\\>")
            screen = self.keys(vm, "cls|edit unix.txt|")
            self.assertIn("[ Read 3 lines ]", screen)
            self.assertNotIn("GARBAGE", screen)
            self.keys(vm, "@ctrl+e", "!", "@ctrl+x", "y", "|")
            vm.wait_for("A:\\>")
            screen = self.keys(vm, "cls|edit nothing.txt|", "x", "@ctrl+x", "@ctrl+c")
            self.assertIn("Cancelled", screen)                 # still in the editor
            self.keys(vm, "@ctrl+x", "n")
            vm.wait_for("A:\\>")
        self.assertEqual(self.file(img, "NEW.TXT"), b"hello\r\nworld\r\n")
        self.assertEqual(self.file(img, "UNIX.TXT"), b"one!\r\ntwo\r\nthree\r\n")
        self.assertNotIn(b"NOTHING", subprocess.run(["mdir", "-i", str(img), "::"],
                                                    capture_output=True).stdout)

    def test_full_disk(self):
        """Saving needs more room than the disk has: the file stays as it was
        (it was emptied first, then written as far as it went)"""
        big = b"".join(b"%050d\n" % i for i in range(400))     # LF only: CRs to come
        img = self.disk({"big.txt": big})
        free = subprocess.run(["mdir", "-i", str(img), "::"], check=True,
                              capture_output=True, text=True).stdout
        free = int(re.search(r"([\d ]+) bytes free", free).group(1).replace(" ", ""))
        (self.tmp / "fill").write_bytes(bytes(free))
        mt("mcopy", str(img), self.tmp / "fill", "::FILL.DAT")
        with VM(img, keep=True) as vm:
            vm.wait_for(">")
            self.keys(vm, "edit big.txt|")
            screen = self.keys(vm, "@ctrl+o", "|")
            self.assertNotIn("Wrote", screen)
            self.keys(vm, "@ctrl+x", "n")
        self.assertEqual(self.file(img, "BIG.TXT"), big)

    def test_write_cancelled(self):
        """A name begun at ^O and given up (Esc, or nothing): the next ^O
        offers the old one again"""
        img = self.disk({"t.txt": b"one\r\n"})
        with VM(img, keep=True) as vm:
            vm.wait_for(">")
            self.keys(vm, "edit t.txt|", "x")
            self.keys(vm, "@ctrl+o", "@backspace", "@backspace", "q", "@esc")
            self.keys(vm, "@ctrl+o", "@backspace", "@backspace", "@backspace", "@backspace",
                      "@backspace", "|")
            screen = self.keys(vm, "@ctrl+o", "|")
            self.assertIn("Wrote", screen)
            self.keys(vm, "@ctrl+x")
        self.assertEqual(self.file(img, "T.TXT"), b"xone\r\n")

    def test_view(self):
        """Pages, the ends of the text, long lines, the help."""
        img = self.disk({"big.txt": LINES})
        with VM(img, keep=True) as vm:
            vm.wait_for(">")
            rows = self.keys(vm, "edit big.txt|").splitlines()
            self.assertTrue(rows[1].startswith("line 000"), rows)
            self.assertTrue(rows[21].startswith("line 020"), rows)
            rows = self.keys(vm, "@ctrl+v").splitlines()
            self.assertTrue(rows[1].startswith("line 020"), rows)
            rows = self.keys(vm, "@ctrl+y").splitlines()
            self.assertTrue(rows[1].startswith("line 000"), rows)
            rows = self.keys(vm, "@ctrl+end").splitlines()
            self.assertIn("line 199", "\n".join(rows))
            rows = self.keys(vm, "@ctrl+home", "@down", "@down").splitlines()
            self.assertTrue(rows[1].startswith("line 000"), rows)
            rows = self.keys(vm, "@end", "-" * 40).splitlines()   # 95 long: shifted
            self.assertTrue(rows[3].startswith("<"), rows[3])
            self.assertIn("lazy dog" + "-" * 40, rows[3])
            rows = self.keys(vm, "@home").splitlines()
            self.assertTrue(rows[3].startswith("line 002") and rows[3].endswith(">"), rows[3])
            screen = self.keys(vm, "@ctrl+g")
            self.assertIn("in the manner of nano", screen)
            rows = self.keys(vm, "x").splitlines()                # any key: back, no x
            self.assertTrue(rows[3].startswith("line 002"), rows[3])
            screen = self.keys(vm, "@ctrl+w", "line 150|")
            self.assertIn("line 150", screen)
            screen = self.keys(vm, "@ctrl+c")
            self.assertIn("line 151/201", screen)
            screen = self.keys(vm, "@ctrl+w")
            self.assertIn("Search [line 150]:", screen)
            screen = self.keys(vm, "|")                         # Enter: the same again
            self.assertIn("[ Search Wrapped ]", screen)
            screen = self.keys(vm, "@ctrl+c")
            self.assertIn("line 151/201", screen)
            screen = self.keys(vm, "@ctrl+w", "no such thing|")
            self.assertIn('[ "no such thing" not found ]', screen)

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator (make emu)")
    def test_xt_speed(self):
        """On a 4.77 MHz 8088: a key in a line draws that line, Enter and
        joining lines scroll; only a page draws everything."""
        img = self.disk({"big.txt": LINES}, "360")
        vm = XT(str(img), "360k")
        self.addCleanup(vm.close)
        vm.wait_for("A:\\>")
        vm.type(keynames("edit big.txt\n"))
        vm.wait_for("line 020")
        for _ in range(10):
            vm.type("ctrl+n")

        def timed(keys):
            """ms from pressing to the screen's last change"""
            *mods, key = keys.split("+")
            for m in mods:
                vm.cmd("press " + m)
            vm.run(30)
            prev = vm.screen()
            vm.cmd("press " + key)
            t = last = 0
            while (last == 0 and t < 1000) or (last and t - last < 50):
                vm.run(1)
                t += 1
                if t == 2:
                    for k in reversed(keys.split("+")):
                        vm.cmd("release " + k)
                screen = vm.screen()
                if screen != prev:
                    last, prev = t, screen
            return last

        times = {"letter": timed("x"), "Enter": timed("ret"), "join": timed("backspace"),
                 "delete": timed("ctrl+d"), "scroll": None, "page": timed("ctrl+v")}
        for _ in range(20):
            vm.type("ctrl+n")
        times["scroll"] = timed("ctrl+n")
        print(times, file=sys.stderr)
        self.assertLess(times["letter"], 12)
        self.assertLess(times["delete"], 12)
        self.assertLess(times["Enter"], 30)
        self.assertLess(times["join"], 30)
        self.assertLess(times["scroll"], 30)
        self.assertGreater(times["page"], 4 * times["letter"])  # what was saved


if __name__ == "__main__":
    unittest.main()
