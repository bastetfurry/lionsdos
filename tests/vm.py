# SPDX-License-Identifier: GPL-3.0-only
"""Headless PCs that are driven by keyboard and read through text video RAM.

VM is QEMU: fast, but a modern PC. XT is MartyPC: a cycle-accurate 4.77 MHz
8088. Box86 is 86Box: many a PC of its time, with its own BIOS, and other
mice than QEMU's. Nothing inside the guest has to cooperate, so a reference DOS can be
driven the same way as LionsDOS. Image files are only modified if asked for.
"""
import json, os, pathlib, socket, subprocess, tempfile, time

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
           "comma dot slash"), (0x38, "alt spc"), (0x01, "esc"), (0x3B, "f1 f2 f3 f4 f5 f6 f7 f8 f9 f10"))
    for code, name in enumerate(names.split(), codes)}

class Box86:
    """86Box without a window, driven over its automation socket ("make 86box",
    ROMs from where 86Box has them or $ROMS86; see tests/86box). Time is emulated
    time, as with XT."""
    def __init__(self, image, config, drive="35_2hd"):
        """config: sections of an 86box.cfg, {"Machine": {"machine": ...}, ...}"""
        self.tmp = tempfile.TemporaryDirectory()
        self.ms = 0
        dir = pathlib.Path(self.tmp.name)
        disk = dir / "a.img"
        disk.write_bytes(pathlib.Path(image).read_bytes())
        config = {"General": {"time_sync": "disabled", "sound_muted": 1},
                  "Floppy and CD-ROM drives": {"fdd_01_type": drive, "fdd_01_fn": disk}, **config}
        (dir / "86box.cfg").write_text("".join(
            f"[{name}]\n" + "".join(f"{k} = {v}\n" for k, v in keys.items()) + "\n"
            for name, keys in config.items()))
        self.log = open(dir / "log", "w")
        self.proc = subprocess.Popen(
            [BOX, "--vmpath", dir, "--rompath", BOX_ROMS, "--global", dir / "global.cfg", "--noconfirm",
             "--automation", f"unix:{dir}/sock", "--automation-hold", "--automation-seed", "1"],
            env={**os.environ, "QT_QPA_PLATFORM": "offscreen", "SDL_AUDIODRIVER": "dummy",
                 "ALSOFT_DRIVERS": "null", "HOME": self.tmp.name},
            stdout=self.log, stderr=subprocess.STDOUT)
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
            raise RuntimeError(f"{line}: {reply['error']}")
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
        for f in self.io, self.sock, self.log:
            if f:
                f.close()
        self.tmp.cleanup()

    def __enter__(self): return self
    def __exit__(self, *_): self.close()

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
