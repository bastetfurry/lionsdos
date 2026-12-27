# SPDX-License-Identifier: GPL-3.0-only
import pathlib, re, subprocess, sys, tempfile, time, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "tests")]
from mkimage import build
from vm import VM, XT, XT_BIN, keynames
B = ROOT / "build"

XT_DRIVES = {"360": "360k", "720": "720k"}

class Boot(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.img = pathlib.Path(t.name) / "disk.img"

    def boot(self, fmt, files, expect, fragment=False, xt=False):
        vol = build(self.img, fmt, B / "boot.bin", B / "mbr.bin", files, fragment)
        if fragment:    # make sure the test really tests something
            out = subprocess.run(["mshowfat", "-i", vol, "::LIONSDOS.SYS"],
                                 check=True, capture_output=True, text=True).stdout
            self.assertGreater(out.count("<"), 5, out)
        with XT(self.img, XT_DRIVES[fmt]) if xt else VM(self.img, fmt == "hd") as vm:
            return vm.wait_for(expect)

    def test_dist(self):
        """The distribution disks start, and their tools run: MEM, and CHKDSK on
        the disk itself. The network: a disk of its own on 360 and 720 KB, the
        folder NET on the others."""
        from mkdist import make
        with tempfile.TemporaryDirectory() as out:
            for disk in make(out):
                listing = subprocess.run(["mdir", "-/", "-b", "-i", disk, "::"], check=True,
                                         capture_output=True, text=True).stdout
                files = {"-tools": "LESS.COM", "-net": "NETSETUP.COM"}
                end = next((e for e in files if disk.stem.endswith(e)), None)
                if end:                         # files only, nothing starts
                    with self.subTest(disk=disk.name):
                        self.assertIn("::/" + files[end], listing)
                    continue
                fmt = disk.stem.rsplit("-", 1)[1][:-1]
                self.assertEqual("::/NET/NETSETUP.COM" in listing, fmt in ("1200", "1440"))
                for xt in (False, True) if fmt in XT_DRIVES else (False,):
                    with self.subTest(fmt=fmt, xt=xt):
                        with XT(disk, XT_DRIVES[fmt]) if xt else VM(disk) as vm:
                            vm.wait_for("A:\\>")
                            vm.type(keynames("mem\n"))
                            vm.wait_for("largest program")
                            vm.type(keynames("cls\nchkdsk\n"))
                            screen = vm.wait_for("available allocation units", 120)
                            self.assertNotIn("Errors", screen)

    def test_payload(self):
        for fmt in "360", "720", "1200", "1440", "hd":
            for fragment in False, True:
                with self.subTest(fmt=fmt, fragment=fragment):
                    self.boot(fmt, [(B / "bootpay.bin", "LIONSDOS.SYS")],
                              "PAYLOAD OK " + ("HD" if fmt == "hd" else "FD"), fragment)

    def test_missing(self):
        for fmt in "1440", "hd":
            with self.subTest(fmt=fmt):
                self.boot(fmt, [], "No LIONSDOSSYS")

    def test_empty(self):
        """A LIONSDOS.SYS of no bytes (no cluster): not loaded from cluster 0"""
        empty = pathlib.Path(self.img).with_name("empty")
        empty.write_bytes(b"")
        self.boot("1440", [(empty, "LIONSDOS.SYS")], "No LIONSDOSSYS")

    def test_kernel(self):
        self.boot("1440", [(B / "lionsdos.sys", "LIONSDOS.SYS")], "missing A:\\COMMAND.COM")

    def test_rom_init(self):
        """Design rule 2: before INIT has copied itself to RAM, it writes
        nothing through CS (in ROM that would be lost)."""
        text = (ROOT / "kernel/init.asm").read_text().split("\n.moved:")[0]
        writes = [l for l in text.splitlines()
                  if re.match(r"\s*(mov|add|sub|inc|dec|or|and|xor|pop)\w*\s+(byte |word )?\[cs:", l)]
        self.assertEqual(writes, [])

    def test_warm_reboot(self):
        """After a reboot that keeps the RAM, an old CONFIG.SYS in it is
        not read again: INSTALL ran once (I), the shell twice (S)."""
        progs = {"COMMAND.COM": "mov al, 'S'\nout 0xE9, al\nmov dx, cfg\nmov ah, 0x41\n"
                                "int 0x21\njc done\nint 0x19\ndone: mov al, 'E'\nout 0xE9, al\n"
                                "stop: hlt\njmp stop\ncfg: db 'CONFIG.SYS', 0",
                 "I.COM": "mov al, 'I'\nout 0xE9, al\nmov ax, 0x4C00\nint 0x21"}
        files = [(B / "lionsdos.sys", "LIONSDOS.SYS")]
        tmp = self.img.parent
        for name, code in progs.items():
            (tmp / "p.asm").write_text("org 0x100\n" + code + "\n")
            subprocess.run(["nasm", "-f", "bin", "-o", tmp / name, tmp / "p.asm"], check=True)
            files.append((tmp / name, name))
        (tmp / "CONFIG.SYS").write_bytes(b"INSTALL=\\I.COM\r\n")
        files.append((tmp / "CONFIG.SYS", "CONFIG.SYS"))
        build(self.img, "1440", B / "boot.bin", B / "mbr.bin", files)
        with VM(self.img) as vm:
            self.assertEqual(vm.wait_log("E"), "ISSE")

    def test_ctrl_alt_del(self):
        """Ctrl+Alt+Del, a reset that keeps the RAM, with DOS=HIGH: the
        start-up code's variables of the last start must not count, the
        shell comes again (S, twice)."""
        tmp = self.img.parent
        (tmp / "p.asm").write_text("org 0x100\nmov al, 'S'\nout 0xE9, al\nsti\n"
                                   "stop: hlt\njmp stop\n")
        subprocess.run(["nasm", "-f", "bin", "-o", tmp / "COMMAND.COM", tmp / "p.asm"], check=True)
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=\\XMS.KMD\r\nDOS=HIGH\r\n")
        build(self.img, "1440", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (tmp / "COMMAND.COM", "COMMAND.COM"),
               (B / "xms.kmd", "XMS.KMD"), (tmp / "CONFIG.SYS", "CONFIG.SYS")])
        with VM(self.img) as vm:
            self.assertEqual(vm.wait_log("S"), "S")
            vm.key("ctrl", "alt", "delete")
            self.assertEqual(vm.wait_log("SS"), "SS")

    def test_clock(self):
        """DATE and TIME set the battery clock of an AT, too: after a reset
        it still says so (-rtc clock=vm: the PC's clock, not the host's)"""
        import reference
        with VM(reference.lionsdos(self.img.parent, []), extra=["-rtc", "clock=vm"]) as vm:
            vm.wait_for("A:\\>", 30)
            vm.type(keynames("date 7-15-2027\ntime 14:30:00\n"))
            time.sleep(1)
            vm.cmd("system_reset")
            vm.wait_for("A:\\>", 30)
            vm.type(keynames("cls\ndate\n"))
            vm.wait_for("Enter new date", 10)
            vm.type(keynames("\ntime\n"))
            screen = vm.wait_for("Enter new time", 10)
            self.assertIn("Current date is Thu 07-15-2027", screen)
            self.assertRegex(screen, r"Current time is 14:3[01]:")

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt(self):
        for fmt in XT_DRIVES:
            for fragment in False, True:
                with self.subTest(fmt=fmt, fragment=fragment):
                    self.boot(fmt, [(B / "bootpay.bin", "LIONSDOS.SYS")],
                              "PAYLOAD OK FD", fragment, xt=True)
        self.boot("360", [(B / "lionsdos.sys", "LIONSDOS.SYS")],
                  "missing A:\\COMMAND.COM", xt=True)

if __name__ == "__main__":
    unittest.main()
