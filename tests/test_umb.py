# SPDX-License-Identifier: GPL-3.0-only
"""Upper memory: DOS=UMB, DEVICEHIGH, LH and AH=58h, compared with MS-DOS 5
on the same machine with MS-DOS 5's HIMEM.SYS and EMM386.EXE, which give the
upper memory blocks through XMS. UMB.COM (tests/progs/umb.asm) shows the
link state and strategy calls, where blocks land, and the chain above
640 KB. Then our own: MEM, LOADMOD and MODULE= in upper memory."""
import concurrent.futures, pathlib, re, shutil, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt
from test_dos import MSDOS5
from mkimage import build
from vm import MORE, QEMU, VM, XT, XT_BIN

B = reference.B
DRIVERS = ["HIMEM.SYS", "EMM386.EXE", "ANSI.SYS"]
HAVE = MSDOS5.exists() and all((reference.MSTOOLS / d).exists() for d in DRIVERS)
FIRST = "C801" if MORE else "CC01"      # the first upper block
UMB = "DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE NOEMS\nDOS=UMB\n"


def work(path):
    """The drivers are on B:, MS-DOS 5's diskette has no room for them."""
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "::")
    for d in DRIVERS:
        mt("mcopy", str(path), reference.MSTOOLS / d, "::" + d)


def boot(which, tmp, config, tools=(), mstools=()):
    tmp = pathlib.Path(tmp) / which
    tmp.mkdir()
    cfg = tmp / "CONFIG.SYS"
    cfg.write_bytes(config.replace("\n", "\r\n").encode())
    if which == "ms":
        img = reference.msdos(tmp, [B / "umb.com", B / "mem.com", *mstools])
        mt("mcopy", str(img), "-o", cfg, "::CONFIG.SYS")
        return img
    return reference.lionsdos(tmp, [B / "umb.com", cfg, *tools])


def run(which, config, commands, tools=(), mstools=()):
    with tempfile.TemporaryDirectory() as tmp:
        disk = pathlib.Path(tmp) / "work.img"
        work(disk)
        return reference.run(boot(which, tmp, config, tools, mstools), disk, commands)


@unittest.skipUnless(HAVE, "no MS-DOS 5 with HIMEM.SYS and EMM386.EXE")
class Upper(unittest.TestCase):
    def same(self, config, commands):
        with concurrent.futures.ThreadPoolExecutor(2) as both:
            want = both.submit(run, "ms", config, commands)
            got = both.submit(run, "ours", config, commands)
            want, got = want.result(), got.result()
        for command, w, g in zip(commands, want, got):
            with self.subTest(command=command):
                self.assertEqual(g, w)
        return got

    COMMANDS = ["a:umb", "a:umb /w", "lh a:umb /w", "loadhigh a:umb /w", "a:umb /w"]

    def test_umb(self):
        """The upper blocks linked in as MS-DOS 5 does it, the strategies,
        LH: program and environment up there."""
        got = self.same(UMB, self.COMMANDS)
        self.assertIn(f"\n{FIRST} M 0000 ", got[0])
        self.assertTrue(got[2].startswith("program, environment, size: H H"), got[2])

    def test_devicehigh(self):
        got = self.same(UMB + "DEVICEHIGH=B:\\ANSI.SYS\n", self.COMMANDS[:1])
        self.assertIn(f"\n{FIRST} M 0008 0107 SD", got[0])

    def test_high(self):
        """DOS=HIGH: the kernel in the HMA, the upper blocks the same. Ours
        has HIMEM put its own code there too, as MS-DOS does (INT 2Fh AX=
        4A01h, 4A02h). MEM tells from AX=3306h."""
        got = self.same(UMB.replace("DOS=UMB", "DOS=HIGH,UMB") + "DEVICEHIGH=B:\\ANSI.SYS\n",
                        self.COMMANDS[:3])
        self.assertIn(f"\n{FIRST} M 0008 0107 SD", got[0])
        want, got = (run(w, "DEVICE=B:\\HIMEM.SYS\nDOS=HIGH\n", ["a:mem", "a:mem /v"],
                         [B / "mem.com"]) for w in ("ms", "ours"))
        self.assertTrue(want[0].endswith("\n  DOS is in the high memory area"), want[0])
        self.assertTrue(got[0].endswith("\n  DOS is in the high memory area"), got[0])
        self.assertRegex(got[1], r"\n +1\d\d\d  HIMEM     driver\n")   # (its A20 handler differs)
        self.assertRegex(got[0], r"   637\d\d\d  free, 622 KB\n")     # MS-DOS 5: 622.7 KB

    def test_none(self):
        """DOS=UMB without upper memory, and upper memory without DOS=UMB:
        nothing to link, LH only changes the strategy."""
        self.same("DEVICE=B:\\HIMEM.SYS\nDOS=UMB\nDEVICEHIGH=B:\\ANSI.SYS\n", self.COMMANDS)
        self.same("DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE NOEMS\n", self.COMMANDS[:3])

    def test_ours(self):
        """MEM shows upper memory. MODULE= and LOADMOD put modules there: no
        hole below 640 KB."""
        tools = [B / "mem.com", B / "loadmod.com", B / "kmdtest.kmd"]
        out = run("ours", UMB + "DEVICEHIGH=B:\\ANSI.SYS\nMODULE=A:\\KMDTEST.KMD\n",
                  ["a:mem /v", "a:loadmod", "a:loadmod /u kmdtest", "a:loadmod a:kmdtest",
                   "a:loadmod", "a:mem"], tools)
        upper = out[0][out[0].index("Upper memory"):]
        self.assertRegex(upper, r"\n +\d+  ANSI +driver\n +448  KMDTEST +program\n +\d+  free\n")
        self.assertRegex(out[1], r"\nKMDTEST   C[8-F][0-9A-F]{2}    432$")
        self.assertEqual(out[2:4], ["KMDTEST unloaded", "KMDTEST loaded"])
        self.assertEqual(out[4], out[1])
        self.assertNotIn("  free\n      448", out[0])           # nothing low
        self.assertRegex(out[5], r"\n +\d+  bytes of upper memory, " + f"{79 + MORE} KB\n")

    def test_config(self):
        """DOS= takes HIGH, LOW, UMB and NOUMB; anything else is a bad value."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = tmp / "work.img"
            work(disk)
            img = boot("ours", tmp, "DOS=HIGH,UMB\nDOS=LOW, NOUMB\nDOS=UMBS\n")
            with VM(str(img), b=str(disk)) as vm:
                screen = vm.wait_for("A:\\>")
        self.assertEqual(re.findall("CONFIG.SYS line (.*)", screen), ["3: bad value"])

    def test_buffers(self):
        """BUFFERS=n[,m][,HMA]: n 1-99, m 0-8, HMA (ours) the third."""
        config = ("BUFFERS=20,9\nBUFFERS=20,HMA\nBUFFERS=20,,XMS\nBUFFERS=20,4,HMA x\n"
                  "BUFFERS=20 , 4 , hma\nBUFFERS=30,\nBUFFERS=0\nBUFFERS=100\n"
                  "BUFFERS=15,8 ; comment\n")
        with tempfile.TemporaryDirectory() as tmp:
            img = config_disk(tmp, config, "@echo off\nmem /v | find \"BUFFERS\"\necho END\n",
                              ["mem.com", "find.com"])
            with VM(str(img)) as vm:
                screen = vm.wait_for("END")
        self.assertEqual(re.findall("CONFIG.SYS line (.*)", screen),
                         [f"{n}: bad value" for n in (1, 2, 3, 4, 7, 8)])
        self.assertIn("\n     7800  BUFFERS=15, 520 each\n", screen)


def config_disk(tmp, config, batch, files):
    """Our diskette with CONFIG.SYS, AUTOEXEC.BAT and files."""
    tmp = pathlib.Path(tmp)
    texts = []
    for name, text in ("CONFIG.SYS", config), ("AUTOEXEC.BAT", batch):
        (tmp / name).write_bytes(text.replace("\n", "\r\n").encode())
        texts.append((tmp / name, name))
    img = tmp / "lions.img"
    build(img, "720", B / "boot.bin", B / "mbr.bin",
          [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"), *texts]
          + [(B / f, f.upper()) for f in files])
    return img


class Probe(unittest.TestCase):
    """UMB= (LionsDOS): upper memory without XMS, where there is RAM."""
    FILES = ["umb.com", "mem.com", "find.com", "ansi.sys", "pam.sys"]
    BATCH = "@echo off\nlh umb /w\nmem\nmem /v | find \"ANSI\"\necho END\n"

    def boot(self, config, xt=False, batch=BATCH):
        with tempfile.TemporaryDirectory() as tmp:
            img = config_disk(tmp, config, batch, self.FILES)
            with XT(str(img), "720k", ram="D0000-EFFFF") if xt else VM(str(img)) as vm:
                return vm.wait_for("END\n" if xt else "END", 120)

    def check(self, screen, kb):
        self.assertIn("program, environment, size: H H ", screen)
        self.assertRegex(screen, rf"\n +{kb * 1024}  bytes of upper memory, {kb} KB\n")
        self.assertRegex(screen, r"\n +\d+  ANSI +driver\n")
        low = screen[:screen.index("bytes of upper memory")]
        self.assertNotIn("ANSI", low)

    @unittest.skipUnless(VM is QEMU, "QEMU's chipset")
    def test_qemu(self):
        """QEMU's ROM below and above: CC00-DFFF is RAM once PAM.SYS made it
        so, the rest of the range is cut. Bad ranges are refused."""
        screen = self.boot("DEVICE=A:\\PAM.SYS\nUMB=CC00-EFFF\nUMB=F000-F7FF\n"
                           "UMB=9000-9FFF\nUMB=D000\nDEVICEHIGH=A:\\ANSI.SYS\n")
        self.assertEqual(re.findall("CONFIG.SYS line (.*)", screen),
                         ["3: no memory there", "4: bad value", "5: bad value"])
        self.check(screen, 80)

    def test_none(self):
        """Without PAM.SYS it is all ROM: no upper memory, all low."""
        screen = self.boot("UMB=CC00-EFFF\nDEVICEHIGH=A:\\ANSI.SYS\n")
        self.assertIn("CONFIG.SYS line 1: no memory there", screen)
        self.assertIn("program, environment, size: L L ----", screen)
        self.assertNotIn("upper memory", screen)

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt(self):
        """An XT with a memory card at D000-EFFF; two ranges, one of them
        partly on the card."""
        screen = self.boot("UMB=D000-DFFF,E000-F3FF\nDEVICEHIGH=A:\\ANSI.SYS\n", xt=True)
        self.assertNotIn("CONFIG.SYS line", screen)
        self.check(screen, 128)

    HIGH = ("@echo off\ncopy umb.com x.com\ndir x.com | find \"1 file\"\ndel x.com\n"
            "lh umb /w\nmem /v | find \"LIONSDOS\"\nmem\necho END\n")

    def works(self, screen):
        self.assertNotIn("CONFIG.SYS line", screen)
        self.assertIn("1 file(s) copied", screen)
        self.assertRegex(screen, r"\n +1 file\(s\) +\d+ bytes\n")
        self.assertIn("program, environment, size: H H ", screen)
        return [int(n) for n in re.findall(r"\n +(\d+)  LIONSDOS.SYS", screen)]

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt_high(self):
        """DOS=HIGH: the kernel's code up there, the rest works. Before
        UMB=, and the first range too small for it."""
        screen = self.boot("DOS=HIGH\nUMB=D000-D1FF,D400-EFFF\n", True, self.HIGH)
        low, up = self.works(screen)
        self.assertLess(low, 4000)                      # data only
        self.assertGreater(up, 15000)                   # the code
        self.assertIn("free, 624 KB\n", screen)

    @unittest.skipUnless(XT_BIN.exists(), "no XT emulator, see 'make emu'")
    def test_xt_buffers(self):
        """BUFFERS=20,,HMA on an XT: no HMA, so behind the code up there."""
        screen = self.boot("DOS=HIGH\nUMB=D000-EFFF\nBUFFERS=20,,HMA\n", True,
                           self.HIGH.replace('find "LIONSDOS"', 'find "S"'))
        self.works(screen)
        self.assertRegex(screen, r"\n +\d+  LIONSDOS.SYS\n +9248  BUFFERS=\n")
        self.assertIn("free, 628 KB\n", screen)

    @unittest.skipUnless(VM is QEMU, "QEMU's chipset")
    def test_qemu_high(self):
        """Memory a driver brings: the code waits for it at the end of
        memory, then goes into the first upper block with room."""
        screen = self.boot("DEVICE=A:\\PAM.SYS\nDOS=HIGH\nUMB=CC00-CDFF,D000-DFFF\n",
                           batch=self.HIGH)
        low, up = self.works(screen)
        self.assertLess(low, 4000)
        self.assertGreater(up, 15000)
        self.assertIn("\n    73728  bytes of upper memory, 72 KB\n", screen)
        self.assertIn("free, 623 KB\n", screen)


if __name__ == "__main__":
    unittest.main()
