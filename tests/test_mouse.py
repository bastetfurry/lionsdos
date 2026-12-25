# SPDX-License-Identifier: GPL-3.0-only
"""MOUSE.KMD and the mouse drivers it loads (docs/MODULES.md), a LionsDOS
extension. MOUSETST.COM (tests/progs/mousetst.asm) makes the calls of
INT 33h; CuteMouse ("make emu" fetches it) answers the same. On the XT the
mouse is a Microsoft one at COM1; in QEMU one with a wheel at the PS/2 port,
and with -serial msmouse a Logitech at COM1."""
import pathlib, re, sys, tempfile, time, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from vm import BOX, BOX_ROMS, EMU, QEMU, VM, XT, XT_BIN, Box86, keynames

B = reference.B
DRIVERS = [B / f"{n}.kmd" for n in ("msmseser", "lgmseser", "msmseps2", "lgmseps2",
                                    "whmseser", "whmseps2")]
KMDS = [B / "mouse.kmd", *DRIVERS]
CTMOUSE = EMU / "ctmouse/ctmouse.exe"


def disk(tmp, files, config=None):
    if config:
        (tmp / "CONFIG.SYS").write_bytes(config.replace("\n", "\r\n").encode())
        files = [*files, tmp / "CONFIG.SYS"]
    return reference.lionsdos(tmp, ["loadmod", "mem", "mousetst", *files])


def command(pc, line, wait=0.5):
    """What a command prints, on either machine"""
    pc.type(keynames("cls\n"))
    pc.type(keynames(line + "\n"))
    pause(pc, wait)
    return body(pc.screen())


def body(screen):
    return "\n".join(l.rstrip() for l in screen.splitlines()[1:] if not re.match(r"A:\\>$", l))


def pause(pc, seconds):
    if not isinstance(pc, VM):
        pc.run(int(seconds * 1000))
    else:
        time.sleep(seconds)


def move(vm, x=0, y=0, **buttons):
    events = [{"type": "rel", "data": {"axis": a, "value": v}} for a, v in (("x", x), ("y", y)) if v]
    events += [{"type": "btn", "data": {"button": b, "down": d}} for b, d in buttons.items()]
    vm.cmd("input-send-event", events=events)
    time.sleep(0.3)


@unittest.skipUnless(XT_BIN.exists(), "needs make emu")
class OnXT(unittest.TestCase):
    def calls(self, files, load, config=None):
        with tempfile.TemporaryDirectory() as tmp:
            with XT(disk(pathlib.Path(tmp), files, config), "720k", vga=True) as xt:
                xt.wait_for("A:\\>")
                if load:
                    command(xt, load, 6)
                return command(xt, "mousetst", 6)

    @unittest.skipUnless(CTMOUSE.exists(), "needs CuteMouse")
    def test_calls(self):
        """Every call answers as CuteMouse does, but for the threshold of
        double speed, which it does not keep."""
        def lines(text):
            return [re.sub(r"^(sensitivity( \w+){3}).*", r"\1", l) for l in text.splitlines()]
        ours = lines(self.calls(KMDS, None, "MODULE=A:\\MOUSE.KMD\n"))
        self.assertGreater(len(ours), 20)
        self.assertEqual(ours, lines(self.calls([CTMOUSE], "ctmouse")))

    def test_drawing(self):
        """In every video mode: the pointer is there, and what was under it
        comes back, at the edges of the screen too."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            with XT(disk(tmp, KMDS), "720k", vga=True) as xt:
                xt.wait_for("A:\\>")
                self.assertIn("MOUSE loaded", command(xt, "loadmod mouse", 6))
                self.assertIn("MSMSESER", command(xt, "loadmod", 2))
                for mode in "1 3 4 6 d e 10 12 13".split():
                    def picture():
                        xt.cmd(f"shot {tmp}/shot.ppm")
                        return (tmp / "shot.ppm").read_bytes()
                    with self.subTest(mode=mode):
                        xt.type(keynames(f"mousetst {mode}\n"))
                        xt.run(4000)
                        shown = [picture()]
                        for x, y in ((90, 90), (-90, 0), (0, -90), (90, 0)):   # to the corners
                            for _ in range(12):
                                xt.cmd(f"mouse {x} {y} 00")
                                xt.run(60)
                            if x > 0:       # (more than the tip to be seen)
                                xt.cmd(f"mouse -4 {-8 if y else 0} 00")
                                xt.run(200)
                            shown.append(picture())
                        xt.type("spc")
                        xt.run(300)
                        hidden = picture()
                        xt.type("spc")
                        xt.run(2500)
                        # never moved, never shown: the same picture
                        xt.type(keynames(f"mousetst {mode}\n"))
                        xt.run(4000)
                        xt.type("spc")
                        xt.run(300)
                        never = picture()
                        xt.type("spc")
                        xt.run(2500)
                        self.blink(mode, never, hidden)
                        self.assertEqual([a == hidden for a in shown], [False] * 5)
                        self.assertEqual(len(set(shown)), 5)

    def blink(self, mode, a, b):
        """The same but for DOS's own cursor, two lines of a character"""
        differ = sum(x != y for x, y in zip(a, b))
        self.assertLessEqual(differ, 2 * 18 * 3 if mode in "13" else 0)

    def test_memory(self):
        """All of it, with its block's header; on a CGA without the EGA's
        part. Unloaded and loaded again."""
        for cga in False, True:
            with tempfile.TemporaryDirectory() as tmp, \
                    XT(disk(pathlib.Path(tmp), KMDS), "720k", vga=not cga, mouse=True) as xt:
                xt.wait_for("A:\\>")
                command(xt, "loadmod mouse", 6)
                size = int(re.search(r"(\d+)  MSMSESER", command(xt, "mem /v", 4))[1])
                self.assertLessEqual(size, 2384 if cga else 2592)
                self.assertIn("MSMSESER unloaded", command(xt, "loadmod /u msmseser", 2))
                command(xt, "loadmod mouse", 6)
                self.assertIn("1E41 6141 1E41 1E41", command(xt, "mousetst", 6))

    def test_none(self):
        with tempfile.TemporaryDirectory() as tmp, \
                XT(disk(pathlib.Path(tmp), KMDS), "720k") as xt:
            xt.wait_for("A:\\>")
            self.assertIn("No mouse found", command(xt, "loadmod mouse", 6))
            self.assertIn("No modules loaded", command(xt, "loadmod", 2))


@unittest.skipUnless(VM is QEMU, "QEMU's mice (86Box's: In86Box)")
class InQEMU(unittest.TestCase):
    def pc(self, files, config=None, extra=()):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        vm = VM(disk(pathlib.Path(tmp.name), files, config), extra=extra)
        self.addCleanup(vm.close)
        vm.wait_for("A:\\>")
        return vm

    def events(self, vm):
        """What the handler of a program got: events and buttons"""
        vm.type(keynames("cls\nmousetst w\n"))
        time.sleep(1)
        move(vm, x=3)
        move(vm, y=-2)
        for button in "left", "right", "middle":
            move(vm, **{button: True})
            move(vm, **{button: False})
        vm.type("spc")
        time.sleep(0.5)
        return [l.split() for l in body(vm.screen()).splitlines() if re.match(r"([0-9A-F]{4} ?){6}$", l)]

    THREE = ["0001 0000", "0001 0000", "0002 0001", "0004 0000", "0008 0002", "0010 0000",
             "0020 0004", "0040 0000"]

    def check(self, vm, want):
        got = self.events(vm)
        self.assertEqual([" ".join(l[:2]) for l in got], want)
        self.assertEqual(got[1][4:], ["0003", "FFFE"])       # as many steps

    def test_ps2(self):
        """A mouse with a wheel at the PS/2 port has three buttons"""
        vm = self.pc(KMDS, "MODULE=A:\\MOUSE.KMD\n")
        self.assertRegex(command(vm, "loadmod"), r"WHMSEPS2")
        self.check(vm, self.THREE)
        self.assertIn("WHMSEPS2 unloaded", command(vm, "loadmod /u whmseps2", 1))
        for name in "lgmseps2", "msmseps2", "whmseps2":
            with self.subTest(name=name):
                command(vm, "loadmod " + name, 2)
                self.check(vm, self.THREE if name != "msmseps2" else self.THREE[:-2])
                self.assertIn("unloaded", command(vm, "loadmod /u " + name, 1))

    def wheel(self, vm):
        """What the calls and a program's handler say of the wheel"""
        vm.type(keynames("cls\nmousetst r\n"))
        time.sleep(1)
        for ways in ("down", "down", "up", "down"), ("up", "up", "up"), ("up",):
            for way in ways:
                move(vm, **{"wheel-" + way: True})
                move(vm, **{"wheel-" + way: False})
            vm.type("spc")
            time.sleep(0.4)
        calls = body(vm.screen()).splitlines()
        vm.type(keynames("cls\nmousetst w\n"))
        time.sleep(1)
        for way in "down", "up":
            move(vm, **{"wheel-" + way: True})
            move(vm, **{"wheel-" + way: False})
        vm.type("spc")
        time.sleep(0.4)
        return calls, [l for l in body(vm.screen()).splitlines() if l.startswith("0080")]

    def test_wheel(self):
        """The wheel's calls"""
        vm = self.pc(KMDS)
        command(vm, "loadmod mouse", 3)
        calls, seen = self.wheel(vm)
        self.assertEqual(calls[0], "wheel 574D 0000 0001 0000")
        self.assertEqual(calls[2], "wheel 0200 0002 0140 0060")
        self.assertEqual([l.split()[1] for l in seen], ["0100", "FF00"])

    def test_serial(self):
        """A Logitech at COM1"""
        vm = self.pc(KMDS, "MODULE=A:\\MOUSE.KMD /1\n", ["-serial", "msmouse"])
        self.assertRegex(command(vm, "loadmod"), r"LGMSESER")
        self.check(vm, self.THREE)
        self.assertIn("LGMSESER unloaded", command(vm, "loadmod /u lgmseser", 1))
        command(vm, "loadmod msmseser", 4)      # finds the port itself
        self.check(vm, self.THREE[:-2])

    def test_messages(self):
        vm = self.pc(KMDS[:1], "MODULE=A:\\MOUSE.KMD\n")
        self.assertIn("The mouse driver is missing", vm.screen())
        self.assertIn("No modules loaded", command(vm, "loadmod"))
        vm = self.pc(KMDS)
        self.assertIn("No mouse found", command(vm, "loadmod mouse /3", 3))
        self.assertIn("MOUSE loaded", command(vm, "loadmod a:\\mouse", 3))
        self.assertIn("A mouse driver is there already", command(vm, "loadmod mouse", 3))
        self.assertRegex(command(vm, "loadmod"), r"^Module.*\nWHMSEPS2[^\n]*$")



@unittest.skipUnless(BOX.exists() and BOX_ROMS.exists(), "needs make 86box and its ROMs")
class In86Box(unittest.TestCase):
    """Other mice, and BIOSes that are not SeaBIOS"""
    XT86 = {"machine": "ibmxt86", "cpu_family": "8088", "cpu_speed": 4772728, "mem_size": 640}
    AT = {"machine": "ibmat", "cpu_family": "286", "cpu_speed": 8000000, "mem_size": 1024}
    MODEL30 = {"machine": "ibmps2_m30_286", "cpu_family": "286", "cpu_speed": 10000000, "mem_size": 1024}
    PENTIUM = {"machine": "p55t2p4", "cpu_family": "pentium_p54c", "cpu_speed": 100000000,
               "cpu_multi": 1.5, "mem_size": 8192}
    MICE = {"ps2": "PS/2 Mouse", "msserial": "Microsoft Serial Mouse", "ltserial": "Logitech Serial Mouse"}
    MOVES = [dict(x=3), dict(y=-2), dict(buttons=1), {}, dict(buttons=2), {}, dict(buttons=4), {},
             dict(wheel=1), dict(wheel=-2)]
    EVENTS = [*InQEMU.THREE, "0080 0100", "0080 FE00"]

    def pc(self, machine, video, mouse, buttons, files=KMDS):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        pc = Box86(disk(pathlib.Path(tmp.name), files), {
            "Machine": {"cpu_multi": 1, **machine}, "Video": {"gfxcard": video},
            "Input devices": {"mouse_type": mouse,
                              "keyboard_type": "keyboard_pc_xt" if machine is self.XT86 else "keyboard_at"},
            self.MICE[mouse]: {"buttons": buttons}})
        self.addCleanup(pc.close)
        for _ in range(60):
            pc.run(2000)
            screen = pc.screen()
            if "A:\\>" in screen:
                return pc
            if re.search("F1|RESUME", screen):  # its settings are lost
                pc.key("f1")
        self.fail(screen)

    def events(self, pc):
        pc.type(keynames("cls\nmousetst w\n"))
        pc.run(4000)
        for m in self.MOVES:
            pc.mouse(**m)
        pc.type("spc")
        pc.run(1500)
        return [l for l in body(pc.screen()).splitlines() if re.match(r"([0-9A-F]{4} ?){6}$", l)]

    def wheel(self, pc):
        pc.type(keynames("cls\nmousetst r\n"))
        pc.run(4000)
        for turns in (1, 1, -1, 1), (-1, -2), (1,):
            for n in turns:
                pc.mouse(wheel=n)
            pc.type("spc")
            pc.run(1000)
        return body(pc.screen()).splitlines()

    def check(self, machine, video, mouse, buttons, driver, want):
        pc = self.pc(machine, video, mouse, buttons)
        self.assertIn("MOUSE loaded", command(pc, "loadmod mouse", 12))
        self.assertIn(driver, command(pc, "loadmod", 6))
        got = self.events(pc)
        self.assertEqual([l[:9] for l in got], want)
        self.assertEqual(got[1][10:], "0140 0060 0003 FFFE")
        return pc

    def test_ps2(self):
        """IBM's BIOS leaves the mouse's answers to the interrupt"""
        pc = self.check(self.MODEL30, "internal", "ps2", 4, "WHMSEPS2", self.EVENTS)
        for name in "whmseps2", "lgmseps2":
            self.assertIn("unloaded", command(pc, "loadmod /u " + name, 4))
            command(pc, "loadmod lgmseps2", 8)
            self.assertEqual([l[:9] for l in self.events(pc)], self.EVENTS[:6])  # (its mouse has two)

    def test_wheel(self):
        """The wheel's calls, as CuteMouse has them"""
        if not CTMOUSE.exists():
            self.skipTest("needs CuteMouse")
        pc = self.check(self.PENTIUM, "vga", "ps2", 4, "WHMSEPS2", self.EVENTS)
        ours = self.wheel(pc)
        self.assertEqual(ours[2], "wheel 0200 0002 0140 0060")
        pc = self.pc(self.PENTIUM, "vga", "ps2", 4, [CTMOUSE])
        self.assertIn("wheel present", command(pc, "ctmouse /o", 8))
        self.assertEqual(ours, self.wheel(pc))

    def test_serial_wheel(self):
        self.check(self.XT86, "cga", "msserial", 4, "WHMSESER", self.EVENTS)

    def test_logitech(self):
        """Its middle button is up at once, not with the next movement"""
        self.check(self.AT, "cga", "ltserial", 3, "LGMSESER", self.EVENTS[:8])


if __name__ == "__main__":
    unittest.main()
