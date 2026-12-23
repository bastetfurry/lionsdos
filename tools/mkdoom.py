#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""The second live demo: Doom 1.9 shareware, a DOS/4GW program, on LionsDOS
with XMS.KMD and DOS=HIGH, on a 32-bit PC emulated by v86 (16 MB, VGA,
Sound Blaster 16, PS/2 mouse, a 32 MB hard disk).

    tools/mkdoom.py -o build/demo/doom

Writes a folder for a web server: the page, v86, its BIOSes and the hard
disk. Run "make doom", which fetches v86 and doom19s.zip and checks them.
Doom's installer is a PKZIP archive behind a program that unpacks it; the
files are taken from it here as the installer would put them in C:\\DOOM.
"""
import argparse, gzip, hashlib, html, io, os, pathlib, shutil, sys, tempfile, zipfile
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import mkdist
from mkimage import build

ROOT = pathlib.Path(__file__).resolve().parent.parent
B = ROOT / "build"
V86 = ROOT / ".emu/v86"
DOOM = ROOT / ".emu/doom19s.zip"
MOUSE = ROOT / ".emu/ctmouse/ctmouse.exe"

CONFIG = """MODULE=C:\\DOS\\XMS.KMD
DOS=HIGH
FILES=30
BUFFERS=20
"""

AUTOEXEC = r"""@ECHO OFF
PROMPT $P$G
PATH C:\DOS
C:\CTMOUSE.EXE >NUL
CD \DOOM
CLS
VER
ECHO.
ECHO This is LionsDOS on an emulated 32-bit PC with 16 MB and a Sound Blaster:
ECHO the extended memory comes from XMS.KMD, and DOS is in the HMA (MEM shows it).
ECHO.
ECHO Doom 1.9, the shareware episode by id Software, is a 32-bit program that runs
ECHO with DOS/4GW, a DOS extender. To play, type
ECHO.
ECHO   DOOM
ECHO.
ECHO and press Enter. Arrows move, Ctrl fires, Space opens doors, Esc is the menu.
ECHO A click on the screen gives Doom the mouse.
ECHO.
"""

# Doom keeps its settings here; what is not set keeps Doom's own value.
# Sound effects on the Sound Blaster; v86 has no FM synthesis for music.
DEFAULT_CFG = """mouse_sensitivity 5
sfx_volume 8
music_volume 0
show_messages 1
snd_channels 3
snd_musicdevice 0
snd_sfxdevice 3
snd_sbport 544
snd_sbirq 5
snd_sbdma 1
snd_mport -1
screenblocks 10
detaillevel 0
usemouse 1
"""


def text(s):
    return s.replace("\r\n", "\n").replace("\n", "\r\n").encode("cp437")


def disk(tmp):
    """The hard disk: LionsDOS, its tools, Doom; the same bytes each time"""
    missing = [f for f in mkdist.FILES if not (B / f).exists()]
    if missing:
        sys.exit("missing, run make doom: " + ", ".join(missing))
    files = [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM")]
    for name, data in ("CONFIG.SYS", CONFIG), ("AUTOEXEC.BAT", AUTOEXEC), ("DOOM/DEFAULT.CFG", DEFAULT_CFG):
        path = tmp / name.replace("/", "_")
        path.write_bytes(text(data))
        files.append((path, name))
    files.append((MOUSE, "CTMOUSE.EXE"))
    for f in mkdist.FILES + mkdist.TOOLS:
        if f not in ("lionsdos.sys", "command.com") and (B / f).exists():
            files.append((B / f, "DOS/" + f.upper()))
    files.append((tmp / "COPYING.TXT", "DOS/COPYING.TXT"))
    (tmp / "COPYING.TXT").write_bytes(mkdist.dos_text((ROOT / "LICENSE").read_text()))
    # DOOMS_19.1 and .2 together are DOOMS_19.EXE, a program with a ZIP behind it
    with zipfile.ZipFile(DOOM) as outer:
        parts = b"".join(outer.read(n) for n in ("DOOMS_19.1", "DOOMS_19.2"))
    with zipfile.ZipFile(io.BytesIO(parts)) as inner:
        for info in inner.infolist():
            path = tmp / ("doom_" + info.filename)
            path.write_bytes(inner.read(info))
            files.append((path, "DOOM/" + info.filename))
    digest = hashlib.sha256()
    for path, name in files:
        digest.update(name.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    os.environ["SOURCE_DATE_EPOCH"] = "662688000"           # 1991-01-01
    build(tmp / "c.img", "hd", B / "boot.bin", B / "mbr.bin", files,
          serial=int.from_bytes(digest.digest()[:4]))
    return (tmp / "c.img").read_bytes()


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-o", "--out", type=pathlib.Path, required=True)
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        image = disk(pathlib.Path(tmp))
    (a.out / "c.img.gz").write_bytes(gzip.compress(image, 9, mtime=0))
    for f in "libv86.js", "v86.wasm", "seabios.bin", "vgabios.bin":
        shutil.copy(V86 / f, a.out / f)
    page = (ROOT / "web/doom.html").read_text()
    page = page.replace("{{V86LICENSE}}", html.escape((V86 / "LICENSE").read_text().strip()))
    page = page.replace("{{DISKID}}", hashlib.sha256(image).hexdigest()[:16])
    (a.out / "index.html").write_text(page)
    size = sum(f.stat().st_size for f in a.out.iterdir())
    print(f"{a.out}: {size // 1024} KB")
