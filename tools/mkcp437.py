#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""utils/cp437.inc: what of Unicode the PC's character set (code page 437)
shows, for the terminal (utils/vt.inc): the characters (words, in order),
then their bytes; what has no byte of its own gets one that looks alike:
heavy and double lines as the light ones, letters without their accents.

  mkcp437.py > utils/cp437.inc"""
import unicodedata

# The PC's pictures for 01h to 1Fh and 7Fh, which the codec calls controls
LOW = "☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼"
EXTRA = {"‘": "'", "’": "'", "‚": ",", "“": '"', "”": '"', "„": '"', "–": "-", "—": "-",
         "…": ".", "‹": "<", "›": ">", "€": "E", "™": "T", "©": "c", "®": "r", "×": "x",
         "¦": "|", "¨": '"', "´": "'", "¸": ",", "¯": "-", "¹": "1", "³": "3", "¾": "?",
         "¤": "☼", "‐": "-", "−": "-", "✓": "√", "⌂": "⌂", "▪": "■", "●": "○", "◆": "♦",
         "╭": "┌", "╮": "┐", "╯": "┘", "╰": "└", "╱": "/", "╲": "\\", "╳": "X"}


def byte(ch):
    """The byte for ch, or None"""
    if ch in LOW:
        return LOW.index(ch) + 1
    if ch == "⌂":
        return 0x7F
    try:
        b = ch.encode("cp437")
        return b[0] if len(b) == 1 and (b[0] >= 0x80) else None
    except UnicodeEncodeError:
        return None


def alike(ch):
    """A byte that looks like ch, or None"""
    if ch in EXTRA:
        return byte(EXTRA[ch]) or ord(EXTRA[ch])
    name = unicodedata.name(ch, "")
    if name.startswith("BOX DRAWINGS"):
        for a, b in (("HEAVY", "LIGHT"), ("DOUBLE DASH", "LIGHT"), ("TRIPLE DASH", "LIGHT"),
                     ("QUADRUPLE DASH", "LIGHT")):
            name = name.replace(a, b)
        try:
            return byte(unicodedata.lookup(name))
        except KeyError:
            pass
        parts = name.split()                    # mixed: LIGHT UP AND HEAVY DOWN
        light = " ".join(p for p in parts if p not in ("HEAVY", "LIGHT"))
        for guess in (light.replace("DRAWINGS", "DRAWINGS LIGHT", 1),):
            try:
                return byte(unicodedata.lookup(guess))
            except KeyError:
                pass
        return None
    base = unicodedata.normalize("NFD", ch)[0]
    if base != ch and base.isascii():
        return ord(base)
    return None


def main():
    pairs = {}
    for cp in range(0xA0, 0x10000):
        ch = chr(cp)
        if 0xD800 <= cp < 0xE000:
            continue
        near = cp < 0x180 or 0x2500 <= cp < 0x25A0 or ch in EXTRA    # (size)
        b = byte(ch) or (alike(ch) if near else None)
        if b:
            pairs[cp] = b
    for ch in LOW:
        pairs[ord(ch)] = byte(ch)
    print("; Made by tools/mkcp437.py: Unicode to code page 437, the characters,")
    print("; then their bytes")
    items = sorted(pairs.items())
    print(f"CP437N  equ     {len(items)}")
    print("unicode:")
    for i in range(0, len(items), 8):
        print("        dw      " + ", ".join(f"0x{cp:04X}" for cp, _ in items[i:i + 8]))
    print("cp437:")
    for i in range(0, len(items), 12):
        print("        db      " + ", ".join(f"0x{b:02X}" for _, b in items[i:i + 12]))


if __name__ == "__main__":
    main()
