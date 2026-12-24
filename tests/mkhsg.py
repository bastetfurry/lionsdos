# SPDX-License-Identifier: GPL-3.0-only
"""A High Sierra CD image (the 1986 draft before ISO 9660) from a directory:
names as they are (8.3, upper case), ";1" behind files. The layout: the
volume descriptor at sector 16, its terminator, the path tables (L, M), the
directories, the files."""
import pathlib, struct, sys, time

SECTOR = 2048


def both32(n):
    return struct.pack("<I", n) + struct.pack(">I", n)


def both16(n):
    return struct.pack("<H", n) + struct.pack(">H", n)


def record(name, extent, size, isdir, when):
    """A directory record: High Sierra's date is 6 bytes, the flags at 24"""
    rec = bytearray(33)
    rec[2:10] = both32(extent)
    rec[10:18] = both32(size)
    rec[18:24] = bytes([when.tm_year - 1900, when.tm_mon, when.tm_mday,
                        when.tm_hour, when.tm_min, when.tm_sec])
    rec[24] = 2 if isdir else 0
    rec[28:32] = both16(1)
    rec[32] = len(name)
    rec += name
    if len(rec) % 2:
        rec += b"\0"
    rec[0] = len(rec)
    return bytes(rec)


def sectors(n):
    return (n + SECTOR - 1) // SECTOR


def make(src, out, label):
    src = pathlib.Path(src)
    when = time.localtime(1700000000)
    dirs = [src]                                # breadth first, as path tables are
    for d in dirs:
        dirs += sorted(p for p in d.iterdir() if p.is_dir())
    entries = {d: sorted(d.iterdir(), key=lambda p: p.name) for d in dirs}
    def dirsize(d):                             # records don't cross sectors
        size, used = SECTOR, 34 * 2
        for p in entries[d]:
            n = len(record(p.name.encode() + (b"" if p.is_dir() else b";1"), 0, 0, 0, when))
            if used + n > SECTOR:
                size, used = size + SECTOR, 0
            used += n
        return size
    nxt = 20
    where = {}
    for d in dirs:
        where[d] = (nxt, dirsize(d))
        nxt += sectors(where[d][1])
    for d in dirs:
        for p in entries[d]:
            if p.is_file():
                where[p] = (nxt, p.stat().st_size)
                nxt += max(1, sectors(p.stat().st_size))
    total = nxt
    image = bytearray(total * SECTOR)

    def put(sector, data):
        image[sector * SECTOR:sector * SECTOR + len(data)] = data

    def table(fmt):
        t = b""
        for i, d in enumerate(dirs):
            name = b"\0" if d == src else d.name.encode()
            parent = 1 if d == src else dirs.index(d.parent) + 1
            t += struct.pack(fmt[0] + "IBBH", where[d][0], 0, len(name), parent) + name
            if len(name) % 2:
                t += b"\0"
        return t
    ltable, mtable = table("<"), table(">")
    put(18, ltable)
    put(19, mtable)
    for d in dirs:
        parent = d.parent if d != src else src
        data = bytearray(record(b"\0", *where[d], True, when) + record(b"\1", *where[parent], True, when))
        for p in entries[d]:
            name = p.name.encode() + (b"" if p.is_dir() else b";1")
            rec = record(name, *where[p], p.is_dir(), when)
            if len(data) % SECTOR + len(rec) > SECTOR:
                data += bytes(SECTOR - len(data) % SECTOR)
            data += rec
        put(where[d][0], data)
        for p in entries[d]:
            if p.is_file():
                put(where[p][0], p.read_bytes())
    vd = bytearray(SECTOR)
    vd[0:8] = both32(16)
    vd[8] = 1
    vd[9:14] = b"CDROM"
    vd[14] = 1
    vd[16:48] = b"LIONSDOS".ljust(32)
    vd[48:80] = label.encode().ljust(32)
    vd[88:96] = both32(total)
    vd[128:132] = both16(1)
    vd[132:136] = both16(1)
    vd[136:140] = both16(SECTOR)
    vd[140:148] = both32(len(ltable))
    vd[148:152] = struct.pack("<I", 18)
    vd[164:168] = struct.pack(">I", 19)
    vd[180:214] = record(b"\0", *where[src], True, when)
    for o in 214, 342, 470, 598:                # volume set, publisher, preparer, application
        vd[o:o + 128] = b" " * 128
    vd[726:758] = b"CPYRIGHT.TXT".ljust(32)
    vd[758:790] = b"ABSTRACT.TXT".ljust(32)
    for o in 790, 806, 822, 838:                # the dates: none
        vd[o:o + 16] = b"0" * 16
    vd[854] = 1
    put(16, vd)
    term = bytearray(SECTOR)
    term[0:8] = both32(17)
    term[8] = 0xFF
    term[9:14] = b"CDROM"
    term[14] = 1
    put(17, term)
    pathlib.Path(out).write_bytes(image)


if __name__ == "__main__":
    make(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "HIGHSIERRA")
