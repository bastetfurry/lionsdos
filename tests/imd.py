# SPDX-License-Identifier: GPL-3.0-only
"""ImageDisk (.IMD) diskette images with bad sectors, for the XT emulator:
its diskette controller reports a data (CRC) error for a sector marked bad,
as for a real diskette, and still hands over the data, as a real one does.
(A sector left out of its track would be "sector not found", but MartyPC
reads one as if it were there, without data, so there is no option for it.)"""

MODE_250K_MFM = 5           # 360 and 720 KB diskettes


def imd(raw, spt, heads=2, bad=(), mode=MODE_250K_MFM):
    """The image raw (sectors of 512 bytes) as an IMD file. bad: sectors as
    (cylinder, head, sector), the sector counted from 1."""
    out = bytearray(b"IMD 1.18: 01/01/2026 00:00:00\r\nLionsDOS test diskette\x1a")
    cylinders = len(raw) // (512 * spt * heads)
    for c in range(cylinders):
        for h in range(heads):
            sectors = range(1, spt + 1)
            out += bytes([mode, c, h, len(sectors), 2]) + bytes(sectors)
            for s in sectors:
                at = ((c * heads + h) * spt + s - 1) * 512
                out.append(5 if (c, h, s) in bad else 1)   # data with a CRC error
                out += raw[at:at + 512]
    return bytes(out)
