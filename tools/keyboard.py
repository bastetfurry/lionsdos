# SPDX-License-Identifier: GPL-3.0-only
"""KEYBOARD.SYS for KEYB: the keyboard layouts, for code pages 437 and 850.

    python3 tools/keyboard.py > build/keyboard.sys

A layout is written as the keys are printed, row by row, in Unicode. The
file:

    "LIONSK2", 1Ah, the number of tables, then for each: the code ("GR",
    "GRTANDY": 8 bytes, 0 after a shorter one), the code page (a word),
    where its table starts and its length (words); then the tables.

A table is what KEYB keeps in memory: a byte of flags (1: Caps Lock is a
Shift Lock, for every key), then 53 keys (scan codes 02h-35h and 56h) of 6
bytes each: the character without and with Shift (0: none), with Ctrl
(FFh: none), the scan code with Alt (0: none), the character with AltGr (0:
the BIOS's), and flags (1: Caps Lock shifts it, 2/4/8: the character without
Shift/with Shift/with AltGr is a dead key, 80h: not KEYB's key). Then the
dead keys: the accent, the number of pairs, pairs of a letter and the
letter with the accent; a 0 at the end.
"""
import struct, sys, unicodedata

# The keys in the order of the rows below: the row with the digits (with
# the key left of 1 first), QWERTY, ASDF (with the key right of it), the
# key left of Z (the 102nd) and ZXCV.
ROWS = [[0x29] + list(range(0x02, 0x0E)), list(range(0x10, 0x1C)),
        list(range(0x1E, 0x29)) + [0x2B], [0x56] + list(range(0x2C, 0x36))]
US_LETTERS = dict(zip("qwertyuiopasdfghjklzxcvbnm",
                      [0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1E, 0x1F,
                       0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x2C, 0x2D, 0x2E, 0x2F, 0x30,
                       0x31, 0x32]))
# Alt with a key that is not a letter: what an enhanced keyboard's BIOS gives
BIOS_ALT = {**{s: 0x76 + s for s in range(0x02, 0x0E)},
            **{s: s for s in (0x1A, 0x1B, 0x27, 0x28, 0x29, 0x2B, 0x33, 0x34, 0x35)}}
NOT_OURS = (0x0E, 0x0F, 0x1C, 0x1D, 0x2A)       # Backspace, Tab, Enter, Ctrl, Shift

# name: plain rows, shifted rows, AltGr, dead keys, Ctrl for keys other than
# letters, Caps Lock a Shift Lock; bios: keys left to the BIOS
LAYOUTS = {
    "US": dict(
        plain=["`1234567890-=", "qwertyuiop[]", "asdfghjkl;'\\", "\\zxcvbnm,./"],
        shift=["~!@#$%^&*()_+", "QWERTYUIOP{}", 'ASDFGHJKL:"|', "|ZXCVBNM<>?"],
        altgr={}, dead="", ctrl={0x03: 0, 0x07: 0x1E, 0x0C: 0x1F, 0x1A: 0x1B, 0x1B: 0x1D,
                                  0x2B: 0x1C}, lock=False),
    "UK": dict(
        plain=["`1234567890-=", "qwertyuiop[]", "asdfghjkl;'#", "\\zxcvbnm,./"],
        shift=['¬!"£$%^&*()_+', "QWERTYUIOP{}", "ASDFGHJKL:@~", "|ZXCVBNM<>?"],
        altgr={0x29: "¦"}, dead="", ctrl={0x03: 0, 0x07: 0x1E, 0x0C: 0x1F, 0x1A: 0x1B,
                                          0x1B: 0x1D, 0x29: 0x1C}, lock=False,
        # MS-DOS 5's for 850 has | and ¦ the other way round
        cp850=dict(shift={0x56: "¦"}, altgr={0x29: "|"})),
    "GR": dict(
        plain=["^1234567890ß´", "qwertzuiopü+", "asdfghjklöä#", "<yxcvbnm,.-"],
        shift=['°!"§$%&/()=?`', "QWERTZUIOPÜ*", "ASDFGHJKLÖÄ'", ">YXCVBNM;:_"],
        altgr={0x03: "²", 0x04: "³", 0x08: "{", 0x09: "[", 0x0A: "]", 0x0B: "}", 0x0C: "\\",
               0x10: "@", 0x1B: "~", 0x56: "|", 0x32: "µ"},
        dead="^´`", ctrl={0x03: 0, 0x07: 0x1E, 0x0C: 0x1C, 0x1A: 0x1B, 0x1B: 0x1D, 0x35: 0x1F},
        lock=True),
    "FR": dict(
        plain=["²&é\"'(-è_çà)=", "azertyuiop^$", "qsdfghjklmù*", "<wxcvbn,;:!"],
        shift=[" 1234567890°+", "AZERTYUIOP¨£", "QSDFGHJKLM%µ", ">WXCVBN?./§"],
        altgr={0x03: "~", 0x04: "#", 0x05: "{", 0x06: "[", 0x07: "|", 0x08: "`", 0x09: "\\",
               0x0A: "^", 0x0B: "@", 0x0C: "]", 0x0D: "}", 0x1B: "¤"},
        dead="^¨", ctrl={0x03: 0, 0x07: 0x1E, 0x09: 0x1C, 0x0D: 0x1F, 0x1A: 0x1B, 0x1B: 0x1D},
        lock=True),
}
# The German keyboard of the Tandy 1000 (as its KEYTGR.COM has it): Up and
# Left where a PC has ^ and #, the keypad's . where it has <. ^ # < > |
# with AltGr (Ctrl+Alt there) on 6, 3 and , . -; Tandy's own had them with
# Ctrl+Shift.
LAYOUTS["GRTANDY"] = dict(LAYOUTS["GR"], bios=(0x29, 0x2B, 0x56),
                          altgr={**LAYOUTS["GR"]["altgr"], 0x04: "#", 0x07: "^", 0x33: "<",
                                 0x34: ">", 0x35: "|"})
del LAYOUTS["GRTANDY"]["altgr"][0x56]

# what code page 437 has instead (as MS-DOS's layouts do)
CP437 = {"§": 0x15, "¶": 0x14, "³": 0xFC, "´": 0x27, "¨": 0xF9, "¦": 0xDD, "¤": ord("$")}
ACCENTS = {"^": "\u0302", "´": "\u0301", "`": "\u0300", "¨": "\u0308"}


def byte(c, cp):
    """A character in a code page, or None"""
    if cp == 437 and c in CP437:
        return CP437[c]
    try:
        b = c.encode(f"cp{cp}")
    except UnicodeEncodeError:
        return None
    return b[0] if b[0] >= 0x20 else None


def char(c, cp):
    """A key's character: 0 for none (a blank in the rows)"""
    return 0 if c in (None, " ") else byte(c, cp) or 0


def table(name, cp):
    lay = LAYOUTS[name]
    keys = {}
    other = lay.get(f"cp{cp}", {})
    for plain, shift, scans in zip(lay["plain"], lay["shift"], ROWS):
        for p, s, scan in zip(plain, shift, scans):
            keys[scan] = (p, other.get("shift", {}).get(scan, s))
    altgr = {**lay["altgr"], **other.get("altgr", {})}
    out = bytearray([1 if lay["lock"] else 0])
    for scan in list(range(0x02, 0x36)) + [0x56]:
        if scan not in keys or scan in lay.get("bios", ()):
            out += bytes([0, 0, 0xFF, 0, 0, 0x80])
            continue
        p, s = keys[scan]
        flags = 0
        letter = p.isalpha()
        if letter:
            flags |= 1
        if p in lay["dead"]:
            flags |= 2
        if s in lay["dead"]:
            flags |= 4
        a = altgr.get(scan)                     # (never a dead key here: FR's ^)
        if "a" <= p <= "z":
            ctrl, alt = ord(p) & 0x1F, US_LETTERS[p]
        else:
            ctrl = lay["ctrl"].get(scan, 0xFF)
            alt = 0 if scan in US_LETTERS.values() else BIOS_ALT.get(scan, 0)
        out += bytes([char(p, cp), char(s, cp), ctrl, alt, char(a, cp), flags])
    for accent in lay["dead"]:
        pairs = []
        for base in "aeiouAEIOU" + ("yY" if accent == "¨" else ""):   # (no ý)
            combined = unicodedata.normalize("NFC", base + ACCENTS[accent])
            if len(combined) == 1:
                b = byte(combined, cp)
                if b is not None:
                    pairs += [ord(base), b]
        out += bytes([byte(accent, cp), len(pairs) // 2]) + bytes(pairs)
    out.append(0)
    assert len(out) <= TABLE_MAX, (name, cp, len(out))
    return bytes(out)


TABLE_MAX = 400                         # KEYB's room for a table


def main():
    tables = [(name, cp, table(name, cp)) for name in LAYOUTS for cp in (437, 850)]
    head = b"LIONSK2\x1a" + bytes([len(tables)])
    pos = len(head) + 14 * len(tables)
    index, data = b"", b""
    for name, cp, t in tables:
        index += name.encode().ljust(8, b"\0") + struct.pack("<HHH", cp, pos + len(data), len(t))
        data += t
    sys.stdout.buffer.write(head + index + data)


if __name__ == "__main__":
    main()
