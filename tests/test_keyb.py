# SPDX-License-Identifier: GPL-3.0-only
"""KEYB, compared with MS-DOS 5's: every key of the typewriter part in every
state (plain, Shift, Ctrl, Alt, Ctrl+Alt, AltGr, Shift+AltGr, Shift+Ctrl,
Caps Lock), the dead keys followed by every key, and the command line. Both
load their own KEYBOARD.SYS; KEYDUMP writes what INT 16h hands out, scan
code and character, for each key. A batch file loads the layouts, since
typing a command is no longer the same once one is in.

Left out of the comparison: /? (our own words; MS-DOS 5's gives errorlevel
1) and MEM (see Ours: 1 KB in memory, MS-DOS 5's takes 6 KB)."""
import pathlib, subprocess, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt, B

KEYS = ("grave_accent 1 2 3 4 5 6 7 8 9 0 minus equal q w e r t y u i o p bracket_left "
        "bracket_right a s d f g h j k l semicolon apostrophe backslash less z x c v b n m "
        "comma dot slash spc").split()
STATES = ["", "shift", "ctrl", "alt", "ctrl+alt", "alt_r", "shift+alt_r", "shift+ctrl"]
MARK = "4400"                           # F10: after each key, to tell them apart


def matrix(states=STATES, caps=True):
    keys = [(s + "+" if s else "") + k for s in states for k in KEYS]
    if caps:
        keys += ["caps_lock"] + ["caps+" + k for k in KEYS] + ["caps+shift+" + k for k in KEYS]
        keys += ["caps_lock"]
    return keys


def dead(*accents):
    return [f"{a} {s}{k}" for a in accents for s in ("", "shift+") for k in KEYS]


def presses(probe):
    """What to press for each probe, F10 after each but Caps Lock"""
    out = []
    for p in probe:
        if p == "caps_lock":
            out.append(p)
            continue
        out += [w.replace("caps+", "") for w in p.split()] + ["f10"]
    return out


def keyb(test, who, runs, extra=()):
    """runs: (KEYB's arguments, probes); KEYDUMP's words for each probe"""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        d = tmp / "d.img"
        d.write_bytes(bytes(737280))
        mt("mformat", str(d), "-f", "720", "::")
        mt("mcopy", str(d), B / "keydump.com", "::KEYDUMP.COM")
        bat = b"".join(f"keyb {args}{',' * (2 - args.count(','))}a:\\keyboard.sys\r\n"
                       f"keydump > o{i}.txt\r\n".encode()
                       for i, (args, _) in enumerate(runs))
        (tmp / "run.bat").write_bytes(bat)
        mt("mcopy", str(d), tmp / "run.bat", "::RUN.BAT")
        boot = (reference.msdos(tmp, []) if who == "ms" else
                reference.lionsdos(tmp, [B / "keyb.com", B / "keyboard.sys", *extra]))
        answers = "|".join(f"!<{' '.join(presses(p))}>|!<esc>" for _, p in runs)
        reference.run(boot, d, ["run|" + answers], timeout=120)
        out = []
        for i, (_, probe) in enumerate(runs):
            words = subprocess.run(["mtype", "-i", str(d), f"::O{i}.TXT"],
                                   capture_output=True, text=True).stdout.split()
            res, cur = [], []
            for w in words:
                if w == MARK:
                    res.append(" ".join(cur))
                    cur = []
                else:
                    cur.append(w)
            test.assertEqual(cur, ["011B"], f"{who}: KEYDUMP did not end on Esc")
            out.append(dict(zip([p for p in probe if p != "caps_lock"], res)))
        return out


class Keys(unittest.TestCase):
    def same(self, runs):
        ms, ours = keyb(self, "ms", runs), keyb(self, "ours", runs)
        for (args, _), a, b in zip(runs, ms, ours):
            diff = [f"{k:28} ms {a[k]:20} ours {b.get(k)}" for k in a if a[k] != b.get(k)]
            self.assertEqual(len(a), len(b), args)
            self.assertFalse(diff, f"KEYB {args}:\n" + "\n".join(diff[:40]))

    def test_gr(self):
        self.same([("gr", matrix())])

    def test_uk(self):
        self.same([("uk", matrix())])

    def test_fr(self):
        self.same([("fr", matrix())])

    def test_850(self):
        """Code page 850: the characters that differ, and switching"""
        m = matrix(["", "shift", "alt_r"], caps=False)
        self.same([("gr,850", m), ("fr,850", m), ("uk,850", m), ("us", m)])

    def test_dead(self):
        """Each dead key, then every key: a vowel takes the accent, Space
        gives it alone, another key gives it and then itself"""
        self.same([("gr,850", dead("grave_accent", "equal", "shift+equal")),
                   ("fr", dead("bracket_left", "shift+bracket_left")),
                   ("gr", dead("grave_accent", "equal", "shift+equal")[::7]),
                   # a dead key, then US: no accent waits there
                   ("gr", ["equal ctrl+alt+f1 e ctrl+alt+f2", "e"])])

    def test_grey(self):
        """Keys of two bytes (E0h first): the BIOS and KEYB see each byte
        once (port 60h read twice took the next byte on an AT)"""
        self.same([("gr", ["up", "down", "right", "home", "delete", "kp_divide",
                           "ctrl+right", "shift+up", "alt_r+q", "kp_enter", "q"])])


class Commands(unittest.TestCase):
    """Messages and errorlevels, KEYB alone telling the layout, a second KEYB
    changing it, Ctrl+Alt+F1 (US) and Ctrl+Alt+F2 (back)"""
    CMDS = ["keyb", "keyb xx", "keyb gr,123", "keyb gr,850", "keyb gr,437,nothere.sys",
            "keyb gr,,b:\\kb.bat", "keyb gr x", "keyb gr,,,", "keyb gr /e", "keyb gr /id:129",
            "keyb gr /x", "keyb gr", "keyb", "keyb gr,,a:\\keyboard.sys", "keyb",
            "keyb fr,,a:\\keyboard.sys", "keyb", "keyb uk", "keyb", "keyb us", "keyb",
            "keyb gr,850", "keyb", "keyb FR", "keyb"]
    LETTERS = "bcdefghijklnoprstuv"         # the same in all four layouts

    def name(self, i):
        return "K" + self.LETTERS[i // 19].upper() + self.LETTERS[i % 19].upper()

    def run_all(self, who):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            d = tmp / "d.img"
            d.write_bytes(bytes(737280))
            mt("mformat", str(d), "-f", "720", "::")
            for i, c in enumerate(self.CMDS):
                text = f"@echo off\r\n{c}\r\n" + "".join(
                    f"if errorlevel {n} echo el{n}\r\n" for n in (3, 2, 1))
                (tmp / "x").write_bytes(text.encode())
                mt("mcopy", str(d), tmp / "x", f"::{self.name(i)}.BAT")
            (tmp / "x").write_bytes(b"keydump\r\n")
            mt("mcopy", str(d), tmp / "x", "::KDU.BAT")
            mt("mcopy", str(d), B / "keydump.com", "::KEYDUMP.COM")
            boot = (reference.msdos(tmp, []) if who == "ms" else
                    reference.lionsdos(tmp, [B / "keyb.com", B / "keyboard.sys"]))
            cmds = [self.name(i).lower() for i in range(len(self.CMDS))]
            return reference.run(boot, d, cmds + [
                "kdu|!<y ctrl+alt+f1 y z ctrl+alt+f2 y alt_r+q equal e>|!<esc>"], timeout=40)

    def test_commands(self):
        for c, a, b in zip(self.CMDS + ["keydump"], self.run_all("ms"), self.run_all("ours")):
            self.assertEqual(a, b, c)


class Ours(unittest.TestCase):
    def test_small(self):
        """1 KB in memory (MS-DOS 5's: 6 KB), the largest layout in it"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            d = tmp / "d.img"
            d.write_bytes(bytes(737280))
            mt("mformat", str(d), "-f", "720", "::")
            (tmp / "k.bat").write_bytes(b"keyb gr,850\r\nmem /v\r\nkeyb fr,850\r\n")
            mt("mcopy", str(d), tmp / "k.bat", "::K.BAT")
            boot = reference.lionsdos(tmp, [B / "keyb.com", B / "keyboard.sys", "mem"])
            out = reference.run(boot, d, ["k"], timeout=40)[0]
        size = [line.split()[0] for line in out.splitlines() if "KEYB" in line]
        self.assertTrue(size, out)
        self.assertLessEqual(int(size[0]), 1024, out)
        self.assertNotIn("no room", out)

    def test_help(self):
        boot_out = None
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            d = tmp / "d.img"
            d.write_bytes(bytes(737280))
            mt("mformat", str(d), "-f", "720", "::")
            boot = reference.lionsdos(tmp, [B / "keyb.com", B / "keyboard.sys"])
            boot_out = reference.run(boot, d, ["keyb /?", "keyb", "keyb de"], timeout=20)
        self.assertIn("KEYB [xx[,[yyy][,[drive:][path]filename]]]", boot_out[0])
        self.assertIn("KEYB has not been installed", boot_out[1])
        self.assertIn("Invalid keyboard code specified", boot_out[2])

    def test_tandy(self):
        """GRTANDY, ours: German as GR, but the Tandy 1000's Up, Left and
        keypad . where a PC has ^, # and < are the BIOS's keys (what it gives
        with KEYB switched off, Ctrl+Alt+F1); AltGr+3, 6, comma, dot and the
        key of - give # ^ < > |."""
        states = ["", "shift", "alt_r"]
        tandy = [("grave_accent", "backslash", "less")]
        bios = [f"ctrl+alt+f1 {s + '+' if s else ''}{k} ctrl+alt+f2" for s in states for k in tandy[0]]
        m = matrix(states, caps=False)
        gr, ours = keyb(self, "ours", [("gr", m), ("grtandy", m + bios)])
        new = {"alt_r+3": "#", "alt_r+6": "^", "alt_r+comma": "<", "alt_r+dot": ">",
               "alt_r+slash": "|"}
        for k in m:
            with self.subTest(key=k):
                if k.split("+")[-1] in tandy[0]:
                    self.assertEqual(ours[k], ours[f"ctrl+alt+f1 {k} ctrl+alt+f2"])
                elif k in new:
                    self.assertEqual(chr(int(ours[k][2:], 16)), new[k])
                else:
                    self.assertEqual(ours[k], gr[k])
        self.assertEqual(ours["grave_accent"], "2960")    # QEMU's BIOS: `, not a dead ^

    @unittest.skipUnless(__import__("vm").BOX.exists() and
                         (__import__("vm").BOX_ROMS / "machines/tandy").exists(), "no 86Box with Tandy ROMs")
    def test_tandy_machine(self):
        """On 86Box's Tandy 1000 SX, with its own keyboard: Up and Left (29h,
        2Bh) stay cursor keys in every layout; GRTANDY's AltGr (Ctrl+Alt)
        gives # and ^"""
        from reference import build
        from vm import Box86, keynames
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = tmp / "a.img"
            build(img, "360", B / "boot.bin", B / "mbr.bin",
                  [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                   (B / "keyb.com", "KEYB.COM"), (B / "keyboard.sys", "KEYBOARD.SYS"),
                   (B / "keydump.com", "KD.COM")])
            pc = Box86(None, {
                "Machine": {"machine": "tandy1000sx", "cpu_family": "8088", "cpu_speed": 7159092,
                            "cpu_multi": 1, "mem_size": 640},
                "Video": {"gfxcard": "internal"},
                "Floppy and CD-ROM drives": {"fdd_01_type": "525_2dd", "fdd_01_fn": img}})
            try:
                def until(text):
                    for _ in range(300):
                        pc.run(500)
                        if pc.screen().rstrip().endswith(text):
                            return pc.screen()
                    self.fail(f"no {text!r}:\n{pc.screen()}")
                until("A:\\>")
                got = {}
                for layout in "grtandy", "us", "uk", "fr", "gr":  # (typed before each is in)
                    pc.type(keynames(f"cls\nkeyb {layout}\n"))
                    until("A:\\>")
                    pc.type("k d ret")
                    pc.run(1500)
                    pc.type("up left shift+up ctrl+alt+3 ctrl+alt+6 esc")
                    got[layout] = until("A:\\>").split("kd")[-1].split()[:-1]
            finally:
                pc.close()
        for layout, words in got.items():
            self.assertEqual(words[:3], ["4800", "4B00", "4800"], layout)
        self.assertEqual([w[2:] for w in got["grtandy"][3:5]], ["23", "5E"])

    def test_xt(self):
        """On MartyPC's IBM XT (GLaBIOS, 83 keys): German, AltGr as Ctrl+Alt,
        a dead key, and US again with Ctrl+Alt+F1"""
        from reference import build
        from vm import XT, keynames
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = tmp / "boot.img"
            build(boot, "360", B / "boot.bin", B / "mbr.bin",
                  [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                   (B / "keyb.com", "KEYB.COM"), (B / "keyboard.sys", "KEYBOARD.SYS"),
                   (B / "keydump.com", "KEYDUMP.COM")])
            with XT(str(boot), "360k") as xt:
                def until(text, ms=60000):
                    for _ in range(ms // 100):
                        if xt.screen().rstrip().endswith(text):
                            return xt.screen()
                        xt.run(100)
                    self.fail(f"no {text!r}:\n{xt.screen()}")

                xt.wait_for("A:\\>")
                xt.type(keynames("keyb gr\n"))
                until("A:\\>")
                # KEYDUMP, typed in German: k e z d u m p
                xt.type("k e z d u m p ret")
                xt.run(1000)
                xt.type("y z minus ctrl+alt+q ctrl+alt+minus equal e equal spc shift+2 "
                        "ctrl+alt+f1 y z ctrl+alt+f2 y esc")
                screen = until("A:\\>")
        words = screen.split("keydump")[-1].split()
        self.assertEqual(words[:12], ["157A", "2C79", "0CE1", "1040", "0C5C", "0082", "0027",
                                      "0322", "1579", "2C7A", "157A", "011B"], screen)


if __name__ == "__main__":
    unittest.main()
