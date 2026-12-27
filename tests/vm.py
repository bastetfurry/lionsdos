# SPDX-License-Identifier: GPL-3.0-only
"""Headless PCs that are driven by keyboard and read through text video RAM.

VM is QEMU: fast, but a modern PC. XT is MartyPC: a cycle-accurate 4.77 MHz
8088. Box86 is 86Box: many a PC of its time, with its own BIOS, and other
mice than QEMU's. Nothing inside the guest has to cooperate, so a reference DOS can be
driven the same way as LionsDOS. Image files are only modified if asked for.

With PC=86box in the environment VM is 86Box, too (make test PC=86box).
"""
import json, os, pathlib, re, shutil, socket, struct, subprocess, tempfile, threading, time

EMU = pathlib.Path(__file__).resolve().parent.parent / ".emu"
XT_BIN = EMU / "target/release/xt"
KEYNAMES = {" ": "spc", "\n": "ret", ".": "dot", ",": "comma", "/": "slash", "-": "minus",
            "=": "equal", ";": "semicolon", "\\": "backslash", "'": "apostrophe",
            "[": "bracket_left", "]": "bracket_right", "`": "grave_accent"}
SHIFTED = dict(zip('!@#$%^&*()_+:"<>?|{}~', "1234567890-=;',./\\[]`"))

def keynames(text):
    """Keys to press for a text, as type() wants them (US keyboard)."""
    out = []
    for c in text:
        shift = c.isupper() or c in SHIFTED
        c = SHIFTED.get(c, c.lower())
        if c == "\x1a":
            c = "ctrl+z"
        out.append(("shift+" if shift else "") + KEYNAMES.get(c, c))
    return " ".join(out)

XT_BIOS = EMU / "martypc/install/media/roms/GLaBIOS/GLABIOS_0.2.6_8X.ROM"
VGA_BIOS = EMU / "martypc/install/media/roms/VGA/BOCHS-VGABIOS.bin"
XT_IDE = EMU / "martypc/install/media/roms/XUB/ide_xtl.bin"

def vram_text(data):
    text = data[::2].replace(b"\0", b" ").decode("cp437")
    return "\n".join(text[i:i + 80].rstrip() for i in range(0, 2000, 80)).strip()

class XT:
    """Time is emulated time, so timeouts do not depend on the host's speed."""
    def __init__(self, image, drive, vga=False, ram=None, ems=None, mouse=None):
        """ram: a memory card above 640 KB, "D0000-EFFFF". ems: a Lo-tech 2 MB
        EMS board, its port and page frame, "260,E000". mouse: a Microsoft one at
        COM1; without VGA there is none unless asked for."""
        env = {**os.environ, **({"XT_RAM": ram} if ram else {}), **({"XT_EMS": ems} if ems else {}),
               **({"XT_MOUSE": "1"} if mouse else {})}
        self.proc = subprocess.Popen([XT_BIN, XT_BIOS, image, drive, *([VGA_BIOS] if vga else [])], text=True,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        self.ms = 0

    def cmd(self, line):
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        reply = self.proc.stdout.readline().strip()
        if not reply:
            raise RuntimeError(f"XT emulator died on {line!r}")
        return reply

    def run(self, ms):
        self.cmd(f"run {ms}")
        self.ms += ms

    def screen(self):
        return vram_text(bytes.fromhex(self.cmd("peek b8000 fa0")))

    def wait_for(self, text, timeout=90):
        end = self.ms + timeout * 1000
        while text not in (screen := self.screen()):
            if self.ms > end:
                raise AssertionError(f"no {text!r} on screen:\n{screen}")
            self.run(100)
        return screen

    def save(self, path):
        """The diskette as it is now, to path, as a raw image."""
        self.cmd(f"save {path}")

    def key(self, *names):
        self.cmd("key " + " ".join(names))

    def type(self, names):
        for name in names.split():
            self.key(*name.split("+"))
            self.run(100)

    def close(self):
        self.proc.kill()
        self.proc.communicate()

    def __enter__(self): return self
    def __exit__(self, *_): self.close()

BOX = EMU / "86box/build/src/86Box"
BOX_ROMS = pathlib.Path(os.environ.get("ROMS86", pathlib.Path.home() / ".local/share/86Box/roms"))
SET1 = {name: code for codes, names in (
    (0x02, "1 2 3 4 5 6 7 8 9 0 minus equal backspace tab q w e r t y u i o p bracket_left bracket_right "
           "ret ctrl a s d f g h j k l semicolon apostrophe grave_accent shift backslash z x c v b n m "
           "comma dot slash"), (0x38, "alt spc"), (0x01, "esc"), (0x3B, "f1 f2 f3 f4 f5 f6 f7 f8 f9 f10"), (0x57, "f11 f12"),
    (0x1D, "ctrl"), (0x147, "home up pgup"), (0x14B, "left"), (0x14D, "right"),
    (0x14F, "end down pgdn insert delete"), (0x56, "less"), (0x138, "alt_r"), (0x11D, "ctrl_r"),
    (0x36, "shift_r kp_multiply"), (0x3A, "caps_lock"), (0x45, "num_lock scroll_lock kp_7 kp_8 kp_9 "
     "kp_subtract kp_4 kp_5 kp_6 kp_add kp_1 kp_2 kp_3 kp_0 kp_decimal"), (0x11C, "kp_enter"),
    (0x135, "kp_divide"), (0x137, "print"),
    (0x146, "pause"))                   # (with Ctrl: Break)
    for code, name in enumerate(names.split(), codes)}

class Box86:
    """86Box without a window, driven over its automation socket ("make 86box",
    ROMs from where 86Box has them or $ROMS86; see tests/86box). Time is emulated
    time, as with XT."""
    def __init__(self, image, config, drive="35_2hd", cmos=None, env=None):
        """config: sections of an 86box.cfg, {"Machine": {"machine": ...}, ...};
        cmos: the machine's settings, bytes; env: more of the environment"""
        self.tmp = tempfile.TemporaryDirectory()
        self.ms = 0
        dir = pathlib.Path(self.tmp.name)
        drives = {"fdd_01_type": drive}
        if image:
            shutil.copyfile(image, dir / "a.img")
            drives["fdd_01_fn"] = dir / "a.img"
        config = {"General": {"sound_muted": 1},     # (time_sync: in "Machine")
                  "Floppy and CD-ROM drives": drives, **config}
        if cmos:
            (dir / "nvr").mkdir()
            (dir / "nvr" / (config["Machine"]["machine"] + ".nvr")).write_bytes(cmos)
        (dir / "86box.cfg").write_text("".join(
            f"[{name}]\n" + "".join(f"{k} = {v}\n" for k, v in keys.items()) + "\n"
            for name, keys in config.items()))
        self.output = open(dir / "log", "w")
        self.proc = subprocess.Popen(
            ["setpriv", "--pdeathsig", "KILL", BOX, "--vmpath", dir, "--rompath", BOX_ROMS,
             "--global", dir / "global.cfg", "--noconfirm", "--automation", f"unix:{dir}/sock", "--automation-hold", "--automation-seed", "1"],
            env={**os.environ, "QT_QPA_PLATFORM": "offscreen", "SDL_AUDIODRIVER": "dummy",
                 "ALSOFT_DRIVERS": "null", "HOME": self.tmp.name, **(env or {})},
            stdout=self.output, stderr=subprocess.STDOUT)
        self.sock = socket.socket(socket.AF_UNIX)
        self.io = None
        try:
            for _ in range(200):
                try:
                    self.sock.connect(f"{dir}/sock")
                    break
                except OSError:
                    if self.proc.poll() is not None:
                        break
                    time.sleep(0.05)
            else:
                raise RuntimeError("86Box did not start")
            self.sock.settimeout(120)
            self.io = self.sock.makefile("rw")
            self.cmd("ff on")
        except BaseException:
            print((dir / "log").read_text(errors="replace")[-2000:])
            self.close()
            raise

    def cmd(self, line):
        self.io.write(line + "\n")
        self.io.flush()
        reply = json.loads(self.io.readline())
        if not reply["ok"]:
            raise RuntimeError(f"{line[:80]}: {reply['error']}")
        return reply

    def run(self, ms):
        self.cmd(f"step {ms}")
        self.ms += ms

    def screen(self):
        try:
            rows = self.cmd("text")["chars"]
        except RuntimeError:                    # a graphics mode
            return ""
        return "\n".join(bytes.fromhex(r).replace(b"\0", b" ").decode("cp437").rstrip() for r in rows).strip()

    wait_for = XT.wait_for

    def key(self, *names):
        codes = [str(SET1[n]) for n in names]
        self.cmd("key down " + " ".join(codes))
        self.run(30)
        self.cmd("key up " + " ".join(reversed(codes)))

    def type(self, names):
        for name in names.split():
            self.key(*name.split("+"))
            self.run(60)

    def mouse(self, x=0, y=0, buttons=0, wheel=0):
        """Buttons: 1 left, 2 right, 4 middle. wheel: notches, down is more"""
        self.cmd(f"mouse {x} {y} {buttons} {-120 * wheel}")
        self.run(150)

    def shot(self, path):
        self.cmd(f"screenshot {path}")

    def close(self):
        self.proc.kill()
        self.proc.wait()
        for f in self.io, self.sock, self.output:
            if f:
                f.close()
        self.tmp.cleanup()

    def __enter__(self): return self
    def __exit__(self, *_): self.close()

# The standard settings of two boards' BIOSes, taken from the BIOSes themselves
CMOS = {"486sp3g": "08ff54ff00ff07251226" "26027f80800040a500020f8002001c000080" "ffff" + "00" * 16 +
                   "0412001c20ff7bed0009ff027003f187e818" "fffffeff00ffffc103ffff506a506b5060ffff50"
                   "f9fffffffff80000fbfb00ffffff180effffff" + "00" * 18 + "f000f0ffffffff",
        "p55t2p4": "54ff53ff00ff07251226" "26027f80000040e100000f8002001c2f2f30" "ffff" + "00" * 16 +
                   "045a001c20ffffffffffffffff0ff19bf819" "88fbfdfc8888fffe7e2a2cb1ffffffff90640000"
                   "fadeffff00002000c0c0fffffffffe74ffffff2f00000000000000002f0000000000000000ff15b3ffffffff"}
on_box = threading.local()              # .box: the 86Box this thread's test drives

class BoxVM(Box86):
    """86Box in VM's place, with the arguments and calls of QEMU that the
    tests use. A 486/33 from a diskette, a Pentium 100 with hard disks or CDs.
    The diskettes turn without delay, but with FLOPPY=real in the environment.
    The test's own clock is the PC's: time.sleep() lets it run."""
    # image size in KB: 86Box's drive, the CMOS's number for it
    DRIVES = {160: ("525_2hd", 2), 180: ("525_2hd", 2), 320: ("525_2hd", 2), 360: ("525_2hd", 2),
              1200: ("525_2hd", 2)}

    def __init__(self, image, hd=False, keep=False, b=None, disks=(), extra=()):
        self.files = tempfile.TemporaryDirectory()
        files = pathlib.Path(self.files.name)
        self.keep, self.line, self.debug = keep or bool(disks), None, b""
        args = list(zip(extra[::2], extra[1::2]))
        memory = next((int(v) * 1024 for k, v in args if k == "-m"), 4096)
        ide, cds, readonly, devices, lines, ports = {}, {}, "", {}, {}, {}
        scsi = []                               # hard disks on an Adaptec AHA-1542CF
        for i, d in enumerate(disks):
            ide[i] = d
        mouse, buttons = "ps2", ("PS/2 Mouse", 4)
        net, env, sync = {}, {}, "local"
        n = {"-serial": 0, "-parallel": 0}
        for name, value in args:
            if name == "-drive":
                o = dict(x.split("=", 1) for x in value.replace(",,", "\0").split(","))
                o["file"] = o["file"].replace("\0", ",")
                if o["if"] == "scsi":
                    scsi.append(o["file"])
                    self.keep = True
                elif o["if"] == "floppy":
                    b, readonly = o["file"], "wp://"
                else:
                    (cds if o.get("media") == "cdrom" else ide)[int(o["index"])] = o["file"]
                    self.keep = True
            elif name in n:
                n[name] += 1
                port = {"-serial": "serial", "-parallel": "lpt"}[name] + str(n[name])
                ports[port + "_enabled"] = 1
                if value.startswith("file:"):
                    ports[port + "_device"] = "file"
                    kind = "COM" if name == "-serial" else "LPT"
                    devices[f"File ({kind}) #{n[name]}"] = {"path": value[5:], "flush": 1,
                                                                  "input_path": "/dev/null"}
                    pathlib.Path(value[5:]).touch()
                elif value == "msmouse":
                    mouse, buttons = "ltserial", ("Logitech Serial Mouse", 3)
                else:                           # unix:path,server=on
                    ports[port + "_device"] = "automation"
                    self.line = value[5:].split(",")[0]
            elif (name, value) == ("-device", "sb16"):
                devices["Sound"] = {"sndcard": "sb16"}
            elif name == "-netdev":             # user,id=n[,hostfwd=tcp:127.0.0.1:x-:y][,loss=%]
                for o in value.split(",")[1:]:
                    k, v = o.split("=", 1)
                    if k == "hostfwd":
                        proto, _, fwds = v.split(":", 2)
                        outer, inner = fwds.split("-:")
                        fwd = devices.setdefault("SLiRP Port Forwarding #1", {})
                        n_fwd = len(fwd) // 3
                        fwd |= {f"{n_fwd}_protocol": proto, f"{n_fwd}_external": outer,
                                f"{n_fwd}_internal": inner}
                    elif k == "loss":           # (ours: tests/86box/network.patch)
                        env["NET_LOSS"] = v
            elif name == "-device" and value.startswith("ne2k_isa"):
                o = dict(x.split("=", 1) for x in value.split(",")[1:])
                net = {"net_01_card": "novell_ne2k", "net_01_net_type": "slirp"}
                devices["Novell NE2000 #1"] = {"base": f"{int(o['iobase'], 16):04X}",
                                               "irq": o["irq"], "mac": "12:34:56"}
            elif name == "-object" and value.startswith("filter-dump"):
                pass
            elif (name, value) == ("-rtc", "clock=vm"):    # its own clock, kept
                sync = "disabled"
            elif name != "-m":
                raise NotImplementedError(f"{name} on 86Box")

        def floppy(path):
            """86Box writes to its file: a copy unless kept"""
            if keep:
                return str(path)
            copy = files / f"{len(list(files.iterdir()))}.img"
            shutil.copyfile(path, copy)
            return str(copy)
        self.floppy = floppy
        drives, bits = {}, 0
        for i, path in enumerate([None if hd else image, b]):
            if path or i == 0:
                kind, number = self.DRIVES.get(os.path.getsize(path) // 1024 if path else 0, ("35_2hd", 4))
                drives |= {f"fdd_0{i + 1}_type": kind,
                           f"fdd_0{i + 1}_turbo": int(os.environ.get("FLOPPY") != "real")}
                bits |= number << (4 - 4 * i)
                if path:
                    drives[f"fdd_0{i + 1}_fn"] = (readonly if i else "") + floppy(path)
            else:
                drives["fdd_02_type"] = "none"
        if hd:
            ide[0] = image if keep else floppy(image)
        hard = {}
        for i, (channel, path) in enumerate(sorted(ide.items()), 1):
            cylinders = os.path.getsize(path) // (16 * 63 * 512)
            hard |= {f"hdd_0{i}_parameters": f"63, 16, {cylinders}, 0, ide", f"hdd_0{i}_fn": path,
                     f"hdd_0{i}_ide_channel": f"{channel // 2}:{channel % 2}",
                     f"hdd_0{i}_speed": "ramdisk"}
        for i, path in enumerate(scsi, len(hard) // 4 + 1):
            hard |= {f"hdd_0{i}_parameters": f"32, 64, {os.path.getsize(path) // (64 * 32 * 512)}, 0, scsi",
                     f"hdd_0{i}_fn": path, f"hdd_0{i}_scsi_location": f"0:{i - 1}", f"hdd_0{i}_speed": "ramdisk"}
            devices["Storage controllers"] = {"scsicard_1": "aha154xcf"}
            devices["Adaptec AHA-154xCF"] = {"bios_addr": "D8000"}
        for i, (channel, path) in enumerate(sorted(cds.items()), 1):
            drives |= {f"cdrom_0{i}_parameters": "0, atapi", f"cdrom_0{i}_image_path": path,
                       f"cdrom_0{i}_ide_channel": f"{channel // 2}:{channel % 2}"}
        board = "p55t2p4" if ide or cds or scsi else "486sp3g"
        cpu = ("pentium_p54c", 100000000, 1.5) if ide or cds or scsi else ("i486dx", 33333333, 1)
        cmos = bytearray(bytes.fromhex(CMOS[board]))
        cmos[0x10] = bits
        if board == "p55t2p4":
            if not hd:
                cmos[0x3C] &= ~3                # start from A:, then C:
            for channel, path in ide.items():   # no translation (NORMAL, not AUTO)
                if os.path.getsize(path) <= 1024 * 16 * 63 * 512:   # where QEMU's has none
                    cmos[0x79] &= ~(0x30, 0xC0, 0x03, 0x0C)[channel]
            cmos[0x7A:0x7C] = (0x15B3 - 0xFF + cmos[0x79]).to_bytes(2, "big")
        cmos[0x14] = cmos[0x14] & 0x3F | (0x40 if bits & 15 else 0)
        cmos[0x2E:0x30] = sum(cmos[0x10:0x2E]).to_bytes(2, "big")
        # (Box86 copies the diskette it starts from; ours are set up already)
        super().__init__(None, {
            "Machine": {"machine": board, "cpu_family": cpu[0], "cpu_speed": cpu[1], "cpu_multi": cpu[2],
                        "mem_size": memory, "time_sync": sync},
            "Video": {"gfxcard": "vga"},
            "Input devices": {"mouse_type": mouse, "keyboard_type": "keyboard_at"},
            buttons[0]: {"buttons": buttons[1]}, "Floppy and CD-ROM drives": drives,
            "Hard disks": hard, "Ports (COM & LPT)": ports, "Network": net, **devices},
            cmos=bytes(cmos), env={"NET_LOSS": "0", **env})   # (forwards on 127.0.0.1)
        if self.line:
            self.server = socket.socket(socket.AF_UNIX)
            self.server.bind(self.line)
            self.server.listen()
            self.server.setblocking(False)
            self.line, self.sent = None, 0
        else:
            self.server = None
        on_box.box = self
        # Not the test's time: the BIOS, until it has read a boot sector
        self.box("wait mem 60000 0x7dfe 55aa")
        for row in range(25):                   # and what it wrote ("Extended")
            self.box(f"memw {0xB8000 + 160 * row} " + "2007" * 80)
        self.box("memw 0x450 0000")

    box = Box86.cmd

    def run(self, ms):
        super().run(ms)
        if self.server:
            self.pump()

    def pump(self):
        """The serial line, between its socket and the PC"""
        if not self.line:
            try:
                self.line = self.server.accept()[0]
                self.line.setblocking(False)
            except BlockingIOError:
                return
        got = self.box(f"serial read 1 {self.sent}")
        self.sent = got["next"]
        try:
            if got["data"]:
                self.line.sendall(bytes.fromhex(got["data"]))
            data = self.line.recv(4096)
            if data:
                self.box("serial write 1 " + data.hex())
        except (BlockingIOError, BrokenPipeError, ConnectionResetError):
            pass

    def cmd(self, name, **args):
        """QEMU's commands, those in use here"""
        if " " in name or name == "status":     # Box86's own
            return self.box(name)
        drive = int(args.get("device", "floppy0")[-1])
        if name == "eject":
            self.box(f"fdd eject {drive}")
        elif name == "blockdev-change-medium":
            ro = "wp://" if args.get("read-only-mode") == "read-only" else ""
            self.box(f"fdd load {drive} {ro}{self.floppy(args['filename'])}")
        elif name == "input-send-event":
            x = y = wheel = 0
            for e in args["events"]:
                d = e["data"]
                if e["type"] == "rel":
                    x, y = (d["value"], y) if d["axis"] == "x" else (x, d["value"])
                elif d["button"].startswith("wheel"):
                    wheel += d["down"] and {"wheel-down": 1, "wheel-up": -1}[d["button"]]
                else:
                    bit = {"left": 1, "right": 2, "middle": 4}[d["button"]]
                    self.buttons = getattr(self, "buttons", 0) & ~bit | (bit if d["down"] else 0)
            self.mouse(x, y, getattr(self, "buttons", 0), wheel)
        elif name == "system_reset":
            self.box("reset hard")
        elif name == "quit":
            on_box.box = None
            self.io.write("quit\n")
            self.io.flush()
            self.proc.wait(30)
        else:
            raise NotImplementedError(f"{name} on 86Box")

    def screen(self):
        mono = self.box("memr 0x449 1")["data"] == "07"
        return vram_text(bytes.fromhex(self.box(f"memr {0xB0000 if mono else 0xB8000} 4000")["data"]))

    def busy(self):
        """A diskette is read or written, or was within half a second: the
        BIOS sets its motor's countdown (40:40h) to 37 ticks after each time"""
        motors, count = bytes.fromhex(self.box("memr 0x43f 2")["data"])
        return bool(motors & 15) and count > 37 - 10

    def log(self):
        while True:
            got = self.box(f"debugport {len(self.debug)}")
            self.debug += bytes.fromhex(got["data"])
            if not got["data"]:
                return self.debug.decode("cp437")

    def wait_for(self, text, timeout=20):
        screen = QEMU.wait_for(self, text, timeout)
        self.run(50)                            # not in the middle of a line
        return later if text in (later := self.screen()) else screen

    def wait_log(self, text, timeout=30):
        return QEMU.wait_log(self, text, timeout)

    def type(self, names):
        for name in names.split():
            for _ in range(300):                # a diskette is slow: no more
                head, tail = struct.unpack("<HH", bytes.fromhex(self.box("memr 0x41a 4")["data"]))
                if (tail - head) % 32 < 24:     # than the BIOS's buffer takes
                    break
                self.run(100)
            self.key(*name.split("+"))
            self.run(90)

    def close(self):
        if getattr(on_box, "box", None) is self:
            on_box.box = None
        if self.keep and self.proc.poll() is None and getattr(self, "io", None):
            try:                                # what it still has to write
                self.cmd("quit")
            except (OSError, subprocess.TimeoutExpired):
                pass
        for f in self.line, getattr(self, "server", None):
            if hasattr(f, "close"):
                f.close()
        super().close()
        self.files.cleanup()

def box_time():
    """time.sleep() and time.monotonic() on the emulated clock, for a thread
    that drives an 86Box: however busy the host is, a second is a second. For
    time.monotonic() it is three, as the timeouts are for QEMU's fast disks."""
    sleep, monotonic = time.sleep, time.monotonic
    def box():
        b = getattr(on_box, "box", None)
        return b if b and b.proc.poll() is None else None
    time.sleep = lambda s: box().run(max(1, round(s * 1000))) if box() else sleep(s)
    time.monotonic = lambda: box().ms / 3000 if box() else monotonic()

class VM:
    def __init__(self, image, hd=False, keep=False, b=None, disks=(), extra=()):
        """disks: hard disks next to a floppy to start from, always kept.
        extra: more arguments for QEMU, such as "-serial", "file:..."."""
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        name = str(image).replace(",", ",,")
        self.proc = subprocess.Popen(
            ["qemu-system-i386", "-display", "none", "-m", "4", "-net", "none",
             "-boot", "c" if hd else "a",
             "-drive", f"file={name},format=raw,snapshot={'off' if keep else 'on'},if={'ide' if hd else 'floppy'}",
             *(["-drive", f"file={str(b).replace(',', ',,')},format=raw,if=floppy,index=1,"
                f"snapshot={'off' if keep else 'on'}"] if b else []),
             *[arg for i, d in enumerate(disks) for arg in (
                 "-drive", f"file={str(d).replace(',', ',,')},format=raw,if=ide,index={i}")],
             "-debugcon", f"file:{self.dir}/log", *extra,
             "-qmp", f"unix:{self.dir}/qmp,server=on,wait=off"])
        try:
            self.sock = socket.socket(socket.AF_UNIX)
            for _ in range(100):
                try:
                    self.sock.connect(f"{self.dir}/qmp")
                    break
                except OSError:
                    time.sleep(0.05)
            else:
                raise RuntimeError("QEMU did not start")
            self.sock.settimeout(10)
            self.io = self.sock.makefile("rw")
            self.io.readline()
            self.cmd("qmp_capabilities")
        except BaseException:
            self.close()
            raise

    def cmd(self, name, **args):
        self.io.write(json.dumps({"execute": name, "arguments": args}) + "\n")
        self.io.flush()
        while True:
            reply = json.loads(self.io.readline())
            if "error" in reply:
                raise RuntimeError(reply["error"])
            if "return" in reply:
                return reply["return"]

    def busy(self):
        """Is it at work, though the screen stands still? (Only 86Box takes long)"""
        return False

    def screen(self):
        path = self.dir / "vram"
        self.cmd("pmemsave", val=0xB8000, size=4000, filename=str(path))
        return vram_text(path.read_bytes())

    def wait_for(self, text, timeout=20):
        end = time.monotonic() + timeout
        while text not in (screen := self.screen()):
            if time.monotonic() > end:
                raise AssertionError(f"no {text!r} on screen:\n{screen}")
            time.sleep(0.1)
        return screen

    def log(self):
        """What the guest has written to the debug port, E9h."""
        path = self.dir / "log"
        return path.read_bytes().decode("cp437") if path.exists() else ""

    def wait_log(self, text, timeout=30):
        end = time.monotonic() + timeout
        while text not in (log := self.log()):
            if time.monotonic() > end:
                raise AssertionError(f"no {text!r} in log:\n{log}\nscreen:\n{self.screen()}")
            time.sleep(0.05)
        return log

    def type(self, names):
        for name in names.split():
            self.key(*name.split("+"))
            time.sleep(0.15)

    def key(self, *names):
        self.cmd("send-key", keys=[{"type": "qcode", "data": n} for n in names])

    def close(self):
        for f in getattr(self, "io", None), getattr(self, "sock", None):
            if f:
                f.close()
        self.proc.kill()
        self.proc.wait()
        self.tmp.cleanup()

    def __enter__(self): return self
    def __exit__(self, *_): self.close()

QEMU = VM
MORE = 0            # KB of upper memory that the VGA BIOS leaves beyond QEMU's
if os.environ.get("PC") == "86box":
    VM, MORE = BoxVM, 16
    box_time()
