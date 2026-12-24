#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""The live demo: one web page with LionsDOS and all its tools on an emulated
IBM XT (4.77 MHz 8088, 640 KB, VGA, AdLib, mouse, a 40 MB hard disk), and
Paku Paku (web/games/pakupaku, public domain, by Jason M. Knight) to play.
The player can put diskette images of their own into drive A:.

    tools/mkdemo.py -o build/demo/index.html

Run "make demo", which builds what it needs first. LUA.EXE is on it when
"make lua" has built it.
"""
import argparse, pathlib, shutil, sys, tempfile
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import mkdist, mkweb

ROOT = mkweb.ROOT
B = ROOT / "build"

AUTOEXEC = r"""@ECHO OFF
PROMPT $P$G
PATH C:\DOS
{lua}CLS
VER
ECHO.
ECHO This is LionsDOS on an emulated IBM XT: 4.77 MHz 8088, 640 KB, VGA, AdLib,
ECHO a mouse and a 40 MB hard disk. Its programs are in C:\DOS. Try these:
ECHO.
ECHO   DIR C:\DOS /W     what there is
ECHO   MEM /V            what is in memory
ECHO   EDIT NOTES.TXT    the editor, used like nano: Ctrl+G shows its keys
ECHO   LESS C:\DOS\README.TXT
{luatip}ECHO   PAKU              Paku Paku by Jason M. Knight: arrows, Esc ends it
ECHO.
ECHO Your own diskette images (.IMG) go into drive A: with the button under
ECHO the screen. What you write on C: stays in this browser.
ECHO.
"""


def folder(where):
    """The files for drive C:, as mkweb.page wants them"""
    dos = where / "DOS"
    dos.mkdir(parents=True)
    names = [f for f in mkdist.FILES + mkdist.TOOLS
             if f not in ("lionsdos.sys", "command.com") and (B / f).exists()]
    missing = [f for f in mkdist.FILES + mkdist.TOOLS if not (B / f).exists() and f not in mkdist.OPTIONAL]
    if missing:
        sys.exit("missing, run make demo: " + ", ".join(missing))
    for name in names:
        shutil.copy(B / name, dos / name.upper())
    (dos / "COPYING.TXT").write_bytes(mkdist.dos_text((ROOT / "LICENSE").read_text()))
    readme = (ROOT / "README.md").read_text().replace("\r\n", "\n").replace("\n", "\r\n")
    (dos / "README.TXT").write_bytes(readme.encode("cp437", "replace"))
    (where / "CONFIG.SYS").write_bytes(b"MODULE=C:\\DOS\\MOUSE.KMD\r\n")
    shutil.copytree(ROOT / "web/games/pakupaku", where / "PAKU")
    (where / "PAKU.BAT").write_bytes(b"@ECHO OFF\r\nCD \\PAKU\r\nPAKU %1 %2\r\nCD \\\r\n")
    lua = (B / "lua.exe").exists()
    text = AUTOEXEC.format(lua="SET EXECUTEWITH=LUA,C:\\DOS\\LUA.EXE\n" if lua else "",
                           luatip="ECHO   LUA               the Lua language, Ctrl+Z and Enter ends it\n"
                           if lua else "")
    (where / "AUTOEXEC.BAT").write_bytes(text.replace("\n", "\r\n").encode("cp437"))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-o", "--out", type=pathlib.Path, required=True)
    a = p.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        files = pathlib.Path(tmp) / "c"
        folder(files)
        html = mkweb.page(files, "LionsDOS", credit="LionsDOS, a DOS written from scratch",
                          template=ROOT / "web/demo.html", vga=True, mouse=True, disk_mb=40)
    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.out.write_text(html)
    print(f"{a.out}: {a.out.stat().st_size // 1024} KB")
