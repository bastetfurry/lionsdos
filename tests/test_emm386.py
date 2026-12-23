# SPDX-License-Identifier: GPL-3.0-only
"""EMM386.KMD, step 1: the V86 monitor alone. DOS runs in V86 mode, XMS
moves and A20 go through it, it goes again with LOADMOD /U. V86.COM
(tests/progs/v86.asm) says which mode DOS is in."""
import pathlib, re, sys, tempfile, time, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from test_umb import B, config_disk, run
from test_xms import FILEWORK
from vm import VM, XT, keynames

EMM = "MODULE=A:\\XMS.KMD\nMODULE=A:\\EMM386.KMD\n"
TOOLS = [B / "xms.kmd", B / "emm386.kmd", B / "xmstest.com", B / "mem.com", B / "loadmod.com", B / "v86.com"]


def xms_free(mem):
    return int(re.search(r"\n +(\d+)  of it free \(XMS\)", mem)[1])


class Emm386(unittest.TestCase):
    def test_xms(self):
        """Every XMS function answers as without it, A20 too. Only the free
        memory is less by the monitor's block, and a locked block lies
        higher."""
        got = run("ours", EMM + "DOS=HIGH\n", ["a:v86", "a:xmstest"], TOOLS)
        want = run("ours", "MODULE=A:\\XMS.KMD\nDOS=HIGH\n", ["a:v86", "a:xmstest"], TOOLS)
        self.assertEqual(got[0], "V86 mode")
        self.assertEqual(want[0], "real mode")
        got, want = got[1].splitlines(), want[1].splitlines()
        self.assertEqual(len(got), 17, got)
        for w, g in zip(want, got):
            if g.startswith("free "):
                kb = [int(x, 16) for x in g.split()[1:]]
                self.assertEqual([int(x, 16) - 32 for x in w.split()[1:]], kb)
            elif g.startswith("lock "):          # where it is: DX
                g, w = g.split(), w.split()
                self.assertEqual(g[:8] + g[9:], w[:8] + w[9:])
            else:
                self.assertEqual(g, w)

    def test_unload(self):
        """LOADMOD /U: back to real mode, all of XMS free again."""
        got = run("ours", EMM + "DOS=HIGH\n", ["a:mem", "a:loadmod /u emm386", "a:v86", "a:mem"], TOOLS)
        self.assertEqual(got[1], "EMM386 unloaded")
        self.assertEqual(got[2], "real mode")
        self.assertEqual(xms_free(got[3]), xms_free(got[0]) + 32 * 1024)
        self.assertIn("DOS is in the high memory area", got[3])

    def test_files(self):
        """Diskette work in V86 mode: the BIOS's DMA into memory below 1 MB."""
        got = run("ours", EMM, ["a:v86"] + FILEWORK, TOOLS + [B / "xcopy.com", B / "fc.com", B / "chkdsk.com"])
        self.assertEqual(got[0], "V86 mode")
        self.assertEqual(got[6].count("FC: no differences encountered"), 1, got[6])
        self.assertEqual(got[7].count("FC: no differences encountered"), 1, got[7])
        self.assertIn("      4096 bytes in 4 directories\n", got[9])
        self.assertNotIn("lost", got[9])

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
                    vm.wait_for("Booting from", 30)
                    self.assertIn("V86 mode\n", vm.wait_for("A:\\>", 60))

    def test_xt(self):
        """On an 8088: a message, nothing else."""
        with tempfile.TemporaryDirectory() as tmp:
            img = config_disk(tmp, "MODULE=EMM386.KMD\n", "@echo off\nloadmod\necho END\n",
                              ["emm386.kmd", "loadmod.com"])
            with XT(str(img), "720k") as vm:
                screen = vm.wait_for("END\n", 120)
        self.assertIn("CONFIG.SYS line 1: EMM386: needs a 386 or later\nNo modules loaded\n", screen)


if __name__ == "__main__":
    unittest.main()
