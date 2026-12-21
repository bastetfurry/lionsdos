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

B = reference.B
DRIVERS = ["HIMEM.SYS", "EMM386.EXE", "ANSI.SYS"]
HAVE = MSDOS5.exists() and all((reference.MSTOOLS / d).exists() for d in DRIVERS)
UMB = "DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE NOEMS\nDOS=UMB\n"


def work(path):
    """The drivers are on B:, MS-DOS 5's diskette has no room for them."""
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "::")
    for d in DRIVERS:
        mt("mcopy", str(path), reference.MSTOOLS / d, "::" + d)


def boot(which, tmp, config, tools=()):
    tmp = pathlib.Path(tmp) / which
    tmp.mkdir()
    cfg = tmp / "CONFIG.SYS"
    cfg.write_bytes(config.replace("\n", "\r\n").encode())
    if which == "ms":
        img = reference.msdos(tmp, [B / "umb.com"])
        mt("mcopy", str(img), "-o", cfg, "::CONFIG.SYS")
        return img
    return reference.lionsdos(tmp, [B / "umb.com", cfg, *tools])


def run(which, config, commands, tools=()):
    with tempfile.TemporaryDirectory() as tmp:
        disk = pathlib.Path(tmp) / "work.img"
        work(disk)
        return reference.run(boot(which, tmp, config, tools), disk, commands)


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
        self.assertIn("\nCC01 M 0000 ", got[0])
        self.assertTrue(got[2].startswith("program, environment, size: H H"), got[2])

    def test_devicehigh(self):
        got = self.same(UMB + "DEVICEHIGH=B:\\ANSI.SYS\n", self.COMMANDS[:1])
        self.assertIn("\nCC01 M 0008 0107 SD", got[0])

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
        self.assertRegex(out[1], r"\nKMDTEST   C[C-F][0-9A-F]{2}    432$")
        self.assertEqual(out[2:4], ["KMDTEST unloaded", "KMDTEST loaded"])
        self.assertEqual(out[4], out[1])
        self.assertNotIn("  free\n      448", out[0])           # nothing low
        self.assertRegex(out[5], r"\n +\d+  bytes of upper memory, 79 KB\n")

    def test_config(self):
        """DOS= takes HIGH, LOW, UMB and NOUMB; anything else is a bad value."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = tmp / "work.img"
            work(disk)
            img = boot("ours", tmp, "DOS=HIGH,UMB\nDOS=LOW, NOUMB\nDOS=UMBS\n")
            from vm import VM
            with VM(str(img), b=str(disk)) as vm:
                screen = vm.wait_for("A:\\>")
        self.assertEqual(re.findall("CONFIG.SYS line (.*)", screen), ["3: bad value"])


if __name__ == "__main__":
    unittest.main()
