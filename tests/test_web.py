#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""tools/mkweb.py and the pages it makes, in headless Chromium and Firefox."""
import base64, gzip, json, os, pathlib, shutil, subprocess, sys, tempfile, unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCREEN = ("Array.from({length:2000},(_,i)=>String.fromCharCode("
          "xt.peek(0xB8000+2*i)||32)).join('')")

def shows(text):
    """Step that waits for a text on the PC's screen"""
    return f"?typeof xt==='object'&&{SCREEN}.includes({text!r})"

class Game(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.game = self.tmp / "game"
        (self.game / "bin").mkdir(parents=True)
        shutil.copy(ROOT / "build/t.com", self.game / "bin/t.com")

    def pack(self, *args):
        return subprocess.run([sys.executable, ROOT / "tools/mkweb.py", self.game, "-o",
                               self.tmp / "game.html", *args], capture_output=True, text=True)

class Pack(Game):
    def test_refused(self):
        self.assertIn("Use --run", self.pack().stderr)
        self.assertIn("there is no NO.EXE", self.pack("--run", "no.exe").stderr)
        (self.game / "long name.txt").touch()
        self.assertIn("no DOS name", self.pack("--run", "bin/t").stderr)
        (self.game / "long name.txt").unlink()
        with (self.game / "big.dat").open("wb") as f:
            f.truncate(140 << 20)
        self.assertIn("do not fit", self.pack("--run", "bin/t").stderr)

    def test_same_disk(self):
        """Packed again, the page must still find what players have saved."""
        pages = []
        for _ in range(2):
            self.assertEqual(self.pack("--run", "bin/t /C").returncode, 0)
            pages.append((self.tmp / "game.html").read_bytes())
            for path in self.game.rglob("*"):
                os.utime(path, (1_000_000_000, 1_000_000_000))
        self.assertEqual(*pages)

class Browser:
    def play(self, *steps):
        out = subprocess.run(["node", ROOT / "tests/browser.mjs", self.tmp / "game.html", self.tmp, *steps],
                             env={**os.environ, "BROWSER": self.browser},
                             capture_output=True, text=True, timeout=180)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        return out.stdout.splitlines()

    def test_page(self):
        """Starts the program, takes keys, restarts; loads nothing from the net."""
        done = self.pack("--run", "bin/t.com /C", "--title", "<b>T & </script>")
        self.assertEqual(done.returncode, 0, done.stderr)
        title, again = self.play("=document.title", "click", shows("Hello from CP/M"),
                                 "KeyV", "KeyE", "KeyR", "Enter", shows("C:\\BIN>ver"),
                                 "=document.getElementById('reset').click()", "500",
                                 shows("Hello from CP/M"), "=" + SCREEN)[::2]
        self.assertEqual(title, '"<b>T & </script>"')
        self.assertNotIn(">ver", again)

    def test_saving(self):
        """Files survive a restart of the PC and of the browser."""
        (self.game / "autoexec.bat").write_bytes(
            b"@echo off\r\nif exist two echo third start\r\nif exist one copy one two>nul\r\n"
            b"echo x>one\r\nif not exist two echo first start\r\necho ready\r\n")
        self.assertEqual(self.pack("--bare").returncode, 0)
        saved = "?turn>0&&!unsaved.size&&!saving"
        self.play("click", shows("ready"), shows("first start"), saved, "quit",
                  "click", shows("ready"), saved, "=boot()", shows("third start"), "quit",
                  "click", shows("third start"),
                  # as if another tab had saved in the meantime
                  "=void(turn+=5)", "KeyM", "KeyD", "Space", "KeyZ", "Enter", "?store===null&&unsaved.size>0", "quit",
                  "click", shows("third start"), "KeyC", "KeyD", "Space", "KeyZ", "Enter", shows("nvalid directory"))

    def test_forget_first(self):
        """"Delete saved games" before the first Power: saving still works"""
        (self.game / "autoexec.bat").write_bytes(b"@echo off\r\necho ready\r\n")
        self.assertEqual(self.pack().returncode, 0)
        *_, kept = self.play("=(window.confirm=()=>true, document.getElementById('forget').click(), 1)",
                             "2000", "click", shows("ready"), "=store!==null")
        self.assertEqual(kept, "true")

    def test_no_table(self):
        """A program wiped the partition table: Restart still makes a PC (the
        disk's geometry came from it, and a division by its zero stopped the
        page)"""
        (self.game / "autoexec.bat").write_bytes(b"@echo off\r\necho ready\r\n")
        self.assertEqual(self.pack().returncode, 0)
        *_, made = self.play("click", shows("ready"),
                             "=(disk.fill(0, 446, 510), boot(), 1)", "1000", "=typeof xt.frame")
        self.assertEqual(made, '"function"')

    def test_run_spaced(self):
        """--run as a shell may pass it, with blanks around"""
        self.assertEqual(self.pack("--run", "  bin/t.com  /C ").returncode, 0)
        self.play("click", shows("Hello from CP/M"))

    def test_cards(self):
        """VGA, AdLib, turbo and the mouse driver."""
        shutil.copy(ROOT / "build/mouse.com", self.game / "m.com")
        self.assertEqual(self.pack("--run", "m", "--vga", "--mouse", "--turbo").returncode, 0)
        # the program shows x, y and buttons pressed at the start of a line
        state = ("=(" + SCREEN + ".match(/  ([0-9A-F]{4}) ([0-9A-F]{4}) ([0-9A-F]{4}) [0-9A-F ]*$/)"
                 "||[]).slice(1).map(v=>parseInt(v,16))")
        booting, size, before, after, down, up, rate = map(json.loads, self.play(
            "click", shows("0140 0060 0000"), "=xt.booting()", "=[xt.width,xt.height]", state,
            "click", "500", "move 60 0", "move 60 40", "800", state,
            "button 1", "500", state, "button 0", "500", state, "=xt.adlib_rate()"))
        self.assertEqual((booting, size), (False, [720, 400]))
        self.assertGreater(after[0], before[0])
        self.assertGreater(after[1], before[1])
        self.assertEqual((before[2], after[2], down[2], up[2], rate), (0, 0, 1, 0, 48000))

    def test_floppy(self):
        """A diskette of the player's own in A:: read, written, kept over
        Restart and Eject, given back with what was written; a file that is
        no diskette is refused."""
        img = self.tmp / "f.img"
        img.write_bytes(bytes(368640))
        subprocess.run(["mformat", "-i", img, "-f", "360", "::"], check=True)
        (self.tmp / "x").write_bytes(b"from the diskette\r\n")
        subprocess.run(["mcopy", "-i", img, self.tmp / "x", "::HELLO.TXT"], check=True)
        packed = base64.b64encode(gzip.compress(img.read_bytes())).decode()
        (self.game / "go.bat").write_bytes(b"@echo off\r\necho ready\r\n")
        self.assertEqual(self.pack("--run", "go.bat", "--disk", "40").returncode, 0)
        shifted = {":": "Semicolon", ">": "Period"}
        typed = lambda text: [k for c in text for k in (
            ["+ShiftLeft", shifted[c], "-ShiftLeft"] if c in shifted else
            [{".": "Period", " ": "Space"}.get(c, "Key" + c.upper())])]
        bad, _, size, _, out, kept = self.play(
            "click", shows("ready"), "=insertFloppy(new Uint8Array(1000), 'no.img')",
            f"=(unpack('{packed}').then(b => insertFloppy(b, 'f.img')), 1)", "500",
            *typed("type a:hello.txt"), "Enter", shows("from the diskette"),
            *typed("echo written>a:w.txt"), "Enter", "3000", "=xt.floppy().length",
            "=document.getElementById('reset').click()", "500", shows("ready"),
            "=(ejectFloppy(), xt.floppy() === undefined)",
            "=new TextDecoder().decode(ejected.bytes).includes('written')")
        self.assertEqual((bad, size, out, kept), ("false", "368640", "true", "true"))

    def test_ansi(self):
        (self.game / "go.bat").write_bytes(
            b"@echo off\r\necho \x1b[2J\x1b[3;5H\x1b[1;32mANSI is there\x1b[0m\r\n")
        self.assertEqual(self.pack("--run", "go.bat", "--ansi").returncode, 0)
        self.play("click", shows("    ANSI is there"))

class Chromium(Browser, Game):
    browser = "chromium"

class Firefox(Browser, Game):
    browser = "firefox"

if __name__ == "__main__":
    unittest.main()
