#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""The time zones for NTPDATE: names as on Linux (Europe/Berlin) with their
rules as POSIX TZ strings (CET-1CEST,M3.5.0,M10.5.0/3).

  mktz.py --update [zoneinfo]   utils/tz.txt from the tz database, from the
                                footers of its TZif files (/usr/share/zoneinfo)
  mktz.py tz.txt TZ.DAT         the file NTPDATE reads

TZ.DAT: a byte, the number of rules, and the rules, each ending with 0. Then
the names in order, each as: how many characters it shares with the one
before (a byte), the rest, 0, and the number of its rule (a byte); 0FFh
ends them."""
import os, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TXT = ROOT / "utils" / "tz.txt"
SKIP = {"localtime", "posixrules", "Factory"}


def update(zoneinfo="/usr/share/zoneinfo"):
    zones = {}
    base = pathlib.Path(zoneinfo)
    for path in base.rglob("*"):
        name = path.relative_to(base).as_posix()
        if name.split("/")[0] in ("posix", "right") or name in SKIP or not path.is_file():
            continue
        data = path.read_bytes()
        if data[:4] != b"TZif":
            continue
        footer = data.rstrip(b"\n").rsplit(b"\n", 1)[-1].decode("ascii")
        if footer:
            zones[name] = footer
    version = "?"
    zi = base / "tzdata.zi"
    if zi.exists():
        m = re.match(r"# version (\S+)", zi.read_text())
        version = m.group(1) if m else version
    with open(TXT, "w") as out:
        out.write(f"# The tz database {version}: zone, POSIX TZ string. tools/mktz.py --update\n")
        for name in sorted(zones):
            out.write(f"{name}\t{zones[name]}\n")
    print(f"{TXT}: {len(zones)} zones, {len(set(zones.values()))} rules")


def build(txt, dat):
    zones = []
    for line in pathlib.Path(txt).read_text().splitlines():
        if line and not line.startswith("#"):
            name, rule = line.split("\t")
            if not re.fullmatch(r"[^,]+(,M\d+\.\d\.\d(/[-+]?\d+(:\d+)*)?){2}|[^,]+", rule):
                sys.exit(f"{txt}: {name}: only M rules: {rule}")
            zones.append((name, rule))
    rules = sorted(set(r for _, r in zones))
    assert len(rules) < 256
    out = bytearray([len(rules)])
    for r in rules:
        out += r.encode() + b"\0"
    last = ""
    for name, rule in sorted(zones):
        same = len(os.path.commonprefix([last, name]))
        out += bytes([same]) + name[same:].encode() + b"\0" + bytes([rules.index(rule)])
        last = name
    out.append(0xFF)
    pathlib.Path(dat).write_bytes(out)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--update"]:
        update(*sys.argv[2:])
    else:
        build(*sys.argv[1:])
