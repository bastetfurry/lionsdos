#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""HELP.DAT, what /? prints, from help/help.txt: mkhelp.py help.txt HELP.DAT

First the index, 13 bytes for each name: the name (at most 8 capitals, filled
up to 9 bytes with zeros), where its page begins and its length (words). A
zero byte ends it. Then the pages, plain text with CR LF. Read by
utils/help.inc and command/help.asm."""
import struct, sys


def pages(text):
    """[(names, page)] from help.txt"""
    out = []
    for n, line in enumerate(text.splitlines(), 1):
        if line.startswith("#"):
            continue
        if line.startswith("@"):
            out.append((line[1:].split(), []))
            continue
        if len(line) > 79 or line != line.rstrip():
            raise SystemExit(f"help.txt:{n}: longer than 79 characters, or blanks at its end")
        out[-1][1].append(line)
    for names, page in out:
        if len(page) > 23 or not page[0] or not page[-1]:
            raise SystemExit(f"help.txt: {names[0]}: more than 23 lines, or an empty one at an end")
        if any(len(name) > 8 or name != name.upper() for name in names):
            raise SystemExit(f"help.txt: {names}: at most 8 capitals")
    return out


def build(text):
    all_pages = pages(text)
    at = 13 * sum(len(names) for names, _ in all_pages) + 1
    index, body = b"", b""
    for names, page in all_pages:
        data = "".join(line + "\r\n" for line in page).encode("cp437")
        for name in names:
            index += struct.pack("<9sHH", name.encode(), at + len(body), len(data))
        body += data
    data = index + b"\0" + body
    if len(data) > 0xFFFF:
        raise SystemExit("HELP.DAT is larger than 64 KB")
    return data


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as f:
        data = build(f.read())
    with open(sys.argv[2], "wb") as f:
        f.write(data)
