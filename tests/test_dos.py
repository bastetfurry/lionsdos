# SPDX-License-Identifier: GPL-3.0-only
"""Run the same programs on LionsDOS and on MS-DOS 5 and compare.

The reference is a local copy of the first MS-DOS 5.00 setup disk (720 KB),
testprograms/msdos5.img or $LIONSDOS_MSDOS5. It is never modified.
"""
import difflib, os, pathlib, re, shutil, struct, subprocess, sys, tempfile, time, unittest, zlib
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "tests")]
from mkimage import build, mt
from vm import QEMU, VM, XT, XT_BIN, keynames
B = ROOT / "build"
MSDOS5 = pathlib.Path(os.environ.get("LIONSDOS_MSDOS5", ROOT / "testprograms/msdos5.img"))

def pattern(size):
    return bytes((i * 7 + (i >> 8) * 13) & 0xFF for i in range(size))

# Microsoft's drivers for the comparison: ANSI.SYS and others, unpacked
DRIVERS = ROOT / "testprograms/dos5drv"

CONFIG = r"""rem a comment
FILES = 45
buffers=15,2
LastDrive=j
Break=On
device=\testdrv.sys /A lower  "x y"=1,2;3 	
install=\config.com 1st,x Y
bogus=1
DEVICE=\MISSING.SYS
shell=a:\config.com /p Mixed
"""

def add_files(vol, tmp, prog="core.bin", data=True):
    """The same files in the same order on both disks, one fragmented."""
    def put(data, name, date=700000000):
        path = tmp / "file"
        path.write_bytes(data)
        os.utime(path, (date, date))
        mt("mcopy", vol, "-m", path, f"::{name}")
    if prog:
        put((B / prog).read_bytes(), "COMMAND.COM")
    put(b"FILES=20\r\n", "CONFIG.SYS")
    if prog in ("command.com", "cmdlite.com") or not prog:
        mt("mlabel", vol, "-c", "::")
        put((B / "t.com").read_bytes(), "T.COM")
        for path in sorted((ROOT / "tests/batch").iterdir()):
            put(path.read_bytes().replace(b"\n", b"\r\n"), path.name.upper())
        return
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
            if name not in ("::/IO.SYS", "::/MSDOS.SYS") and not (
                    name == "::/COMMAND.COM" and not kw.get("prog", "core.bin")):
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

    def run_batch(self, img):
        with VM(img, keep=True) as vm:
            vm.wait_log("END\n", 120)
            time.sleep(0.5)
            screen = vm.screen()
            vm.cmd("quit")
            vm.proc.wait()
        out = []
        for name in subprocess.run(["mdir", "-b", "-i", str(img), "::/OUT"], check=True,
                                   capture_output=True, text=True).stdout.split():
            if name != "::/OUT/TT.COM":
                text = subprocess.run(["mtype", "-i", str(img), name], check=True,
                                      capture_output=True).stdout.decode("cp437")
                out.append(f"{name}:\n{text}")
        return "\n".join(sorted(out)), self.disk(img), screen

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_batch(self, shell="command.com"):
        """Batch files and commands; messages on the screen may differ."""
        want = self.run_batch(self.msdos(prog=None))
        got = self.run_batch(self.lionsdos(prog=shell))
        self.same(("output", "disk"), want, got)

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_batch_lite(self):
        """The same with CMDLITE.COM"""
        self.test_batch("cmdlite.com")

    def test_shell(self):
        """What a batch file cannot test: keys, Ctrl-C and disk errors."""
        img = self.lionsdos(prog="command.com")
        mt("mdel", str(img), "::AUTOEXEC.BAT")
        with VM(img) as vm:
            def run(text, want):
                vm.type(keynames("cls\n"))
                time.sleep(0.3)
                vm.type(keynames(text))
                return vm.wait_for(want, 5)
            vm.wait_for("A:\\>")
            run("t /C\n", "Hello from CP/M")
            run("pause\n", "any key")
            vm.type("spc")
            run("copy con p.bat\necho before\npause\necho after\n\x1a\n", "1 file(s)")
            run("p\n", "any key")
            vm.type("ctrl+c")
            vm.wait_for("(Y/N)?")
            vm.type("x n")                  # x asks again
            self.assertEqual(vm.wait_for("\nafter").count("(Y/N)?"), 2)
            run("p\n", "any key")
            vm.type("ctrl+c y")
            self.assertNotIn("\nafter", vm.wait_for("(Y/N)?y"))
            run("t /U\n", "t /U")
            vm.type("a b ctrl+c")
            vm.wait_for("ab^C")
            run("md x\ncopy t.com x\ndel x\n", "Are you sure (Y/N)?")
            vm.type("y")
            run("rd x\ndir x\n", "File not found")
            run("command\nset inner=1\nexit\nset\n", "COMSPEC=A:\\COMMAND.COM")
            self.assertNotIn("INNER", vm.screen().split("exit")[1])
            vm.cmd("eject", device="floppy0", force=True)
            time.sleep(3)
            run("dir\n", "Abort, Retry, Fail?")
            vm.type("a")                    # as in MS-DOS, the prompt does not
            vm.wait_for("Fail? A\n\nA:\\>")  # need the disk

    def test_bad_geometry(self):
        """A boot sector with no sectors per track, or no heads, is no
        reason to divide by zero; one with no or 3 sectors per cluster,
        no FAT, or more sectors before the data than on the disk is no
        reason to hang."""
        for offset, value in (24, b"\0\0"), (26, b"\0\0"), (13, b"\0"), (13, b"\3"), \
                             (16, b"\0"), (22, b"\0\0"), (14, b"\0\x10"):
            with self.subTest(offset=offset, value=value):
                bad = self.tmp / "bad.img"
                bad.write_bytes(bytes(720 * 1024))
                mt("mformat", str(bad), "-f", "720", "::")
                data = bytearray(bad.read_bytes())
                data[offset:offset + len(value)] = value
                bad.write_bytes(data)
                img = self.lionsdos(prog="command.com")
                mt("mdel", str(img), "::AUTOEXEC.BAT")
                with VM(img, b=bad) as vm:
                    vm.wait_for("A:\\>")
                    vm.type(keynames("dir b:\n"))
                    vm.wait_for("Fail?")
                    vm.type(keynames("a"))
                    vm.wait_for("Fail? A")
                    vm.type(keynames("echo alive\n"))
                    vm.wait_for("\nalive")

    def test_critical_ctrl_c(self):
        """Ctrl-C at "Abort, Retry, Fail?" is no answer: the question stays,
        and the next disk error asks again."""
        bad = self.tmp / "bad.img"
        bad.write_bytes(bytes(720 * 1024))
        mt("mformat", str(bad), "-f", "720", "::")
        data = bytearray(bad.read_bytes())
        data[24:26] = b"\0\0"
        bad.write_bytes(data)
        img = self.lionsdos(prog="command.com")
        mt("mdel", str(img), "::AUTOEXEC.BAT")
        with VM(img, b=bad) as vm:
            vm.wait_for("A:\\>")
            vm.type(keynames("dir b:\n"))
            vm.wait_for("Fail?")
            vm.type("ctrl+c")
            time.sleep(1)
            vm.type(keynames("a"))
            vm.wait_for("Fail? A")
            vm.type(keynames("cls\ndir b:\n"))
            vm.wait_for("Fail?")
            vm.type(keynames("a"))
            vm.wait_for("Fail? A")

    def test_critical_redirected(self):
        """A disk error under "> FILE" asks on the screen and reads the
        keyboard, as MS-DOS 5 does; F7 (0, then "A") is no answer."""
        locked = self.tmp / "locked.img"
        locked.write_bytes(bytes(720 * 1024))
        mt("mformat", str(locked), "-f", "720", "::")
        img = self.lionsdos(prog="command.com")
        mt("mdel", str(img), "::AUTOEXEC.BAT")
        drive = f"file={locked},format=raw,if=floppy,index=1,readonly=on"
        with VM(img, extra=["-drive", drive]) as vm:
            vm.wait_for("A:\\>")
            vm.type(keynames("md b:x > out.txt\n"))
            vm.wait_for("Fail?")
            vm.type("f7")
            time.sleep(1)
            for _ in range(3):              # kept data is offered again
                vm.type(keynames("f"))
                time.sleep(1.5)
            vm.type(keynames("cls\ntype out.txt\n"))
            time.sleep(2)
            screen = vm.wait_for("type out.txt")
        self.assertNotIn("Fail? A", screen)
        self.assertNotIn("Abort", screen.split("type out.txt")[-1])

    def test_small_memory(self, shell="command.com", fits=1600):
        """COMMAND in a block just big enough, or a little too small: it
        copies its transient part up without overwriting it, or says no."""
        img = self.lionsdos(prog=shell)
        mt("mdel", str(img), "::AUTOEXEC.BAT")
        mt("mcopy", str(img), B / "squeeze.com", "::SQUEEZE.COM")
        with VM(img) as vm:
            vm.wait_for("A:\\>")
            vm.type(keynames("squeeze\n"))
            screen = vm.wait_for("600 !", 60)
        self.assertNotIn("Bad command", screen)
        self.assertIn(f"{fits} ECHO is on", screen)
        self.assertNotIn(f"{fits - 100} ECHO is on", screen)
        self.assertIn("Not enough memory for COMMAND\n.", screen)

    def test_small_memory_lite(self):
        """The same with CMDLITE.COM, which needs less"""
        self.test_small_memory("cmdlite.com", 1000)

    def test_big_clusters(self):
        """DIR's free space with clusters of 64 KB, past 16 bits."""
        big = self.tmp / "big.img"
        big.write_bytes(bytes(1440 * 1024))
        mt("mformat", str(big), "-t", "80", "-h", "2", "-s", "18", "-c", "128", "::")
        (self.tmp / "x").write_bytes(b"x")
        mt("mcopy", str(big), self.tmp / "x", "::X.TXT")
        img = self.lionsdos(prog="command.com")
        mt("mdel", str(img), "::AUTOEXEC.BAT")
        with VM(img, b=big) as vm:
            vm.wait_for("A:\\>")
            vm.type(keynames("dir b:\n"))
            vm.wait_for("1376256 bytes free")       # 21 clusters

    def test_reload_redirected(self):
        """COMMAND's transient part is gone and COMSPEC leads nowhere: the
        question is on the screen even under "> FILE", and asked once
        under "< EMPTY" instead of reading its end again and again."""
        img = self.lionsdos(prog="command.com")
        mt("mdel", str(img), "::AUTOEXEC.BAT")
        mt("mcopy", str(img), B / "clobber.com", "::CLOBBER.COM")
        (self.tmp / "e").write_bytes(b"")
        mt("mcopy", str(img), self.tmp / "e", "::E.TXT")
        for command in "clobber > out.txt", "clobber < e.txt":
            with self.subTest(command=command), VM(img) as vm:
                vm.wait_for("A:\\>")
                vm.type(keynames("set comspec=a:\\none.com\n" + command + "\n"))
                vm.wait_for("Insert disk with COMMAND.COM", 20)
                time.sleep(2)
                screen = vm.screen()
                self.assertEqual(screen.count("Insert disk"), 1, screen)
                vm.type(keynames("x"))
                time.sleep(2)
                screen = vm.screen()
                self.assertEqual(screen.count("Insert disk"), 2, screen)

    def test_sidekick_signature(self):
        """SideKick finds the critical error flag by this code, see docs/PLAN.md."""
        kernel = (B / "lionsdos.sys").read_bytes()
        found = re.findall(rb"\x80\x3e(..)\x00\x75.\xcd\x28", kernel, re.S)
        self.assertEqual(found, [b"\x20\x03"])          # offset of the SDA

    def test_dos1_disks(self):
        """Disks without a BPB: only the first byte of the FAT describes them."""
        # media byte, cluster size, root entries, sectors, FAT size
        for media, spc, root, total, spf in ((0xFE, 1, 64, 320, 1), (0xFF, 2, 112, 640, 1),
                                             (0xFC, 1, 64, 360, 2), (0xFD, 2, 112, 720, 2)):
            with self.subTest(media=hex(media)):
                data = bytearray(total * 512)
                data[0:3] = b"\xeb\x27\x90"
                for fat in range(2):
                    data[(1 + fat * spf) * 512:(1 + fat * spf) * 512 + 3] = bytes((media, 255, 255))
                old = self.tmp / "old.img"
                old.write_bytes(data)
                img = self.lionsdos(prog="command.com")
                mt("mdel", str(img), "::AUTOEXEC.BAT")
                with VM(img, keep=True, b=old) as vm:
                    vm.wait_for("A:\\>")
                    vm.type(keynames("copy t.txt b:\ncopy flow.bat b:\ndel b:t.txt\ndir b:\n"))
                    free = (total - 1 - 2 * spf - root // 16) // spc * spc * 512
                    size = len((ROOT / "tests/batch/flow.bat").read_bytes().replace(b"\n", b"\r\n"))
                    used = -(-size // (spc * 512)) * spc * 512
                    vm.wait_for(f"{free - used} bytes free")
                    vm.cmd("quit")
                    vm.proc.wait()
                data = old.read_bytes()
                fat1, fat2 = (data[(1 + i * spf) * 512:(1 + (i + 1) * spf) * 512] for i in (0, 1))
                self.assertEqual(fat1, fat2)
                entry = data[(1 + 2 * spf) * 512 + 32:][:32]
                self.assertEqual(entry[:11], b"FLOW    BAT")
                first = (1 + 2 * spf + root // 16 + spc * (entry[26] - 2)) * 512
                self.assertEqual(data[first:first + 400],
                                 (ROOT / "tests/batch/flow.bat").read_bytes().replace(b"\n", b"\r\n")[:400])

    def config_disk(self, img, config, files=(), batch=None):
        """Replace CONFIG.SYS and add files to a disk image without programs."""
        mt("mdel", img, "::CONFIG.SYS")
        texts = {"CONFIG.SYS": config}
        if batch is not None:
            texts["AUTOEXEC.BAT"] = batch
        for name, text in texts.items():
            path = self.tmp / "text"
            path.write_bytes(text.replace("\n", "\r\n").encode("cp437"))
            mt("mcopy", img, "-o", path, f"::{name}")
        for path in files:
            mt("mcopy", img, "-o", path, f"::{path.name.upper()}")
        return img

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_config(self):
        """Settings, drivers, RAM disks and the shell from CONFIG.SYS."""
        files = [B / "config.com", B / "testdrv.sys"]
        for ansi in False, True:
            with self.subTest(ansi=ansi):
                config = CONFIG
                if ansi:
                    if not (DRIVERS / "ANSI.SYS").exists():
                        self.skipTest(f"no ANSI.SYS in {DRIVERS}")
                    files.append(DRIVERS / "ANSI.SYS")
                    config = config.replace("install", "DEVICE=A:\\ANSI.SYS /x\ninstall")
                logs = []
                for make in self.msdos, self.lionsdos:
                    img = str(self.config_disk(make(prog="config.com", data=False), config, files))
                    with VM(img) as vm:
                        vm.wait_log("disk E\ncreate cf=0001")
                        vm.wait_log("cursor dx")
                        if not ansi:
                            time.sleep(1)
                            vm.type("x")
                        logs.append(vm.wait_log("END\n"))
                if not ansi:            # without ANSI.SYS the position depends
                    logs = [re.sub("cursor.*", "", log) for log in logs]  # on our messages
                self.same(["log"], logs[:1], logs[1:])

    def config_screen(self, config, batch, want):
        img = self.config_disk(str(self.lionsdos(prog="command.com")), config, batch=batch)
        mt("mmd", img, "::SUB")
        mt("mcopy", img, B / "command.com", "::SUB/SH.COM")
        with VM(img) as vm:
            return vm.wait_for(want)

    def test_config_messages(self):
        screen = self.config_screen(
            "bogus\n\n ; x\nfiles=7\nbuffers=100\nlastdrive=5\ndevice=no.sys\ncountry=49\ndevice",
            "@set", "COMSPEC=")
        self.assertEqual(re.findall("CONFIG.SYS line (.*)", screen), [
            "1: unknown command", "4: bad value", "5: bad value", "6: bad value",
            "7: bad or missing file", "8: not supported yet", "9: bad or missing file"])
        self.config_screen("shell=\\nothere.com", "@set", "COMMAND.COM\nPATH=\nCOMSPEC=A:\\COMMAND.COM")

    def test_config_environment(self):
        """SHELL= with a path, and /E: for more than the usual 512 bytes."""
        batch = "@echo off\n" + "".join(f"set v{i}={'x' * 110}\n" for i in range(9)) + "set\n"
        screen = self.config_screen("shell=a:\\sub\\sh.com /e:2000 /p", batch, "V8=")
        self.assertIn("COMSPEC=A:\\SUB\\SH.COM", screen)

    def test_path_variable(self):
        """As in MS-DOS, the first environment has an empty PATH=, which
        DESQview 1.03 needs; PATH shows it as no path, PATH ; leaves it
        and SET PATH= removes it."""
        screen = self.config_screen(
            "files=8", "@echo off\nset\npath\npath a:\\\npath ;\npath\nset\nset path=\nset\necho end\n", "end")
        first, after, removed = screen.split("No Path")[0], screen.split("No Path")[2], screen.split("COMSPEC")[3]
        self.assertIn("PATH=\nCOMSPEC=A:\\COMMAND.COM", first)
        self.assertEqual(screen.count("No Path"), 2)
        self.assertIn("\nPATH=\n", after)
        self.assertNotIn("PATH", removed)

    def run_ansi(self, img, driver, options=""):
        files = [self.tmp / "ANSI.SYS", B / "ansi.com"]
        shutil.copyfile(driver, files[0])
        img = self.config_disk(str(img), f"DEVICE=ANSI.SYS {options}\nSHELL=\\ANSI.COM\n", files)
        with VM(img) as vm:
            vm.wait_log("KEYS\n", 60)
            for key in ("shift+a shift+b f1 f2 c d e x up home delete ctrl+up alt+a "
                        "shift+tab f11 kp_enter q ctrl+pause").split():
                vm.key(*key.split("+"))
                time.sleep(0.12)
            return vm.wait_log("END\n")

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    @unittest.skipUnless((DRIVERS / "ANSI.SYS").exists(), f"no ANSI.SYS in {DRIVERS}")
    def test_ansi(self):
        """Our ANSI.SYS does to screen and keys what Microsoft's does."""
        for options in "", "/X":
            with self.subTest(options=options):
                want = self.run_ansi(self.msdos(prog="ansi.com", data=False),
                                     DRIVERS / "ANSI.SYS", options)
                got = self.run_ansi(self.lionsdos(prog="ansi.com", data=False),
                                    B / "ansi.sys", options)
                if VM is QEMU:              # MS-DOS lets the BIOS scroll: a new line
                    want, got = (re.sub(r"(?m)^(  18..) ..20", r"\1 --20", log)     # is plain there,
                                 for log in (want, got))    # in the colour set on real ones
                self.same(["log"], [want], [got])

    def test_mem(self):
        """MEM /V: nothing is missing, unused drive letters have their price."""
        img = self.config_disk(str(self.lionsdos(prog="command.com")),
                               "DEVICE=ANSI.SYS\nDEVICE=TESTDRV.SYS\nLASTDRIVE=Z\nFILES=30\n",
                               [B / "ansi.sys", B / "testdrv.sys", B / "mem.com"], "@mem /v\n")
        with VM(img) as vm:
            screen = vm.wait_for("for the largest program")
        parts, totals = screen.split("Bytes\n")[1].split("\n\n")[:2]
        sizes = [int(line.split()[0]) for line in parts.splitlines()]
        self.assertEqual(sum(sizes), int(totals.split()[0]), screen)
        self.assertIn("LASTDRIVE=Z, 145 each; unused: 22 = 3190 bytes wasted", screen)
        self.assertIn("FILES=30, 59 each", screen)
        self.assertIn("TESTDRV   driver", parts)

    def test_lastdrive(self):
        """Loaded disks go on behind H: if LASTDRIVE allows it."""
        for last, want in ("", "no drive letter left"), ("LASTDRIVE=J\n", "Directory of J:\\"):
            with self.subTest(last=last):
                img = self.config_disk(str(self.lionsdos(prog="command.com")),
                                       "DEVICE=TESTDRV.SYS\n" * 4 + last,
                                       [B / "testdrv.sys"], "copy t.com j:\ndir j:\n")
                with VM(img) as vm:
                    vm.wait_for(want)

    def run_swap(self, img):
        """Copy to B: and back with one drive, changing diskettes when asked."""
        other = self.tmp / "other.img"
        build(other, "720", B / "boot.bin", B / "mbr.bin", [])
        path = self.tmp / "t.txt"
        path.write_bytes(b"to the other diskette\r\n")
        mt("mcopy", str(img), "-o", path, "::T.TXT")
        path.write_bytes(b"@echo off\r\n")       # no questions for date and time
        mt("mcopy", str(img), "-o", path, "::AUTOEXEC.BAT")
        disks = {"A": str(img), "B": str(other)}
        asked = []
        with VM(img, keep=True) as vm:
            vm.wait_for(">")
            for line in ("copy t.txt b:", "type b:t.txt", "ren t.txt a.txt", "dir b:"):
                vm.type(keynames("cls\n"))
                time.sleep(1)
                vm.type(keynames(line + "\n"))
                asked.append(line)
                seen = 0
                for _ in range(40):         # every new question is answered
                    time.sleep(0.25)
                    found = re.findall("Insert diskette for drive (.):", vm.screen())
                    if len(found) > seen:
                        seen = len(found)
                        asked.append(found[-1])
                        vm.cmd("blockdev-change-medium", device="floppy0",
                               filename=disks[found[-1]], format="raw")
                        time.sleep(0.5)
                        vm.type("spc")
            vm.cmd("quit")
            vm.proc.wait()
        return asked, self.disk(img), self.disk(other)

    def run_same_serial(self, img):
        other = self.tmp / "other.img"
        shutil.copyfile(img, other)
        (self.tmp / "NEW.TXT").write_bytes(b"new\r\n")
        mt("mcopy", other, self.tmp / "NEW.TXT", "::NEW.TXT")
        with VM(img) as vm:
            vm.wait_for(">")
            vm.type(keynames("dir\n"))
            vm.wait_for("bytes free")
            vm.cmd("blockdev-change-medium", device="floppy0", filename=str(other), format="raw")
            time.sleep(3)                   # longer than a disk is trusted
            vm.type(keynames("cls\ntype new.txt\n"))
            return vm.wait_for("\n\nA:\\")

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_same_serial(self):
        """A diskette changed for a copy with the same serial number is read
        anew when the drive cannot tell, as in MS-DOS."""
        for img in (self.msdos(prog=None), self.lionsdos(prog="command.com")):
            self.assertIn("type new.txt\nnew", self.run_same_serial(img))

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_swap(self):
        """One floppy drive is A: and B:, with a prompt to change diskettes."""
        want = self.run_swap(self.msdos(prog=None))
        got = self.run_swap(self.lionsdos(prog="command.com"))
        self.assertEqual(want[0], ["copy t.txt b:", "B", "type b:t.txt", "ren t.txt a.txt", "A", "dir b:", "B"])
        self.same(("asked", "A:", "B:"), [str(w) for w in want], [str(g) for g in got])

    def test_config_hd(self):
        """On a hard disk the first loaded drive is D:."""
        img = self.tmp / "hd.img"
        vol = build(img, "hd", B / "boot.bin", B / "mbr.bin",
                    [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM")])
        (self.tmp / "c").write_bytes(b"DEVICE=C:\\TESTDRV.SYS\r\n")
        (self.tmp / "a").write_bytes(b"copy c:\\command.com d:\\x.com\r\ncopy d:x.com e:\r\ndir e:\r\n")
        mt("mcopy", vol, self.tmp / "c", "::CONFIG.SYS")
        mt("mcopy", vol, self.tmp / "a", "::AUTOEXEC.BAT")
        mt("mcopy", vol, B / "testdrv.sys", "::TESTDRV.SYS")
        with VM(img, hd=True) as vm:
            size = (B / "command.com").stat().st_size
            vm.wait_for(f"{(37 - -(-size // 512)) * 512} bytes free")

    def test_partition_end(self):
        """INT 25h stays inside the partition, even where the disk and the
        file system go on."""
        img = self.tmp / "hd.img"
        build(img, "hd", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "part.com", "COMMAND.COM")])
        with img.open("r+b") as f:
            f.seek(446 + 12)
            size, = struct.unpack("<I", f.read(4))
            f.seek(446 + 12)
            f.write(struct.pack("<I", size - 100))
        with VM(img, hd=True) as vm:
            log = vm.wait_log("END\n")
        self.assertEqual(log, "boot cf=0000\nlast cf=0000\nlast two cf=0001\n"
                              "behind cf=0001\nEND\n")

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_config_xt(self):
        img = self.config_disk(str(self.lionsdos(prog="command.com")),
                               "DEVICE=ANSI.SYS\nDEVICE=TESTDRV.SYS\n",
                               [B / "ansi.sys", B / "testdrv.sys"],
                               "@echo off\ncopy t.com d:\necho \x1b[2J\x1b[3;5Hover here\ndir d:\n")
        with XT(img, "720k") as vm:
            screen = vm.wait_for("bytes free")
        self.assertTrue(screen.startswith("over here"), screen)     # leading space stripped
        self.assertIn("1 file(s)", screen)

    def run_write(self, img, check=True, vm=VM):
        with vm(img, keep=True) as vm:
            log = vm.wait_log("END\n", 60)
            time.sleep(0.5)
            vm.cmd("quit")
            vm.proc.wait()
        return log, self.disk(img) if check else None

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_write(self):
        self.write_test("write.bin")

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_fcb(self):
        self.write_test("fcb.bin")

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_hostile(self):
        """Disk errors, critical error handlers and TSRs that call DOS. After
        a failed write MS-DOS 5 forgets the data; we keep it and write it
        when the disk takes it (the lines starting with ~). On 86Box MS-DOS
        then hangs in its buffers, so its side is always QEMU's."""
        kw = dict(prog="hostile.bin", data=False)
        want = self.run_write(self.msdos(**kw), check=False, vm=QEMU)[0]
        log, disk = self.run_write(self.lionsdos(**kw))
        ours = [l for l in log.splitlines() if l.startswith("~")]
        self.same(["log"], ["\n".join(l for l in want.splitlines() if not l.startswith("~"))],
                  ["\n".join(l for l in log.splitlines() if not l.startswith("~"))])
        self.assertEqual(ours, ["~commit cf=0001", "~commit again cf=0000", "~close cf=0000",
                                "~  critical errors ax=0001", "~  critical errors ax=0000"])
        self.assertIn("/ONE.DAT ['A'] 43 ", disk)
        self.assertIn("/TWO.DAT ['A'] 43 ", disk)

    def fs_disk(self, img):
        """Directories to the path length limit, a broken chain, files
        that may not go, a directory with a dot file in it."""
        vol = str(img)
        path = ""
        for i in range(1, 9):
            path += f"/DIR{i:05}.EXT"
            mt("mmd", vol, "::" + path)
            if i >= 5:
                (self.tmp / "file").write_bytes(b"level %d" % i)
                mt("mcopy", vol, self.tmp / "file", f"::{path}/FILE.TXT")
        path = path[:5 * 13]
        mt("mmd", vol, "::/DIR00001.EXT/DIR00002.EXT/DIR00003.EXT/DIR00004.EXT/ABCDEFGH.IJ")
        f = self.tmp / "file"
        for where, text in ((path[:-13] + "/ABCDEFGH.IJ", b"66 long"),):
            f.write_bytes(text)
            mt("mcopy", vol, f, f"::{where}/FILE.TXT")
        f.write_bytes(pattern(3000))
        mt("mcopy", vol, f, "::BROKEN.TXT")
        f.write_bytes(b"x")
        for name, attr in ("HID.TXT", "+h"), ("SYS.TXT", "+s"):
            mt("mcopy", vol, f, "::" + name)
            mt("mattrib", vol, attr, "::" + name)
        mt("mmd", vol, "::SUB")
        mt("mmd", vol, "::DOTDIR")
        mt("mcopy", vol, f, "::DOTDIR/ENV")
        data = bytearray(pathlib.Path(img).read_bytes())
        bps, spc = int.from_bytes(data[11:13], "little"), data[13]
        res, fats = int.from_bytes(data[14:16], "little"), data[16]
        roots, spf = int.from_bytes(data[17:19], "little"), int.from_bytes(data[22:24], "little")
        root = (res + fats * spf) * bps
        first = root + roots * 32
        def entry(base, name):
            for off in range(base, base + 16 * 32 * spc, 32):
                if data[off:off + 11] == name:
                    return off
            raise KeyError(name)
        def setfat(clus, value):
            for copy in range(fats):
                at = (res + copy * spf) * bps + clus * 3 // 2
                old = int.from_bytes(data[at:at + 2], "little")
                new = (old & 0x000F) | (value << 4) if clus & 1 else (old & 0xF000) | value
                data[at:at + 2] = new.to_bytes(2, "little")
        broken = entry(root, b"BROKEN  TXT")
        setfat(int.from_bytes(data[broken + 26:broken + 28], "little"), 1)
        dotdir = entry(root, b"DOTDIR     ")
        clus = int.from_bytes(data[dotdir + 26:dotdir + 28], "little")
        env = entry(first + (clus - 2) * spc * bps, b"ENV        ")
        data[env:env + 11] = b".ENV       "
        pathlib.Path(img).write_bytes(data)
        return img

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_fs(self):
        """The edges of the file system, see tests/progs/fs.asm."""
        kw = dict(prog="fs.bin", data=False)
        want = self.run_write(self.fs_disk(self.msdos(**kw)), check=False)[0]
        got = self.run_write(self.fs_disk(self.lionsdos(**kw)), check=False)[0]
        self.same(["log"], [want], [got])

    def run_change(self, img):
        """CHANGE.COM: B: changed while a file on it is open; each critical
        error is answered with the right diskette back in. Returns the log
        and both diskettes as fsck and mtools see them."""
        disks = []
        for name, serial in ("b1", "11111111"), ("b2", "22222222"):
            disk = self.tmp / f"{name}.img"
            disk.write_bytes(bytes(720 * 1024))
            mt("mformat", str(disk), "-f", "720", "-v", name.upper(), "-N", serial, "::")
            disks.append(disk)
        blank = disks[1].read_bytes()
        with VM(img, keep=True, b=disks[0]) as vm:
            def put(disk):              # as long as a person takes: QEMU's
                vm.cmd("blockdev-change-medium", device="floppy1", filename=str(disk),
                       format="raw")    # drives have no change line, DOS
                time.sleep(2.5)         # trusts a disk for 2 seconds
            vm.wait_log("CHANGE\n", 60)
            put(disks[1])
            vm.type("spc")
            seen = 0
            end = time.monotonic() + 60
            while "END\n" not in (log := vm.log()):
                if log.count("CRITICAL") > seen:
                    seen = log.count("CRITICAL")
                    put(disks[0])
                    vm.type("spc")
                self.assertLess(time.monotonic(), end, log)
                time.sleep(0.2)
            vm.cmd("quit")
            vm.proc.wait()
        return log, self.disk(disks[0]), disks[1].read_bytes() == blank

    def test_change(self):
        """A diskette changed under an open file: one question for the
        right one, then all goes there. (MS-DOS 5 in QEMU only reports
        "sector not found" again and again from then on.)"""
        log, disk, untouched = self.run_change(self.lionsdos(prog="change.com", data=False))
        self.assertEqual(log, "create cf=0000\nwrite ax=0BB8 cf=0000\nCHANGE\n"
                         "CRITICAL ax=000F\nwrite ax=0BB8 cf=0000\nclose cf=0000\n"
                         "free on B bx=02C3\nEND\n")
        self.assertIn("::/KEEP.DAT ['A'] 6000 ", disk)
        self.assertTrue(untouched, "the other diskette was written to")

    def kern_disk(self, img):
        """Files for tests/progs/kern.asm"""
        vol = str(img)
        def put(name, data):
            (self.tmp / "file").write_bytes(data)
            mt("mcopy", vol, self.tmp / "file", "::" + name)
        def mz(code, pages=1, header=2, extra=b""):
            size = header * 16 + len(code)
            head = struct.pack("<2s13H", b"MZ", size % 512, pages, 0, header, 0x10, 0xFFFF,
                               -(-len(code) // 16), 0x100, 0, 0, 0, 0x1C, 0)
            return head.ljust(32, b"\0") + code + extra
        # exit code 1 if what follows the image was loaded with it
        check = bytes.fromhex("b000 2e803e100043 7502 b001 b44c cd21")
        put("SHORT.EXE", mz(check, extra=b"C" * 64))
        put("NOPAGES.EXE", mz(check, pages=0))
        put("BIGHDR.EXE", mz(check, header=0x40))
        put("AL.EXE", mz(bytes.fromhex("b44c cd21")))      # exit with AL as given
        put("IN.TXT", b"abc\r\n")
        put("Long File Name.txt", b"long")
        mt("mmd", vol, "::SUB")
        return img

    @unittest.skipUnless(MSDOS5.exists(), f"no reference at {MSDOS5}")
    def test_kern(self):
        """Corners of the kernel, see tests/progs/kern.asm."""
        kw = dict(prog="kern.bin", data=False)
        want = self.run_write(self.kern_disk(self.msdos(**kw)))
        got = self.run_write(self.kern_disk(self.lionsdos(**kw)))
        drop = lambda log: "\n".join(l for l in log.splitlines() if not l.startswith("~"))
        # different, ours: a label search skips long names' entries, which
        # MS-DOS 5 takes for the label
        ms = drop(want[0]).replace("label search cf=0000\n  Be\n", "label search cf=0001\n")
        self.same(("log", "disk"), (ms, want[1]), (drop(got[0]), got[1]))
        self.assertEqual([l for l in got[0].splitlines() if l.startswith("~")],
                         ["~chars written ax=0009", "~  INT 23h ax=0001"])   # ^C CR LF 12345

    def write_test(self, prog):
        kw = dict(prog=prog, data=False)
        want = self.run_write(self.msdos(**kw))
        got = self.run_write(self.lionsdos(**kw))
        # the seconds of a file made meanwhile, 12:34:..: 86Box's diskettes
        # take their time (1875h 64xxh in an FCB)
        want, got = ([re.sub(r"(7518)[0-9A-F]{2}(64)", r"\1--\2", t) for t in side] for side in (want, got))
        self.same(("log", "disk"), want, got)

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_core_xt(self):
        img = self.lionsdos()
        screen = run_core_xt(img)
        self.assertEqual(screen, run_core(img)[1])

if __name__ == "__main__":
    unittest.main()
