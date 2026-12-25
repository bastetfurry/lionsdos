#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""MAN.DAT, the manual, from help/help.txt and help/man.txt:
mkman.py help.txt man.txt MAN.DAT

A command's page is its page of help.txt with what man.txt has for it behind;
the other pages of man.txt are whole. INDEX is made here, a line for each.

The file: 512 bytes, two for each code: a character and 0, or the two codes
it stands for (byte pair encoding). Then the index as in HELP.DAT, 13 bytes
for each name: the name filled up to 9 bytes with zeros, where its page begins
and its length (words); a zero byte ends it. Then the pages in these codes.
Read by utils/less.asm as MAN.COM."""
import collections, struct, sys, textwrap
from mkhelp import pages as help_pages


def pages(help_text, man_text):
    """[(names, lines)], the index not among them"""
    out = [(names, [", ".join(names), "", *page]) for names, page in help_pages(help_text)]
    by_name = {names[0]: page for names, page in out}
    used, page = set(), None
    for n, line in enumerate(man_text.splitlines(), 1):
        if line.startswith("#"):
            continue
        if len(line) > 79 or line != line.rstrip() or not line.isascii():
            raise SystemExit(f"man.txt:{n}: more than 79 characters, blanks at its end or not ASCII")
        if line.startswith("@") and line[1:2].isupper() and line[1:].replace(" ", "").isalnum() \
                and line not in ("@ECHO OFF", "@ECHO ON"):
            names = line[1:].split()
            if names[0] in used:
                raise SystemExit(f"man.txt:{n}: {names[0]} twice")
            used.add(names[0])
            page = by_name.get(names[0])
            if page is None:
                page = by_name[names[0]] = [", ".join(names), ""]
                out.append((names, page))
            else:
                page.append("")
            continue
        page.append(line)
    if missing := set(by_name) - used:
        raise SystemExit(f"man.txt: nothing on {sorted(missing)}")
    known = {name for names, _ in out for name in names}
    if any(len(name) > 8 for name in known):
        raise SystemExit("man.txt: a name of more than 8 characters")
    for names, page in out:
        for line in page:
            if line.startswith("SEE ALSO: ") and (bad := set(line[10:].split()) - known):
                raise SystemExit(f"man.txt: {names[0]}: SEE ALSO {bad}")
        if not page[-1]:
            raise SystemExit(f"man.txt: {names[0]}: an empty line at its end")
    return out


def index(all_pages, commands):
    def lines(some):
        for names, page in sorted(some):
            summary = page[2]                   # its first sentence
            if names[0] in commands:
                summary = " ".join(page[2:page.index("", 2)])
            yield f"  {names[0]:<10}" + textwrap.shorten(summary, 67, placeholder=" ...")
    return (["INDEX"],
            ["The manual of LionsDOS. MAN NAME shows a page, / searches, q leaves.", "",
             "New to DOS? MAN INTRO", "", "Files and subjects", "",
             *lines(p for p in all_pages if p[0][0] not in commands), "", "Commands", "",
             *lines(p for p in all_pages if p[0][0] in commands)])


def pack(texts):
    """The table (256 pairs) and the texts, as lists of codes"""
    free = [c for c in range(1, 256) if not any(c in t for t in texts)]
    table = {c: (c, 0) for c in range(256)}
    texts = [list(t) for t in texts]
    for code in free:
        count = collections.Counter()
        for t in texts:
            last = None                         # "aaa" has one pair, not two
            for pair in zip(t, t[1:]):
                if pair == last:
                    last = None
                    continue
                count[pair] += 1
                last = pair
        pair, n = max(count.items(), key=lambda item: (item[1], item[0]))
        if n < 3:
            break
        table[code] = pair
        for i, t in enumerate(texts):
            new, at = [], 0
            while at < len(t):
                if tuple(t[at:at + 2]) == pair:
                    new.append(code)
                    at += 2
                else:
                    new.append(t[at])
                    at += 1
            texts[i] = new
    return table, texts


def unpack(data, name):
    """A page of MAN.DAT as MAN.COM reads it; None if it has none"""
    at = 512
    while data[at]:
        entry, start, size = struct.unpack_from("<9sHH", data, at)
        if entry.rstrip(b"\0") == name.encode():
            def expand(code):
                first, second = data[2 * code], data[2 * code + 1]
                return bytes([first]) if not second else expand(first) + expand(second)
            return b"".join(map(expand, data[start:start + size]))
        at += 13
    return None


def build(help_text, man_text):
    all_pages = pages(help_text, man_text)
    commands = {names[0] for names, _ in help_pages(help_text)}
    all_pages.append(index(all_pages, commands))
    texts = ["".join(line + "\r\n" for line in page).encode("ascii") for _, page in all_pages]
    if max(map(len, texts)) > 0x7000:
        raise SystemExit("MAN.DAT: a page of more than 28 KB")
    table, codes = pack(texts)
    names = sorted((name, i) for i, (all_names, _) in enumerate(all_pages) for name in all_names)
    at = [512 + 13 * len(names) + 1]
    for code in codes:
        at.append(at[-1] + len(code))
    if at[-1] > 0xFFFF:
        raise SystemExit("MAN.DAT is larger than 64 KB")
    out = b"".join(bytes(table[c]) for c in range(256))
    out += b"".join(struct.pack("<9sHH", name.encode(), at[i], len(codes[i])) for name, i in names)
    return out + b"\0" + b"".join(map(bytes, codes))


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as h, open(sys.argv[2], encoding="ascii") as m:
        data = build(h.read(), m.read())
    with open(sys.argv[3], "wb") as f:
        f.write(data)
