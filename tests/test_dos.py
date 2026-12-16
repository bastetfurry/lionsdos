# SPDX-License-Identifier: GPL-3.0-only
"""Run the same programs on LionsDOS and on MS-DOS 5 and compare.

The reference is a local copy of the first MS-DOS 5.00 setup disk (720 KB),
testprograms/msdos5.img or $LIONSDOS_MSDOS5. It is never modified.
"""
import difflib, os, pathlib, shutil, subprocess, sys, tempfile, time, unittest, zlib
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "tests")]
from mkimage import build, mt
from vm import VM, XT, XT_BIN
B = ROOT / "build"
MSDOS5 = pathlib.Path(os.environ.get("LIONSDOS_MSDOS5", ROOT / "testprograms/msdos5.img"))

def pattern(size):
    return bytes((i * 7 + (i >> 8) * 13) & 0xFF for i in range(size))

def add_files(vol, tmp, prog="core.bin", data=True):
    """The same files in the same order on both disks, one fragmented."""
    def put(data, name, date=700000000):
        path = tmp / "file"
        path.write_bytes(data)
        os.utime(path, (date, date))
        mt("mcopy", vol, "-m", path, f"::{name}")
    put((B / prog).read_bytes(), "COMMAND.COM")
    put(b"FILES=20\r\n", "CONFIG.SYS")
    if not data:
        mt("mlabel", vol, "-c", "::")     # fsck complains about the original one
        return
    put((B / "child.bin").read_bytes(), "CHILD.EXE")
    mt("mlabel", vol, "::TEST DISK")
    for d in "SUB", "SUB/DEEP":
        mt("mmd", vol, f"::{d}")
    for i in range(40):
        put(b"x" * 900, f"FILL{i}")
    for i in range(0, 40, 2):
        mt("mdel", vol, f"::FILL{i}")
    put(pattern(65000), "SUB/FRAG.DAT")
    for i in range(1, 40, 2):
        mt("mdel", vol, f"::FILL{i}")
    put(pattern(70001), "BIG.DAT")
    put(b"read only", "SUB/RO.DAT")
    mt("mattrib", vol, "+r", "::SUB/RO.DAT")
    put(b"hidden", "SUB/FHID.DAT")
    mt("mattrib", vol, "+h", "::SUB/FHID.DAT")
    put(b"", "SUB/FEMPTY")
    for i in range(40):                         # a directory of two clusters
        put(b"abc", f"SUB/F{i:02}.DAT")
    # mov ax,4C07h / int 21h
    put(b"\xb8\x07\x4c\xcd\x21", "SUB/SMALL.EXE")

KEYS = ("h e shift+l x backspace l o 1 2 3 4 5 6 7 8 ret", "a b c d e f ret", "k f1")

def run_core(image):
    with VM(image) as vm:
        vm.wait_log("INPUT\n")
        vm.type(KEYS[0])
        vm.wait_log("line ")
        vm.type(KEYS[1])
        vm.wait_log("read con rest")
        vm.type(KEYS[2])
        log = vm.wait_log("END\n")
        return log, vm.wait_for("TEST END")

def run_core_xt(image):
    """No debug port on the XT, so only the screen can be compared."""
    with XT(image, "720k") as vm:
        vm.wait_for("\nz")
        vm.run(2000)
        for keys in KEYS:
            vm.type(keys)
            vm.run(1000)
        return vm.wait_for("TEST END")

class Dos(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = pathlib.Path(t.name)

    def lionsdos(self, **kw):
        img = self.tmp / "lions.img"
        vol = build(img, "720", B / "boot.bin", B / "mbr.bin",
                    [(B / "lionsdos.sys", "LIONSDOS.SYS")])
        add_files(vol, self.tmp, **kw)
        return img

    def msdos(self, **kw):
        img = self.tmp / "msdos.img"
        shutil.copyfile(MSDOS5, img)
        names = subprocess.run(["mdir", "-b", "-i", str(img), "::"], check=True,
                               capture_output=True, text=True).stdout.split()
        for name in names:
            if name not in ("::/IO.SYS", "::/MSDOS.SYS"):
                mt("mdel", str(img), name)
        add_files(str(img), self.tmp, **kw)
        return img

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_core(self):
        want = run_core(self.msdos())
        got = run_core(self.lionsdos())
        self.same(("log", "screen"), want, got)

    def same(self, names, want, got):
        for name, w, g in zip(names, want, got):
            if w != g:
                self.fail(f"{name} differs, - MS-DOS, + LionsDOS\n" + "\n".join(
                    difflib.unified_diff(w.splitlines(), g.splitlines(), lineterm="", n=2)))

    def disk(self, img):
        """Check a disk for errors, return its tree with checksums and dates."""
        fsck = subprocess.run(["fsck.fat", "-n", "-v", str(img)],
                              capture_output=True, text=True)
        self.assertEqual(fsck.returncode, 0, fsck.stdout + fsck.stderr)
        out = []
        names = subprocess.run(["mdir", "-a", "-/", "-b", "-i", str(img), "::"], check=True,
                               capture_output=True, text=True).stdout.splitlines()
        for name in sorted(names):
            if name.endswith((".SYS", "COMMAND.COM")):
                continue
            attr = subprocess.run(["mattrib", "-i", str(img), name], check=True,
                                  capture_output=True, text=True).stdout.split("::")[0]
            data = b"" if name.endswith("/") else subprocess.run(
                ["mtype", "-i", str(img), name], check=True, capture_output=True).stdout
            out.append(f"{name} {attr.split()} {len(data)} {zlib.crc32(data):08x}")
        return "\n".join(out)

    def run_write(self, img):
        with VM(img, keep=True) as vm:
            log = vm.wait_log("END\n", 60)
            time.sleep(0.5)
            vm.cmd("quit")
            vm.proc.wait()
        return log, self.disk(img)

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_write(self):
        kw = dict(prog="write.bin", data=False)
        want = self.run_write(self.msdos(**kw))
        got = self.run_write(self.lionsdos(**kw))
        self.same(("log", "disk"), want, got)

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_core_xt(self):
        img = self.lionsdos()
        screen = run_core_xt(img)
        self.assertEqual(screen, run_core(img)[1])

if __name__ == "__main__":
    unittest.main()
