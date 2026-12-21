# SPDX-License-Identifier: GPL-3.0-only
"""LESS, our own (a LionsDOS extension): the screen after each key, and
how fast it scrolls on a 4.77 MHz 8088."""
import pathlib, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt, build, B
from vm import XT, XT_BIN, keynames

BIG = b"".join(b"number %05d of the big file\r\n" % i for i in range(1, 3501))  # 105 KB
FILES = {
    "LONG.TXT": b"".join(b"Line %d of the long file\r\n" % i for i in range(1, 61)),
    "WIDE.TXT": b"".join((b"%02d" % i) + b"x" * (70 + i * 7) + b"\r\n" for i in range(1, 30)),
    "BIG.TXT": BIG,
    "CTRLZ.TXT": b"before\r\n\x1aafter\r\n",
    "NOEND.TXT": b"one\r\ntwo",
    "TABS.TXT": b"a\tb\r\n12345678\tnine\r\n",
}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "::")
    for name, data in FILES.items():
        f = path.with_name(name)
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)


def rows(screen):
    return screen.split("\n")


class Less(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmpdir = tempfile.TemporaryDirectory()
        cls.tmp = pathlib.Path(cls.tmpdir.name)

    @classmethod
    def tearDownClass(cls):
        cls.tmpdir.cleanup()

    def run_less(self, commands):
        """For each command: the screens before each key, and the end"""
        work = self.tmp / "work.img"
        disk(work)
        out = reference.run(reference.lionsdos(self.tmp, ["less"]), work, commands, snap=True)
        return [o.split("\n=====\n") for o in out]

    def test_moving(self):
        S = "!<spc>"
        [s] = self.run_less([f"less long.txt|!j|{S}|!b|!G|!k|!<pgup>|!<end>|!<home>|!<down>|!q"])
        first, j, space, b, G, k, pgup, end, home, down, after = s
        self.assertEqual(rows(first)[0], "Line 1 of the long file")
        self.assertEqual(rows(first)[23], "Line 24 of the long file")
        self.assertIn("LONG.TXT  line 1 of 60", rows(first)[24])
        self.assertEqual(rows(j)[0], "Line 2 of the long file")
        self.assertIn("line 2 of 60", j)
        self.assertEqual(rows(space)[0], "Line 26 of the long file")
        self.assertEqual(rows(b)[0], "Line 2 of the long file")
        self.assertEqual(rows(G)[0], "Line 37 of the long file")
        self.assertEqual(rows(G)[23], "Line 60 of the long file")
        self.assertIn("line 37 of 60  (END)", G)
        self.assertEqual(rows(k)[0], "Line 36 of the long file")
        self.assertNotIn("(END)", k)
        self.assertEqual(rows(pgup)[0], "Line 12 of the long file")
        self.assertEqual(rows(end)[0], "Line 37 of the long file")
        self.assertEqual(rows(home)[0], "Line 1 of the long file")
        self.assertEqual(rows(down)[0], "Line 2 of the long file")
        self.assertEqual(after, "")             # the screen as it was

    def test_search(self):
        [s] = self.run_less(["less long.txt|!/|42|!n|!g|!/|line 1|!n|!?|5|!n|!N|!/|nothing|!q"])
        (_, _, t42, n42, _, _, l10, l11, _, b5, again, fwd, _, nothing, end) = s
        self.assertEqual(rows(t42)[0], "Line 42 of the long file")
        self.assertIn("line 42 of 60", t42)
        self.assertIn("Not found", n42)             # nothing after it
        self.assertEqual(rows(l10)[0], "Line 10 of the long file")   # capitals aside
        self.assertEqual(rows(l11)[0], "Line 11 of the long file")
        self.assertEqual(rows(b5)[0], "Line 5 of the long file")     # back from 11
        self.assertIn("line 5 of 60", b5)
        self.assertIn("Not found", again)           # n goes back too, after ?
        self.assertEqual(rows(fwd)[0], "Line 15 of the long file")   # N: forward
        self.assertEqual(rows(nothing)[0], "Line 15 of the long file")
        self.assertIn("Not found", nothing)
        self.assertEqual(end, "")

    def test_wrap(self):
        [s] = self.run_less(["less wide.txt|!G|!k|!q"])
        first, G, k, _ = s
        self.assertEqual(rows(first)[0], "01" + "x" * 77)
        self.assertEqual(rows(first)[1], "02" + "x" * 78)
        self.assertEqual(rows(first)[2], "x" * 6)
        last = rows(G)[:24]
        self.assertEqual(last[-1], "x" * (2 + 70 + 29 * 7 - 240))
        self.assertIn("(END)", G)
        self.assertEqual(rows(k)[1:24], last[:23])                 # one row back

    def test_big(self):
        [s] = self.run_less(["less big.txt|!G|!?|00017|!/|03333|!q"])
        first, G, _, back, _, fwd, _ = s
        self.assertIn("line 1 of 3500", first)
        self.assertEqual(rows(G)[23], "number 03500 of the big file")
        self.assertIn("line 3477 of 3500  (END)", G)
        self.assertEqual(rows(back)[0], "number 00017 of the big file")
        self.assertIn("line 17 of 3500", back)
        self.assertEqual(rows(fwd)[0], "number 03333 of the big file")
        self.assertIn("line 3333 of 3500", fwd)

    def test_texts(self):
        out = self.run_less(["type long.txt | less|!G|!q", "less < ctrlz.txt|!q",
                             "less noend.txt|!q", "less tabs.txt|!q", "less long.txt|!h|!q|!q",
                             "less nofile.txt", "less"])
        pipe, ctrlz, noend, tabs, help_, nofile, bare = out
        self.assertIn("(input)  line 37 of 60  (END)", pipe[1])
        self.assertEqual(rows(ctrlz[0])[:2], ["before", "~"])
        self.assertEqual(rows(noend[0])[:3], ["one", "two", "~"])
        self.assertIn("line 1 of 2  (END)", noend[0])
        self.assertEqual(rows(tabs[0])[:2], ["a       b", "12345678        nine"])
        self.assertIn("search forward", help_[1])
        self.assertEqual(rows(help_[2])[0], "Line 1 of the long file")
        self.assertEqual(nofile[0], "File not found - NOFILE.TXT")
        self.assertEqual(bare[0], "LESS file, or: command | LESS")

    def test_help_40(self):
        """The help in 40 columns: its lines cut at the edge, nothing else hit"""
        work = self.tmp / "work.img"
        disk(work)
        bat = self.tmp / "l40.bat"
        bat.write_bytes(b"@mode 40\r\n@less long.txt\r\n@mode 80\r\n@echo done\r\n")
        mt("mcopy", str(work), bat, "::L40.BAT")
        out = reference.run(reference.lionsdos(self.tmp, ["less", "mode"]), work,
                            ["l40|!h|!q|!q"], snap=True)
        def rows40(screen):                     # (read as 80 columns: two rows a line)
            return [half.rstrip() for line in rows(screen)
                    for half in (line.ljust(80)[:40], line.ljust(80)[40:])]
        screens = out[0].split("\n=====\n")
        self.assertIn("search forward", "\n".join(rows40(screens[1])))
        self.assertEqual(rows40(screens[2])[0], "Line 1 of the long file")
        self.assertIn("done", screens[-1])

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator")
    def test_xt_speed(self):
        """On a 4.77 MHz 8088 one row down or up scrolls and draws one row."""
        img = self.tmp / "xt.img"
        build(img, "360", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
               (B / "less.com", "LESS.COM"), (self.write("big.txt", BIG[:60000]), "BIG.TXT")])
        vm = XT(str(img), "360k")
        self.addCleanup(vm.close)
        vm.wait_for("A:\\>")
        vm.type(keynames("less big.txt\n"))
        vm.wait_for("number 00024")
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
            while (last == 0 and t < 3000) or (last and t - last < 50):
                vm.run(1)
                t += 1
                if t == 2:
                    for k in reversed(keys.split("+")):
                        vm.cmd("release " + k)
                screen = vm.screen()
                if screen != prev:
                    last, prev = t, screen
            return last

        times = {"down": timed("ctrl+n"), "up": timed("ctrl+p"), "page": timed("ctrl+f"),
                 "end": timed("shift+g")}
        print(times, file=sys.stderr)
        self.assertLess(times["down"], 30)
        self.assertLess(times["up"], 60)
        self.assertLess(times["page"], 200)
        self.assertLess(times["end"], 300)

    def write(self, name, data):
        path = self.tmp / name
        path.write_bytes(data)
        return path


if __name__ == "__main__":
    unittest.main()
