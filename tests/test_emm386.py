# SPDX-License-Identifier: GPL-3.0-only
"""EMM386.KMD: the V86 monitor, upper memory, EMS and DMA. DOS runs in V86
mode, XMS moves and A20 go through it, it goes again with LOADMOD /U.
V86.COM (tests/progs/v86.asm) says which mode DOS is in; EMSCHK.COM checks
all of EMS 4.0 (the same core as LTEMS.KMD's); DMATEST.COM
(tests/progs/dmatest.asm) has the BIOS's DMA read a diskette into upper
memory and the page frame, and write from there. VCPITEST.COM
(tests/progs/vcpitest.asm) is a VCPI client; Doom, with DOS/4GW, is another
(from .emu/doom19s.zip, "make doom" fetches it). Upper memory, DMA and VCPI
as MS-DOS 5's EMM386.EXE does them, side by side."""
import concurrent.futures, pathlib, re, sys, tempfile, time, unittest
from unittest import mock
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference, test_ems, test_umb
import mkdoom
from test_umb import B, HAVE, config_disk, run
from test_xms import FILEWORK
from vm import MORE, QEMU, VM, XT, keynames

EMM = "MODULE=A:\\XMS.KMD\nMODULE=A:\\EMM386.KMD\n"
TOOLS = [B / "xms.kmd", B / "emm386.kmd", B / "xmstest.com", B / "mem.com", B / "loadmod.com",
         B / "v86.com", B / "dmatest.com", B / "emschk.com", B / "vcpitest.com"]


def xms_free(mem):
    return int(re.search(r"\n +(\d+)  of it free \(XMS\)", mem)[1])


def xmstest(out):
    """XMSTEST's lines, but for how much is free and where a block is."""
    lines = []
    for line in out.splitlines():
        if line.startswith("free "):
            line = "free"
        elif line.startswith("lock "):
            line = " ".join(line.split()[:8] + line.split()[9:])
        lines.append(line)
    return lines


def vcpitest(which, config):
    """VCPITEST's lines, but for how much XMS all pages are."""
    test = [B / "vcpitest.com"]
    with tempfile.TemporaryDirectory() as tmp:
        disk = pathlib.Path(tmp) / "work.img"
        test_ems.work(disk)
        img = test_umb.boot(which, tmp, config, TOOLS if which == "ours" else (), test if which == "ms" else ())
        reference.run(img, disk, ["a:vcpitest > log.txt"], extra=["-m", "8"])
        lines = [line.rstrip() for line in test_ems.mt_text(disk, "LOG.TXT").splitlines()]
    all = lines.index("04 all pages 88 y") if "04 all pages 88 y" in lines else -2
    lines[all + 1] = "XMS less by all"
    return lines


VCPI = """XMS less by 0000
00 version 00 0100
01 interface 00 y00050007
02 highest page 00 y
03 free pages 00
04 eight pages 00 y
03 fewer: 00 0008
XMS less by 0000
06 page 50 00 00050000
06 page 100 8B
07 CR0 00 80000001
08 debug registers 00
09 DR0 00 12345678
0A vectors 00 08 70
0B 00
0D 8F
05 not given out 8A
0C trips 0064  00 00 00 8F CAFEF00D
05 eight pages 00
05 twice 8A
03 as before: 00 0000
XMS less by 0000
04 all pages 88 y
XMS less by all
03 as before: 00 0000
XMS less by 0000""".splitlines()


def screen(config):
    """What the start shows."""
    with tempfile.TemporaryDirectory() as tmp:
        img = config_disk(tmp, config, "@echo off\n", [t.name for t in TOOLS])
        with VM(str(img)) as vm:
            return vm.wait_for("A:\\>", 60)


class Emm386(unittest.TestCase):
    def test_xms(self):
        """Every XMS function answers as without it, A20 too. Only the free
        memory is less by its blocks, and a locked block lies higher."""
        got = test_ems.run("ours", EMM + "DOS=HIGH\n", ["a:v86", "a:xmstest"], TOOLS, (), ["-m", "8"])
        want = test_ems.run("ours", "MODULE=A:\\XMS.KMD\nDOS=HIGH\n", ["a:v86", "a:xmstest"], TOOLS, (),
                            ["-m", "8"])
        self.assertEqual(got[0], "V86 mode")
        self.assertEqual(want[0], "real mode")
        self.assertEqual(xmstest(got[1]), xmstest(want[1]))

    def test_start(self):
        """What it says, and why it does not start."""
        for args, want in (("", "256 KB EMS, page frame at D000h"),
                           ("RAM", f"256 KB EMS, page frame at D000h, {16 + MORE} KB upper memory"),
                           ("noems", f"{80 + MORE} KB upper memory"),
                           ("1024 frame=cc00 h=10", "1024 KB EMS, page frame at CC00h"),
                           ("RAM X=D000-DFFF", "no 64 KB free for the page frame (FRAME=, X=, NOEMS)"),
                           ("NOEMS X=D000-D3FF", f"{64 + MORE} KB upper memory"),
                           ("NOEMS I=C900-CBFF", f"{96 if MORE else 92} KB upper memory"),
                           ("10", "[KB] [RAM|NOEMS] [FRAME=] [I=] [X=] [H=]"),
                           ("RAMS", "[KB] [RAM|NOEMS] [FRAME=] [I=] [X=] [H=]")):
            with self.subTest(args=args):
                got = re.findall(r"EMM386: (.*)", screen(f"MODULE=XMS.KMD\nMODULE=EMM386.KMD {args}\n"))
                self.assertEqual(got, [want])
        self.assertIn("EMM386: needs XMS.KMD before it", screen("MODULE=EMM386.KMD\n"))

    def test_unload(self):
        """LOADMOD /U: back to real mode, all of XMS free again, EMS gone.
        Not while DOS has its upper memory."""
        got = run("ours", EMM + "DOS=HIGH\n", ["a:loadmod /u emm386", "a:v86", "a:mem"], TOOLS)
        want = run("ours", "MODULE=A:\\XMS.KMD\nDOS=HIGH\n", ["a:mem"], TOOLS)
        self.assertEqual(got[0], "EMM386 unloaded")
        self.assertEqual(got[1], "real mode")
        self.assertEqual(xms_free(got[2]), xms_free(want[0]))
        self.assertNotIn("EMS", got[2])
        got = run("ours", "MODULE=A:\\XMS.KMD\nMODULE=A:\\EMM386.KMD RAM\nDOS=UMB\n",
                  ["a:loadmod /u emm386", "a:v86"], TOOLS)
        self.assertEqual(got, ["EMM386: its upper memory is in use", "V86 mode"])

    def test_files(self):
        """Diskette work in V86 mode: the BIOS's DMA into memory below 1 MB."""
        got = run("ours", EMM, ["a:v86"] + FILEWORK, TOOLS + [B / "xcopy.com", B / "fc.com", B / "chkdsk.com"])
        self.assertEqual(got[0], "V86 mode")
        self.assertEqual(got[6].count("FC: no differences encountered"), 1, got[6])
        self.assertEqual(got[7].count("FC: no differences encountered"), 1, got[7])
        self.assertIn("      4096 bytes in 4 directories\n", got[9])
        self.assertNotIn("lost", got[9])

    def test_ems(self):
        """All of EMS 4.0 as LTEMS.KMD on the Lo-tech board has it: EMSCHK's
        lines, but for where the frame is (here D000h, not E000h)."""
        want = (reference.ROOT / "tests" / "progs" / "emschk.txt").read_text()
        want = want.replace("E000", "D000").replace(" 00 E0 00 00 00 E4 01 00 00 E8 02 00 00 EC 03 00",
                                                    " 00 D0 00 00 00 D4 01 00 00 D8 02 00 00 DC 03 00")
        with tempfile.TemporaryDirectory() as tmp:
            disk = pathlib.Path(tmp) / "work.img"
            test_umb.work(disk)
            img = test_umb.boot("ours", tmp, EMM.replace(".KMD\n", ".KMD 2048 FRAME=D000\n"), TOOLS)
            reference.run(img, disk, ["a:emschk > log.txt"])
            self.assertEqual(test_ems.mt_text(disk, "LOG.TXT"), want)

    def test_emsdisk(self):
        """EMSDISK.SYS on it, as on MS-DOS 5's EMM386: files to and from
        the RAM disk, CHKDSK finds nothing wrong."""
        tools = TOOLS + [B / "chkdsk.com", B / "fc.com", B / "xcopy.com"]
        got = test_ems.run("ours", EMM.replace(".KMD\n", ".KMD 1024\n") + "DEVICE=B:\\EMSDISK.SYS 512\n",
                           ["a:mem", "copy a:*.* c:", "md c:\\sub", "a:xcopy b:*.* c:\\sub",
                            "a:fc /b b:emm386.exe c:\\sub\\emm386.exe", "a:chkdsk c:"], tools)
        self.assertIn("\n  1048576  expanded memory (EMS), 1024 KB\n   524288  of it free, 512 KB", got[0])
        self.assertIn("FC: no differences encountered", got[4])
        self.assertIn("\n    520192 bytes total disk space\n", got[5])
        self.assertNotRegex(got[5], r"lost|error|Error|invalid|cross")

    def test_vcpi(self):
        """Every function, a hundred times into protected mode and back, all
        pages there are and all of XMS free again after it, with NOEMS too."""
        for option in "", "RAM", "NOEMS":
            with self.subTest(option=option):
                self.assertEqual(vcpitest("ours", f"{EMM.strip()} {option}\nDOS=HIGH\n"), VCPI)

    def test_vcpi_unload(self):
        """Not while a program has pages."""
        got = run("ours", EMM, ["a:vcpitest x", "a:loadmod /u emm386", "a:v86"], TOOLS)
        self.assertEqual([line.strip() for line in got], ["04 kept 00", "EMM386: a DOS extender uses it", "V86 mode"])

    @unittest.skipUnless(mkdoom.DOOM.exists() and mkdoom.MOUSE.exists(), 'no Doom, "make doom" fetches it')
    def test_doom(self):
        """Doom, twice, with sound and a mouse: its demo runs, it can be
        left, and all memory is free again."""
        for option in "RAM", "NOEMS":
            with self.subTest(option=option):
                self.doom(option)

    def doom(self, option):
        config = (f"MODULE=C:\\DOS\\XMS.KMD\nMODULE=C:\\DOS\\EMM386.KMD {option}\nDOS=HIGH,UMB\n"
                  "FILES=30\nMODULE=C:\\DOS\\MOUSE.KMD\n")
        auto = "@ECHO OFF\nPROMPT $P$G\nPATH C:\\DOS\nCD \\DOOM\n"
        with tempfile.TemporaryDirectory() as tmp:
            img = pathlib.Path(tmp) / "hd.img"
            with mock.patch.multiple(mkdoom, CONFIG=config, AUTOEXEC=auto):
                img.write_bytes(mkdoom.disk(pathlib.Path(tmp)))
            with VM(str(img), hd=True, keep=True, extra=("-m", "16", "-device", "sb16")) as vm:
                def mem():
                    vm.type(keynames("cls\nmem\n"))
                    vm.wait_for("DOS is in the high memory area", 20)
                    time.sleep(1)
                    return vm.screen()
                vm.wait_for("C:\\DOOM>", 60)
                before = mem()
                for _ in range(2):
                    vm.type(keynames("cls\ndoom\n"))
                    for _ in range(60):         # until it is in graphics mode
                        time.sleep(1)
                        if self.mode(vm) == 0x13:
                            break
                    self.assertEqual(self.mode(vm), 0x13, vm.screen())
                    time.sleep(12)              # the title, then the demo
                    vm.key("f10")
                    time.sleep(1)
                    vm.key("y")
                    vm.wait_for("DOOM, Knee-Deep in the Dead", 30)
                    vm.wait_for("C:\\DOOM>", 30)
                self.assertEqual(mem(), before)

    @staticmethod
    def mode(vm):
        if VM is QEMU:
            return int(vm.cmd("human-monitor-command", **{"command-line": "xp /1bx 0x449"}).split(":")[1], 16)
        return int(vm.box("memr 0x449 1")["data"], 16)

    def test_refused(self):
        """Without XMS.KMD before it: a message, DOS stays in real mode."""
        got = run("ours", "MODULE=A:\\EMM386.KMD\n", ["a:v86"], TOOLS)
        self.assertEqual(got[0], "real mode")

    def test_stop(self):
        """What V86 mode does not allow stops the machine with a message;
        Enter restarts it. Ctrl+Alt+Del restarts it too."""
        with tempfile.TemporaryDirectory() as tmp:
            img = config_disk(tmp, EMM, "@echo off\nv86\n", [t.name for t in TOOLS])
            with VM(str(img)) as vm:
                vm.wait_for("A:\\>")
                for keys in "v86 x\n", None:
                    vm.type(keynames("cls\n"))
                    time.sleep(0.5)
                    if keys:
                        vm.type(keynames(keys))
                        screen = vm.wait_for("Press Enter to restart")
                        self.assertRegex(screen, r"EMM386: a program did what V86 mode does not allow, "
                                                 r"exception 0D at [0-9A-F]{4}:[0-9A-F]{4}\.\s*Press Enter")
                        vm.key("ret")
                    else:
                        vm.key("ctrl", "alt", "delete")
                    vm.wait_for("Booting from" if VM is QEMU else "Award", 30)
                    self.assertIn("V86 mode\n", vm.wait_for("A:\\>", 60))

    def test_xt(self):
        """On an 8088: a message, nothing else."""
        with tempfile.TemporaryDirectory() as tmp:
            img = config_disk(tmp, "MODULE=EMM386.KMD\n", "@echo off\nloadmod\necho END\n",
                              ["emm386.kmd", "loadmod.com"])
            with XT(str(img), "720k") as vm:
                screen = vm.wait_for("END\n", 120)
        self.assertIn("CONFIG.SYS line 1: EMM386: needs a 386 or later\nNo modules loaded\n", screen)


@unittest.skipUnless(HAVE, "no MS-DOS 5 with HIMEM.SYS and EMM386.EXE")
class AsMs(unittest.TestCase):
    """The same as MS-DOS 5's HIMEM.SYS and EMM386.EXE, with the same
    options."""
    def same(self, option, commands):
        ms = f"DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE {option}\nDOS=UMB\n"
        ours = f"MODULE=A:\\XMS.KMD\nMODULE=A:\\EMM386.KMD {option}\nDOS=UMB\n"
        with concurrent.futures.ThreadPoolExecutor(2) as both:
            want = both.submit(run, "ms", ms, commands, (), [B / "dmatest.com"])
            got = both.submit(run, "ours", ours, commands, TOOLS)
            want, got = want.result(), got.result()
        for command, w, g in zip(commands, want, got):
            with self.subTest(option=option, command=command):
                self.assertEqual(g, w)
        return got

    def test_xms(self):
        """XMS with each option: the same answers, upper memory blocks (10h
        to 12h) too. But for the free memory (ours takes less), where a
        block lies, and the move XMS.KMD does as the specification wants."""
        for option in "", "RAM", "NOEMS":
            with self.subTest(option=option):
                with concurrent.futures.ThreadPoolExecutor(2) as both:
                    want = both.submit(test_ems.run, "ms", f"DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE {option}\n",
                                       ["a:xmstest"], (), [B / "xmstest.com"], ["-m", "8"])
                    got = both.submit(test_ems.run, "ours", f"{EMM.strip()} {option}\n", ["a:xmstest"], TOOLS,
                                      (), ["-m", "8"])
                    want, got = xmstest(want.result()[0]), xmstest(got.result()[0])
                self.assertEqual(want[9], "move 0001 0001 y 0001 0001 y n 0001 0001 n")
                self.assertEqual(got[9], "move 0001 0001 y 0001 0001 y y 0001 0001 y")
                self.assertEqual(got[:9] + got[10:], want[:9] + want[10:])
                self.assertEqual(got[-1], "other 0000 80 0000 80 0000 80" if option == ""
                                 else "other 0000 B0 0000 B2 0000 80")

    def test_vcpi(self):
        """VCPITEST the same. Only that the HMA is in the client's page table,
        too, and that the pages are XMS's, where EMM386.EXE has its own."""
        with concurrent.futures.ThreadPoolExecutor(2) as both:
            want = both.submit(vcpitest, "ms", "DEVICE=B:\\HIMEM.SYS\nDEVICE=B:\\EMM386.EXE RAM\n")
            got = both.submit(vcpitest, "ours", f"{EMM.strip()} RAM\n")
            want, got = want.result(), got.result()
        self.assertEqual([line.replace(" 00 n", " 00 y") for line in want], got)

    def test_noems(self):
        """Upper memory from C000h to DFFFh, but for the VGA BIOS: the same
        blocks, linked in the same way, LH and LOADHIGH the same. DMA into
        it."""
        got = self.same("NOEMS", test_umb.Upper.COMMANDS + ["a:dmatest emm386.exe"])
        self.assertIn(f"\n{test_umb.FIRST} M 0000 {0x13ED + MORE * 64:04X} ..\n", got[0])
        self.assertEqual(got[-1], "umb ok\nems none")

    def test_ram(self):
        """With EMS: the page frame at D000h, 16 KB upper memory before it.
        DMA into the frame across two windows and out of it."""
        got = self.same("RAM", test_umb.Upper.COMMANDS + ["a:dmatest emm386.exe"])
        self.assertEqual(got[-1], ("umb ok" if MORE else "umb none") + "\nems ok\nwrite ok")


if __name__ == "__main__":
    unittest.main()
