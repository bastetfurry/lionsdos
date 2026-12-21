#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Distribution disks: LionsDOS on 360 KB, 720 KB, 1.2 MB and 1.44 MB diskettes.

Each disk holds everything and starts by itself. Run "make" first.
"""
import argparse, pathlib, subprocess, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt

B = ROOT / "build"
FORMATS = {"360": "360k 5.25in DD", "1200": "1200k 5.25in HD",
           "720": "720k 3.5in DD", "1440": "1440k 3.5in HD"}
FILES = ["lionsdos.sys", "command.com", "ansi.sys", "mem.com",
         "fdisk.com", "format.com", "sys.com", "chkdsk.com", "edit.com",
         "attrib.com", "label.com", "more.com", "find.com", "sort.com", "tree.com",
         "comp.com", "fc.com", "xcopy.com", "replace.com",
         "diskcopy.com", "diskcomp.com", "subst.com", "join.com", "assign.com", "append.com", "mode.com", "loadfix.com", "doskey.com", "print.com", "debug.com", "exe2bin.com", "keyb.com", "keyboard.sys",
         "less.com",       # LESS: on the extra tools disk, once there are several
         "xms.kmd", "loadmod.com", "setup.com"]
SOURCE = "https://github.com/bastetfurry/lionsdos"

README = """LionsDOS {version} (build {build})

A DOS for the PC, from the 8088 on, written from scratch. Free software
under the GNU General Public License, version 3: see COPYING.TXT.{source}

On this disk
  LIONSDOS.SYS  the system          COMMAND.COM  the shell
  ANSI.SYS      ANSI escape codes   MEM.COM      how memory is used
  FDISK.COM     partitions          FORMAT.COM   new file systems
  SYS.COM       make a disk start LionsDOS
  CHKDSK.COM    check a disk, /F repairs
  EDIT.COM      a text editor, used like nano: ^G shows the keys
  ATTRIB.COM    show or change read-only, archive, system, hidden
  LABEL.COM     set, change or delete the name of a disk
  MORE.COM      a screen at a time: TYPE FILE | MORE
  FIND.COM      lines with a string: FIND "WORD" FILE
  SORT.COM      lines in order: SORT < FILE, DIR | SORT
  TREE.COM      the directories as a tree, /F with files
  COMP.COM      compare files byte by byte
  FC.COM        compare files: lines that differ, /B bytes
  XCOPY.COM     copy files and directory trees
  REPLACE.COM   replace or add files in a directory
  DISKCOPY.COM  copy a whole diskette; also to and from an image file (ours)
  DISKCOMP.COM  compare two diskettes, or with an image file (ours)
  SUBST.COM     a directory as a drive        JOIN.COM    a drive as a directory
  ASSIGN.COM    one drive for another         APPEND.COM  where else to look for files
  MODE.COM      screen, serial ports, printers; the console over a serial cable
  LOADFIX.COM   run a program above 64 KB     DOSKEY.COM  command history and macros
  PRINT.COM     print files while you work    DEBUG.COM   look into programs and memory
  EXE2BIN.COM   an .EXE file to a .COM or binary image
  KEYB.COM      keyboard layouts US, UK, GR, FR (from KEYBOARD.SYS): KEYB GR
  LESS.COM      look through a text, / searches (ours, not in MS-DOS)
  XMS.KMD       extended memory and DOS=HIGH on a 286 or later, for
                CONFIG.SYS: MODULE=XMS.KMD (ours, MS-DOS has HIMEM.SYS)
  LOADMOD.COM   load, list and unload kernel modules (ours)
  SETUP.COM     put LionsDOS on the hard disk

To put LionsDOS on a hard disk, start from this disk and type SETUP. It
partitions and formats the disk if it has to (asking first), puts the system
on it and the files in C:\\DOS.
"""


def version():
    """The kernel's, as its banner says, and the build: (0.2, 5aa8301)"""
    import re
    number = re.search(r"'LionsDOS ([0-9.]+)'", (ROOT / "kernel/init.asm").read_text())[1]
    try:
        build = subprocess.run(["git", "-C", str(ROOT), "describe", "--always", "--dirty"],
                               check=True, capture_output=True, text=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        build = "unknown"
    return number, build


def dos_text(text):
    for fancy, plain in ("\u00a9", "(C)"), ("\u201c", '"'), ("\u201d", '"'):
        text = text.replace(fancy, plain)
    text = text.replace("\r\n", "\n").replace("\n", "\r\n")
    return text.encode("cp437")


def make(out_dir, source=SOURCE, formats=FORMATS):
    """Write the disks to out_dir; returns their paths."""
    out_dir = pathlib.Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    ver, build_id = version()
    texts = out_dir / ".texts"
    texts.mkdir(exist_ok=True)
    readme = texts / "README.TXT"
    readme.write_bytes(dos_text(README.format(
        version=ver, build=build_id, source=f"\nIts source code: {source}" if source else "")))
    copying = texts / "COPYING.TXT"
    copying.write_bytes(dos_text((ROOT / "LICENSE").read_text()))
    missing = [f for f in FILES if not (B / f).exists()]
    if missing:
        raise SystemExit(f"not built: {', '.join(missing)} (run make)")
    files = [(B / f, f.upper()) for f in FILES] + [(readme, "README.TXT"), (copying, "COPYING.TXT")]
    disks = []
    for fmt in formats:
        img = out_dir / f"lionsdos-{ver}-{fmt}k.img"
        img.unlink(missing_ok=True)
        vol = build(img, fmt, B / "boot.bin", B / "mbr.bin", files)
        mt("mlabel", vol, "::LIONSDOS")
        disks.append(img)
    for path in texts.iterdir():
        path.unlink()
    texts.rmdir()
    return disks


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("-o", "--out", default=str(B / "dist"), help="folder for the disks")
    p.add_argument("--source", default=SOURCE, help="where the source code is, for README.TXT")
    a = p.parse_args()
    for disk in make(a.out, a.source):
        listing = subprocess.run(["mdir", "-i", str(disk), "::"], check=True,
                                 capture_output=True, text=True).stdout
        free = listing.strip().splitlines()[-1].strip()
        print(f"{disk}  ({FORMATS[disk.stem.rsplit('-', 1)[1][:-1]]}, {free})")
