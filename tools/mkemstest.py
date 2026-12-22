#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""A LionsDOS diskette that tests EMSDISK.SYS on an EMS board, in an emulator
such as 86Box or on a real machine. It loads the board's EMM, then
EMSDISK.SYS, and its AUTOEXEC.BAT runs the tests and writes what they found
to A:\\EMMLOG.TXT. Read that with mtools afterwards:

    mtype -i emstest.img ::EMMLOG.TXT

Most EMMs are not ours to ship: give it with --emm, once for each driver
line, the file and its arguments, for example

    tools/mkemstest.py --emm "LTEMM.EXE /p:D000 /i:260"
    tools/mkemstest.py --emm HIMEM.SYS --emm "EMM386.EXE 1024" -f 1440

A kernel module (.KMD) goes in with MODULE=. Ours for the Lo-tech board,
LTEMS.KMD, is always on the disk; it needs no path:

    tools/mkemstest.py --emm "LTEMS.KMD /P:D000"

Without --emm the CONFIG.SYS on the disk says where it goes; EDIT.COM is on
it too."""
import argparse, pathlib, shlex, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt
from mkdist import FORMATS, dos_text

B = ROOT / "build"
FILES = ["lionsdos.sys", "command.com", "emsdisk.sys", "emstest.com", "mem.com",
         "chkdsk.com", "edit.com", "ltems.kmd"]

AUTOEXEC = r"""@ECHO OFF
ECHO LionsDOS EMS test, EMSDISK.SYS with the EMM of this board>A:\EMMLOG.TXT
VER>>A:\EMMLOG.TXT
ECHO.>>A:\EMMLOG.TXT
TYPE A:\CONFIG.SYS>>A:\EMMLOG.TXT
ECHO.>>A:\EMMLOG.TXT
A:\MEM /V>>A:\EMMLOG.TXT
ECHO.>>A:\EMMLOG.TXT
A:\EMSTEST /D
SET D=
{letters}IF "%D%"=="" GOTO NONE
A:\EMSTEST %D% /F>>A:\EMMLOG.TXT
IF ERRORLEVEL 1 GOTO FAILED
ECHO RESULT: ok>>A:\EMMLOG.TXT
GOTO CHECK
:FAILED
ECHO RESULT: FAILED>>A:\EMMLOG.TXT
:CHECK
ECHO.>>A:\EMMLOG.TXT
A:\CHKDSK %D%:>>A:\EMMLOG.TXT
ECHO.>>A:\EMMLOG.TXT
A:\MEM>>A:\EMMLOG.TXT
GOTO END
:NONE
ECHO RESULT: no drive labelled EMSDISK. Did the EMM and EMSDISK.SYS load?>>A:\EMMLOG.TXT
ECHO They say so on the screen at the start.>>A:\EMMLOG.TXT
:END
ECHO Done.>>A:\EMMLOG.TXT
TYPE A:\EMMLOG.TXT
"""

README = """EMS test for LionsDOS's EMSDISK.SYS

Start the PC from this disk. CONFIG.SYS loads the EMM of the EMS board,
then EMSDISK.SYS, a RAM disk in EMS. AUTOEXEC.BAT runs EMSTEST.COM and
CHKDSK on that RAM disk and writes everything to A:\\EMMLOG.TXT; it shows
it at the end too.

EMSTEST keeps EMS pages of its own in the page frame while the RAM disk
works under it, writes a file from the frame and reads it back into it,
then checks that its pages and data stayed as they were. Then it writes
files of several sizes, fills the RAM disk and reads it all back.

If CONFIG.SYS has no EMM yet: copy the board's EMM to this disk and write
it into CONFIG.SYS in place of the REM line (EDIT CONFIG.SYS), with the
arguments the board needs (port, page frame). For a Lo-tech 2 MB EMS board
LionsDOS has its own, LTEMS.KMD, on this disk: MODULE=A:\\LTEMS.KMD.
"""


def config(emms, size):
    lines = []
    if emms:
        for name, args in emms:
            key = "MODULE" if name.endswith(".KMD") else "DEVICE"
            lines.append(f"{key}=A:\\{name}{' ' + args if args else ''}")
    else:
        lines.append("REM DEVICE=A:\\EMM.SYS  (the EMM of the board, with its arguments)")
    lines.append(f"DEVICE=A:\\EMSDISK.SYS {size}")
    return "\n".join(lines) + "\n"


def make(out, fmt="360", emm=(), size=128):
    out = pathlib.Path(out)
    missing = [f for f in FILES if not (B / f).exists()]
    if missing:
        raise SystemExit(f"not built: {', '.join(missing)} (run make build/emstest.com)")
    emms, files = [], [(B / f, f.upper()) for f in FILES]
    for spec in emm:
        path, *args = shlex.split(spec, posix=False)
        path = pathlib.Path(path)
        if path.name.lower() in FILES and not path.exists():
            path = B / path.name.lower()        # ours, on the disk anyway
        elif not path.exists():
            raise SystemExit(f"no such file: {path}")
        else:
            files.append((path, path.name.upper()))
        emms.append((path.name.upper(), " ".join(args)))
    texts = out.parent / (out.name + ".texts")
    texts.mkdir(parents=True, exist_ok=True)
    letters = "".join(f"IF ERRORLEVEL {n} SET D={chr(64 + n)}\n" for n in range(3, 27))
    for name, text in (("CONFIG.SYS", config(emms, size)),
                       ("AUTOEXEC.BAT", AUTOEXEC.format(letters=letters)),
                       ("README.TXT", README)):
        (texts / name).write_bytes(dos_text(text))
        files.append((texts / name, name))
    out.unlink(missing_ok=True)
    vol = build(out, fmt, B / "boot.bin", B / "mbr.bin", files)
    mt("mlabel", vol, "::EMSTEST")
    for path in texts.iterdir():
        path.unlink()
    texts.rmdir()
    return out


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-o", "--out", default=str(B / "emstest.img"), help="the disk image")
    p.add_argument("-f", "--format", default="360", choices=FORMATS,
                   help="diskette size in KB (360)")
    p.add_argument("--emm", action="append", default=[],
                   help='an EMM and its arguments: "FILE ARGS"; repeat for more lines')
    p.add_argument("--size", type=int, default=128, help="RAM disk in KB (128)")
    a = p.parse_args()
    print(make(a.out, a.format, a.emm, a.size))
