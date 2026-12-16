#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""tools/mkweb.py and the page it makes, in headless Chromium."""
import pathlib, shutil, subprocess, sys, tempfile, unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCREEN = ("=Array.from({length:2000},(_,i)=>String.fromCharCode("
          "xt.peek(0xB8000+2*i)||32)).join('')")

class Web(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.game = self.tmp / "game"
        (self.game / "bin").mkdir(parents=True)
        shutil.copy(ROOT / "build/t.com", self.game / "bin/t.com")

    def pack(self, *args):
        return subprocess.run([sys.executable, ROOT / "tools/mkweb.py", self.game, "-o",
                               self.tmp / "game.html", *args], capture_output=True, text=True)

    def test_bare(self):
        self.assertEqual(self.pack("--run", "bin/t /C", "--bare").returncode, 0)
        out = subprocess.run(["node", ROOT / "tests/browser.mjs", self.tmp / "game.html", self.tmp,
                              "click", "1500", "=xt.run(15000)", SCREEN],
                             capture_output=True, text=True, timeout=120)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("Hello from CP/M", out.stdout)

    def test_page(self):
        """Starts the program, takes keys, restarts; loads nothing from the net."""
        done = self.pack("--run", "bin/t.com /C", "--title", "<b>T & </script>")
        self.assertEqual(done.returncode, 0, done.stderr)
        fast = "=xt.run(15000)"
        out = subprocess.run(["node", ROOT / "tests/browser.mjs", self.tmp / "game.html", self.tmp,
                              "=document.title", "click", "1500", fast, SCREEN,
                              "KeyV", "KeyE", "KeyR", "Enter", "=xt.run(2000)", SCREEN,
                              "=document.getElementById('reset').click()", fast, SCREEN],
                             capture_output=True, text=True, timeout=120)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        title, _, first, _, typed, *_, again = out.stdout.splitlines()
        self.assertEqual(title, '"<b>T & </script>"')
        self.assertIn("Hello from CP/M", first)
        self.assertIn("A:\\\\BIN>ver", typed)
        self.assertIn("Hello from CP/M", again)
        self.assertNotIn(">ver", again)

    def test_refused(self):
        self.assertIn("Use --run", self.pack().stderr)
        self.assertIn("there is no NO.EXE", self.pack("--run", "no.exe").stderr)
        (self.game / "long name.txt").touch()
        self.assertIn("no DOS name", self.pack("--run", "bin/t").stderr)
        (self.game / "long name.txt").unlink()
        (self.game / "big.dat").write_bytes(bytes(1_500_000))
        self.assertIn("do not fit", self.pack("--run", "bin/t").stderr)

if __name__ == "__main__":
    unittest.main()
