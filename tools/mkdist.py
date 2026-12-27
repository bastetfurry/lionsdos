#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Distribution disks: LionsDOS on 360 KB, 720 KB, 1.2 MB and 1.44 MB diskettes.

Each disk holds everything and starts by itself, but for 360 KB: there our
own additional tools go on a second disk, which only holds files. The network
(docs/NETWORK.md) is in a folder NET on 1.2 and 1.44 MB, on a disk of its own,
LIONSNET, with 360 and 720 KB. Run "make" and "make net" first; LUA.EXE ("make
lua"), CURLS.EXE and SSH.EXE (Open Watcom) are left out when not built.
Beside the 1.44 MB disk latest.txt, for LDUPDATE: publish both together.
"""
import argparse, pathlib, subprocess, sys, zlib
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt

B = ROOT / "build"
FORMATS = {"360": "360k 5.25in DD", "1200": "1200k 5.25in HD",
           "720": "720k 3.5in DD", "1440": "1440k 3.5in HD"}
FILES = ["lionsdos.sys", "command.com", "cmdlite.com", "ansi.sys", "mem.com",
         "fdisk.com", "format.com", "sys.com", "chkdsk.com", "edit.com",
         "attrib.com", "label.com", "more.com", "find.com", "sort.com", "tree.com",
         "comp.com", "fc.com", "xcopy.com", "replace.com",
         "diskcopy.com", "diskcomp.com", "subst.com", "join.com", "assign.com", "append.com", "mode.com", "loadfix.com", "doskey.com", "print.com", "debug.com", "exe2bin.com", "keyb.com", "keyboard.sys",
         "xms.kmd", "emm386.kmd", "umb30.386", "ltems.kmd", "dosmgrtb.kmd", "atapi.kmd", "ata8086.kmd", "cdex.kmd", "imgdisk.kmd", "imgcd.kmd", "lfn.kmd", "mouse.kmd", "msmseser.kmd", "lgmseser.kmd", "msmseps2.kmd", "lgmseps2.kmd", "whmseser.kmd", "whmseps2.kmd", "emsdisk.sys", "loadmod.com", "mount.com", "setup.com", "help.dat"]
TOOLS = ["less.com", "man.com", "man.dat", "lsblk.com", "lua.exe"]         # additional tools: a disk of their own on 360 KB
NET = ["ne2000.kmd", "tcpip.kmd", "ping.com", "host.com", "ipconfig.com",
       "nc.com", "ntpdate.com", "tz.dat",
       "telnet.com", "curl.com", "ftp.com", "curls.exe", "certs.dat", "ssh.exe", "scp.com",
       "netsetup.com", "ldupdate.com"]                  # the network: NET, or a disk of its own
OPTIONAL = {"lua.exe", "curls.exe", "ssh.exe"}
SPLIT = {"360"}                         # formats too small for both
NETSPLIT = {"360", "720"}               # too small for the network beside the rest
SOURCE = "https://github.com/bastetfurry/lionsdos"

README = """LionsDOS {version} (build {build})

A DOS for the PC, from the 8088 on, written from scratch. Free software
under the GNU General Public License, version 3: see COPYING.TXT.{source}

On this disk
  LIONSDOS.SYS  the system          COMMAND.COM  the shell
  CMDLITE.COM   a smaller shell, as MS-DOS 5's: no long names, the old FOR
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
  DISKCOPY.COM  copy a whole diskette; also to and from an image file, and
                hard disks, partitions and CDs to image files and back (ours)
  DISKCOMP.COM  compare two diskettes, or with an image file (ours)
  SUBST.COM     a directory as a drive        JOIN.COM    a drive as a directory
  ASSIGN.COM    one drive for another         APPEND.COM  where else to look for files
  MODE.COM      screen, serial ports, printers; the console over a serial cable
  LOADFIX.COM   run a program above 64 KB     DOSKEY.COM  command history and macros
  PRINT.COM     print files while you work    DEBUG.COM   look into programs and memory
  EXE2BIN.COM   an .EXE file to a .COM or binary image
  KEYB.COM      keyboard layouts US, UK, GR, FR (from KEYBOARD.SYS): KEYB GR
{tools}  XMS.KMD       extended memory and DOS=HIGH on a 286 or later, for
                CONFIG.SYS: MODULE=XMS.KMD (ours, MS-DOS has HIMEM.SYS)
  EMM386.KMD    upper memory and EMS on a 386, after XMS.KMD: MODULE=EMM386.KMD
                RAM, then DOS=UMB (ours, MS-DOS has EMM386.EXE)
  UMB30.386     for EMM386.KMD, next to it: upper memory in Windows 3.0
  LTEMS.KMD     EMS 4.0 on a Lo-tech 2 MB EMS board, in place of its
                LTEMM.EXE: MODULE=LTEMS.KMD (ours)
  DOSMGRTB.KMD  what a DOS 5 tells 32-bit GUIs such as Windows 3.0 in 386
                enhanced mode about itself: MODULE=DOSMGRTB.KMD (ours)
  ATAPI.KMD     an IDE CD-ROM drive for MSCDEX, in place of a vendor's
                driver: MODULE=ATAPI.KMD (ours; ATA8086.KMD on an 8086)
  CDEX.KMD      CD-ROM drives as DOS drives, in place of MSCDEX, in
                AUTOEXEC.BAT: LOADMOD CDEX (ours)
  IMGDISK.KMD, IMGCD.KMD  disk images and ISO files as drives, for MOUNT (ours)
  LFN.KMD       long file names as Windows 95 keeps them, for programs
                and COMMAND.COM: LOADMOD LFN (ours)
  MOUSE.KMD     finds the mouse and loads its driver, MSMSESER, LGMSESER (serial,
                two or three buttons), MSMSEPS2 or LGMSEPS2.KMD (PS/2),
                WHMSESER or WHMSEPS2.KMD (with a wheel):
                MODULE=MOUSE.KMD (ours)
  EMSDISK.SYS   a RAM disk in EMS (expanded memory), the rest of it stays
                free for programs: DEVICE=EMSDISK.SYS 512 (KB; ours)
  LOADMOD.COM   load, list and unload kernel modules (ours)
  MOUNT.COM     a disk image or ISO file as a drive: MOUNT GAME.ISO (ours)
  SETUP.COM     put LionsDOS on the hard disk
  HELP.DAT      what /? prints: DIR /?, XCOPY /? and so on, for all commands

To put LionsDOS on a hard disk, start from this disk and type SETUP. It
partitions and formats the disk if it has to (asking first), puts the system
on it and the files in C:\\DOS, and asks which shell (CMDLITE.COM on an
8088 or 8086) and whether to load EMM386.KMD (on a 386) and the mouse
driver.{more}
"""

TOOLS_TEXT = {
    "less.com": "  LESS.COM      look through a text, / searches (ours, not in MS-DOS)\n",
    "man.com": "  MAN.COM       the manual: MAN INTRO, MAN COPY, MAN CONFIG.SYS; MAN alone\n"
               "                lists the pages, which are in MAN.DAT (ours)\n",
    "man.dat": "",
    "lsblk.com": "  LSBLK.COM     the disks, partitions and CD drives, numbered for DISKCOPY,\n"
                 "                with their drive letters (ours, not in MS-DOS)\n",
    "lua.exe": "  LUA.EXE       the Lua 5.5 language, for scripts (ours, not in MS-DOS)\n",
}

TOOLS_README = """LionsDOS {version} (build {build}): additional tools

The tools of ours that do not fit on the 360 KB system disk. Copy them where
you like, C:\\DOS for instance. Free software: see COPYING.TXT.{source}

{tools}{lua}"""

LUA_TEXT = """
LUA.EXE runs Lua scripts: LUA SCRIPT.LUA, or LUA alone to type Lua lines.
It may use 256 KB; a string or table part has at most 32 KB. To run scripts
by their name, as SCRIPT, put into AUTOEXEC.BAT:
  SET EXECUTEWITH=LUA,C:\\DOS\\LUA.EXE
"""


NET_README = """LionsDOS {version} (build {build}): the network

Ethernet and TCP/IP for LionsDOS, from an 8088 on: a packet driver for
NE2000 and NE1000 cards, a resident TCP/IP stack and the tools one knows
from Unix. Free software: see COPYING.TXT.{source}

To set it up, start NETSETUP from here, with LionsDOS on the hard disk. It
looks for the card, asks for the address (DHCP or a fixed one) and the time
zone, copies these files into C:\\DOS and adds its lines to CONFIG.SYS and
AUTOEXEC.BAT. NETSETUP D:\\NET puts them elsewhere.

  NE2000.KMD    the packet driver: MODULE=NE2000.KMD [IO=300] [IRQ=3]
  TCPIP.KMD     the TCP/IP stack: MODULE=TCPIP.KMD, DHCP unless IP= is given
  IPCONFIG.COM  the address and the rest, /RENEW asks DHCP again
  PING.COM      is a host there?        HOST.COM     a name's address
  NC.COM        a TCP or UDP connection by hand, as netcat
  NTPDATE.COM   the date and time from the Internet, in the zone of TZ
  TZ.DAT        the time zones, for NTPDATE: SET TZ=Europe/Berlin
  TELNET.COM    a terminal on another computer
  FTP.COM       files to and from an FTP server
  CURL.COM      a file from the web: CURL -O http://...
{c}  NETSETUP.COM  this setup; again from C:\\DOS to change the address
  LDUPDATE.COM  a newer LionsDOS from the Internet, onto C:

All of them are ours, not in MS-DOS. HELP and MAN say more: MAN SSH.

This is an alpha, tested with emulated cards only (QEMU and 86Box), not yet
with real ones. Reports of how it goes on a real card are very welcome.
"""

NET_C = {
    "curls.exe": "  CURLS.EXE     https for CURL, which starts it (a 286 or later)\n"
                 "  CERTS.DAT     the certificates it trusts\n",
    "ssh.exe": "  SSH.EXE       a terminal or a command on another computer, by SSH:\n"
               "                SSH user@host; SSH -keygen makes a key\n"
               "  SCP.COM       files to and from it: SCP FILE user@host:\n",
}


def version():
    """The kernel's (kernel/defs.inc) and the build: (0.5, 5aa8301)"""
    import re
    defs = (ROOT / "kernel/defs.inc").read_text()
    number = ".".join(re.search(rf"%assign VER_{part} (\d+)", defs)[1] for part in ("MAJOR", "MINOR"))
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
    src = f"\nIts source code: {source}" if source else ""
    missing = [f for f in FILES + TOOLS + NET if not (B / f).exists() and f not in OPTIONAL]
    if missing:
        raise SystemExit(f"not built: {', '.join(missing)} (run make)")
    tools = [f for f in TOOLS if (B / f).exists()]
    tools_text = "".join(TOOLS_TEXT[f] for f in tools)
    copying = texts / "COPYING.TXT"
    copying.write_bytes(dos_text((ROOT / "LICENSE").read_text()))

    def readme(name, text):
        path = texts / name
        path.write_bytes(dos_text(text))
        return path, "README.TXT"
    whole = readme("whole", README.format(version=ver, build=build_id, source=src,
                                          tools=tools_text, more=""))
    first = readme("first", README.format(
        version=ver, build=build_id, source=src, tools="", more="\n\nThe second disk holds "
        "additional tools of ours: " + ", ".join(f.upper() for f in tools) + "."))
    second = readme("second", TOOLS_README.format(version=ver, build=build_id, source=src,
                                                  tools=tools_text,
                                                  lua=LUA_TEXT if "lua.exe" in tools else ""))
    net = [f for f in NET if (B / f).exists()]
    if "ssh.exe" not in net:
        net.remove("scp.com")
    if "curls.exe" not in net:
        net.remove("certs.dat")
    netme = readme("net", NET_README.format(version=ver, build=build_id, source=src,
                                            c="".join(NET_C[f] for f in NET_C if f in net)))
    system = [(B / f, f.upper()) for f in FILES] + [(copying, "COPYING.TXT")]
    extra = [(B / f, f.upper()) for f in tools]
    disks = []
    for fmt in formats:
        split = fmt in SPLIT
        img = out_dir / f"lionsdos-{ver}-{fmt}k.img"
        img.unlink(missing_ok=True)
        netsplit = fmt in NETSPLIT
        nets = [(B / f, "NET/" + f.upper()) for f in net] + [(netme[0], "NET/README.TXT")]
        vol = build(img, fmt, B / "boot.bin", B / "mbr.bin",
                    system + ([first] if split else extra + [whole]) + ([] if netsplit else nets))
        mt("mlabel", vol, "::LIONSDOS")
        disks.append(img)
        if split:
            img = out_dir / f"lionsdos-{ver}-{fmt}k-tools.img"
            img.unlink(missing_ok=True)
            vol = build(img, fmt, B / "boot.bin", B / "mbr.bin", extra + [second, (copying, "COPYING.TXT")])
            mt("mlabel", vol, "::LIONSTOOLS")
            disks.append(img)
        if netsplit:
            img = out_dir / f"lionsdos-{ver}-{fmt}k-net.img"
            img.unlink(missing_ok=True)
            vol = build(img, fmt, B / "boot.bin", B / "mbr.bin",
                        [(B / f, f.upper()) for f in net] + [netme, (copying, "COPYING.TXT")])
            mt("mlabel", vol, "::LIONSNET")
            disks.append(img)
    for path in texts.iterdir():
        path.unlink()
    texts.rmdir()
    if "1440" in formats:
        latest(out_dir, ver, out_dir / f"lionsdos-{ver}-1440k.img")
    return disks


def news(ver):
    """What docs/NEWS.txt says of this version ("" if nothing)"""
    import re
    parts = re.split(r"^(LionsDOS \S+)\n", (ROOT / "docs/NEWS.txt").read_text(), flags=re.M)
    said = dict(zip(parts[1::2], parts[2::2]))
    return said.get(f"LionsDOS {ver}", "").strip("\n")


def latest(out_dir, ver, img):
    """latest.txt, for LDUPDATE: the version, the 1.44 MB image (it has
    everything) with its CRC-32, and what is new"""
    note = news(ver)
    (out_dir / "latest.txt").write_bytes(dos_text(
        f"LionsDOS {ver}\n{img.name} {zlib.crc32(img.read_bytes()):08X}\n" + (note + "\n" if note else "")))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("-o", "--out", default=str(B / "dist"), help="folder for the disks")
    p.add_argument("--source", default=SOURCE, help="where the source code is, for README.TXT")
    a = p.parse_args()
    for disk in make(a.out, a.source):
        listing = subprocess.run(["mdir", "-i", str(disk), "::"], check=True,
                                 capture_output=True, text=True).stdout
        free = listing.strip().splitlines()[-1].strip()
        fmt = disk.stem.removesuffix("-tools").removesuffix("-net").rsplit("-", 1)[1][:-1]
        print(f"{disk}  ({FORMATS[fmt]}, {free})")
