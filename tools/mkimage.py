#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Build a bootable LionsDOS disk image using mtools."""
import argparse, pathlib, struct, subprocess, tempfile

HD_HEADS, HD_SPT, HD_CYLS = 16, 63, 65          # 32 MB

def mt(cmd, vol, *args):
    subprocess.run([cmd, "-i", vol, *map(str, args)], check=True,
                   stdout=subprocess.DEVNULL)

def build(out, fmt, boot, mbr, files, fragment=False):
    """files: list of (host path, DOS name). fragment: scatter them on disk."""
    out = pathlib.Path(out)
    if fmt == "hd":
        total = HD_CYLS * HD_HEADS * HD_SPT
        size = total - HD_SPT
        sector = bytearray(pathlib.Path(mbr).read_bytes())
        # one active FAT16 partition starting at cylinder 0, head 1, sector 1
        sector[446:462] = struct.pack(
            "<8B2I", 0x80, 1, 1, 0, 6 if size >= 65536 else 4,
            HD_HEADS - 1, HD_SPT, HD_CYLS - 1, HD_SPT, size)
        with out.open("wb") as f:
            f.write(sector)
            f.truncate(total * 512)
        vol = f"{out}@@{HD_SPT * 512}"
        mt("mformat", vol, "-T", size, "-h", HD_HEADS, "-s", HD_SPT,
           "-H", HD_SPT, "-c", 4, "-B", boot, "::")
    else:
        with out.open("wb") as f:
            f.truncate(int(fmt) * 1024)
        vol = str(out)
        mt("mformat", vol, "-f", fmt, "-B", boot, "::")
    with tempfile.NamedTemporaryFile() as tmp:
        if fragment:
            tmp.write(b"x" * 3000)
            tmp.flush()
            for i in range(50):
                mt("mcopy", vol, tmp.name, f"::FILL{i}")
            for i in range(0, 50, 2):
                mt("mdel", vol, f"::FILL{i}")
        made = set()
        for src, name in files:
            for d in reversed(pathlib.PurePosixPath(name).parents[:-1]):
                if d not in made:
                    mt("mmd", vol, f"::{d}")
                    made.add(d)
            mt("mcopy", vol, src, f"::{name}")
    return vol

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("out")
    p.add_argument("--format", default="1440", choices=["360", "720", "1200", "1440", "hd"])
    p.add_argument("--boot", default="build/boot.bin")
    p.add_argument("--mbr", default="build/mbr.bin")
    p.add_argument("files", nargs="*", help="HOSTPATH[=DOSNAME]")
    a = p.parse_args()
    pairs = [(s.split("=")[0], s.split("=")[-1].split("/")[-1].upper()) for s in a.files]
    build(a.out, a.format, a.boot, a.mbr, pairs)
