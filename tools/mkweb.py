#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Turn a folder with a DOS game into one web page that boots LionsDOS on an
emulated 4.77 MHz XT (8088, 640 KB, CGA, speaker) and starts the game.

    tools/mkweb.py GAMEFOLDER -o game.html --title "My Game"

The page needs no server and loads nothing from elsewhere. Only pack games that
you are allowed to pass on: the page contains all files of the folder.
"""
import argparse, base64, gzip, html, json, pathlib, re, sys, tempfile
from mkimage import build

ROOT = pathlib.Path(__file__).resolve().parent.parent
BIOS = ROOT / ".emu/martypc/install/media/roms/GLaBIOS/GLABIOS_0.2.6_8X.ROM"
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

def page(folder, title, run=None, credit="", template=ROOT / "web/player.html"):
    files = collect(folder)
    command = start_command(files, run)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        if command:
            files["AUTOEXEC.BAT"] = tmp / "autoexec.bat"
            lines = ["@ECHO OFF"]
            *path, program = command.replace("/", "\\").split(" ")[0].split("\\")
            if path and path != [""]:
                lines.append("CD " + "\\".join(path))
            lines.append(" ".join([program, *command.split(" ")[1:]]))
            files["AUTOEXEC.BAT"].write_bytes(("\r\n".join(lines) + "\r\n").encode("cp437"))
        system = [(ROOT / "build/lionsdos.sys", "LIONSDOS.SYS"),
                  (ROOT / "build/command.com", "COMMAND.COM")]
        size = sum(-(-p.stat().st_size // 512) * 512 for p in [*files.values(), *(s[0] for s in system)])
        if size > 1_400_000:
            sys.exit(f"{size // 1024} KB do not fit on the 1.44 MB disk, the only drive so far")
        build(tmp / "disk.img", "1440", ROOT / "build/boot.bin", None,
              system + [(p, n) for n, p in files.items()])
        disk = (tmp / "disk.img").read_bytes()

    def pack(data):
        return base64.b64encode(gzip.compress(data, 9, mtime=0)).decode()
    data = {"wasm": pack((ROOT / "build/web/xtweb_bg.wasm").read_bytes()),
            "bios": pack(BIOS.read_bytes()), "disk": pack(disk)}
    scripts = [(ROOT / "build/web/xtweb.js").read_text(), f"const DATA = {json.dumps(data)};",
               (ROOT / "web/player.js").read_text()]
    fill = {
        "TITLE": html.escape(title), "CREDIT": html.escape(credit),
        "PLAYER": "\n".join("<script>" + s.replace("</script", "<\\/script") + "</script>" for s in scripts),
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
    look = p.add_mutually_exclusive_group()
    look.add_argument("--bare", dest="template", action="store_const", const=ROOT / "web/bare.html",
                      help="a page with the screen and nothing else")
    look.add_argument("--template", type=pathlib.Path,
                      help="your own page; see web/bare.html")
    p.set_defaults(template=ROOT / "web/player.html")
    a = p.parse_args()
    if not a.folder.is_dir():
        sys.exit(f"{a.folder} is not a folder")
    a.out.write_text(page(a.folder, a.title or a.folder.resolve().name, a.run, a.credit, a.template))
    print(f"{a.out}: {a.out.stat().st_size // 1024} KB")
