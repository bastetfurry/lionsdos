#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Turn a folder with a DOS game into one web page that boots LionsDOS on an
emulated 4.77 MHz XT (8088, 640 KB, CGA or VGA, speaker, AdLib, mouse, hard disk) and starts the game.

    tools/mkweb.py GAMEFOLDER -o game.html --title "My Game"

The page needs no server and loads nothing from elsewhere. Only pack games that
you are allowed to pass on: the page contains all files of the folder.
What the game writes to its disk is kept in the player's browser.
"""
import argparse, base64, gzip, hashlib, html, json, os, pathlib, re, sys, tempfile
from mkimage import build

ROOT = pathlib.Path(__file__).resolve().parent.parent
ROMS = ROOT / ".emu/martypc/install/media/roms"
BIOS = ROMS / "GLaBIOS/GLABIOS_0.2.6_8X.ROM"
XUB = ROMS / "XUB/ide_xtl.bin"
VGA = ROMS / "VGA/BOCHS-VGABIOS.bin"
MOUSE = ROOT / ".emu/ctmouse/ctmouse.exe"
# cylinders, heads, sectors: 20, 68 and 136 MB; types that the emulator knows
DISKS = (615, 4, 17), (1024, 8, 17), (1024, 16, 17)
# --disk: one of these sizes in MB instead of the smallest that fits
SIZES = {20: (615, 4, 17), 40: (977, 5, 17), 68: (1024, 8, 17), 136: (1024, 16, 17)}
NAME = re.compile(r"[A-Z0-9!#$%&'()@^_`{}~-]{1,8}(\.[A-Z0-9!#$%&'()@^_`{}~-]{1,3})?")
RUNNABLE = (".EXE", ".COM", ".BAT")

def collect(folder):
    """[(host path, DOS path)]; names DOS cannot hold are an error."""
    files = {}
    for path in sorted(folder.rglob("*")):
        if path.is_dir():
            continue
        name = path.relative_to(folder).as_posix().upper()
        bad = [p for p in name.split("/") if not NAME.fullmatch(p)]
        if bad:
            sys.exit(f"{path}: {bad[0]!r} is no DOS name (8 letters, dot, 3 letters)")
        if name in files:
            sys.exit(f"{path}: same DOS name as {files[name]}")
        files[name] = path
    for name in ("LIONSDOS.SYS", "COMMAND.COM"):
        if name in files:
            sys.exit(f"{files[name]}: LionsDOS brings its own")
    return files

def start_command(files, run):
    """The command line for AUTOEXEC.BAT; None: the folder has its own."""
    if run:
        program = run.split()[0].upper().replace("\\", "/")
        if not any(program + ext in files for ext in ("", *RUNNABLE)):
            sys.exit(f"--run: there is no {program} in the folder")
        return run
    if "AUTOEXEC.BAT" in files:
        return None
    programs = [n for n in files if "/" not in n and n.endswith(RUNNABLE)]
    if len(programs) != 1:
        sys.exit("Which program starts the game? Use --run with one of: "
                 + (", ".join(programs) or "(no program found)"))
    return programs[0].rsplit(".", 1)[0]

def page(folder, title, run=None, credit="", template=ROOT / "web/player.html",
         vga=False, mouse=False, turbo=False, ansi=False, disk_mb=None):
    files = collect(folder)
    command = start_command(files, run)
    if mouse and "DOS/MOUSE.KMD" not in files:  # with an own AUTOEXEC.BAT: up to that
        files.setdefault("CTMOUSE.EXE", MOUSE)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        if ansi:                                # likewise with an own CONFIG.SYS
            files.setdefault("ANSI.SYS", ROOT / "build/ansi.sys")
            (tmp / "config.sys").write_bytes(b"DEVICE=ANSI.SYS\r\n")
            files.setdefault("CONFIG.SYS", tmp / "config.sys")
        if command:
            files["AUTOEXEC.BAT"] = tmp / "autoexec.bat"
            lines = ["@ECHO OFF"] + ["CTMOUSE>NUL"] * mouse
            first, _, rest = command.strip().partition(" ")
            *path, program = first.replace("/", "\\").split("\\")
            if path and path != [""]:
                lines.append("CD " + "\\".join(path))
            lines.append(program + (" " + rest if rest else ""))
            files["AUTOEXEC.BAT"].write_bytes(("\r\n".join(lines) + "\r\n").encode("cp437"))
        system = [(ROOT / "build/lionsdos.sys", "LIONSDOS.SYS"),
                  (ROOT / "build/command.com", "COMMAND.COM")]
        content = system + [(p, n) for n, p in files.items()]
        size = sum(-(-p.stat().st_size // 4096) * 4096 for p, _ in content)
        for chs in [SIZES[disk_mb]] if disk_mb else DISKS:   # leave 4 MB for saved games
            if size + (4 << 20) < chs[0] * chs[1] * chs[2] * 512:
                break
        else:
            sys.exit(f"{size >> 20} MB do not fit on " + (f"{disk_mb} MB" if disk_mb else "the biggest disk, 136 MB"))
        # Saved games belong to exactly this disk, so packing the same files
        # again must give the same image: no clock, no random serial number.
        digest = hashlib.sha256()
        for p, n in content:
            digest.update(n.encode() + b"\0" + hashlib.sha256(p.read_bytes()).digest())
        os.environ["SOURCE_DATE_EPOCH"] = "662688000"       # 1991-01-01
        build(tmp / "disk.img", "hd", ROOT / "build/boot.bin", ROOT / "build/mbr.bin", content,
              chs=chs, serial=int.from_bytes(digest.digest()[:4]))
        disk = (tmp / "disk.img").read_bytes()

    def pack(data):
        return base64.b64encode(gzip.compress(data, 9, mtime=0)).decode()
    data = {"vga": pack(VGA.read_bytes()) if vga else None, "mouse": mouse, "turbo": turbo,
            "id": hashlib.sha256(disk).hexdigest()[:16], "xub": pack(XUB.read_bytes()),
            "wasm": pack((ROOT / "build/web/xtweb_bg.wasm").read_bytes()),
            "bios": pack(BIOS.read_bytes()), "disk": pack(disk)}
    scripts = [(ROOT / "build/web/xtweb.js").read_text(), f"const DATA = {json.dumps(data)};",
               (ROOT / "web/player.js").read_text()]
    fill = {
        "MHZ": "7.16" if turbo else "4.77", "TITLE": html.escape(title), "CREDIT": html.escape(credit),
        "HINT": "Click on the screen to use the mouse; Esc releases it." if mouse else "",
        "PLAYER": "\n".join("<script>" + re.sub("</(script)", r"<\/\1", s, flags=re.I) + "</script>" for s in scripts),
        "MIT": html.escape((ROOT / ".emu/martypc/LICENSE").read_text().strip()),
    }
    # in one pass, so that nothing inside a title or a file is replaced again
    text = template.read_text()
    if "{{PLAYER}}" not in text:
        sys.exit(f"{template}: the place for the PC, {{{{PLAYER}}}}, is missing")
    return re.sub(r"\{\{(" + "|".join(fill) + r")\}\}", lambda m: fill[m[1]], text)

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("folder", type=pathlib.Path)
    p.add_argument("-o", "--out", type=pathlib.Path, required=True)
    p.add_argument("--title", help="default: name of the folder")
    p.add_argument("--run", help='command that starts the game, like "GAME.EXE /cga"')
    p.add_argument("--credit", default="", help="line under the screen: who made the game")
    p.add_argument("--vga", action="store_true", help="VGA, which also does EGA, instead of CGA")
    p.add_argument("--mouse", action="store_true", help="load the mouse driver CuteMouse")
    p.add_argument("--ansi", action="store_true", help="load ANSI.SYS for colours in texts and batch files")
    p.add_argument("--turbo", action="store_true", help="7.16 MHz instead of 4.77")
    p.add_argument("--disk", type=int, choices=sorted(SIZES), help="hard disk size in MB; default: the smallest that fits")
    look = p.add_mutually_exclusive_group()
    look.add_argument("--bare", dest="template", action="store_const", const=ROOT / "web/bare.html",
                      help="a page with the screen and nothing else")
    look.add_argument("--template", type=pathlib.Path,
                      help="your own page; see web/bare.html")
    p.set_defaults(template=ROOT / "web/player.html")
    a = p.parse_args()
    if not a.folder.is_dir():
        sys.exit(f"{a.folder} is not a folder")
    a.out.write_text(page(a.folder, a.title or a.folder.resolve().name, a.run, a.credit, a.template,
                          a.vga, a.mouse, a.turbo, a.ansi, a.disk))
    print(f"{a.out}: {a.out.stat().st_size // 1024} KB")
