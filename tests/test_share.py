# SPDX-License-Identifier: GPL-3.0-only
"""File sharing and locking with SHARE: SHARETST's steps (sharing modes,
locks, INT 24h, a child's locks) on MS-DOS 5 and on us, without SHARE and
with MS-DOS 5's SHARE.EXE, which then works in our kernel through the
hooks at 90h of the DOS segment as in MS-DOS's. Windows for Workgroups'
VSHARE.386 uses the same hooks (checked by hand, the Windows images are
not part of the tests).

SHARE.EXE is SHARE.EX_ of MS-DOS 5's diskette, expanded here.
"""
import concurrent.futures, pathlib, tempfile, unittest
import reference
from reference import B, mt
from test_dos import MSDOS5
from test_others import disk

STEPS = ["a:sharetst", "a:share", "a:sharetst"]


def expand(packed):
    """An SZDD file (COMPRESS.EXE's, as MS-DOS's *.EX_): its bytes."""
    assert packed[:8] == b"SZDD\x88\xf0\x27\x33", "not an SZDD file"
    size = int.from_bytes(packed[10:14], "little")
    window, pos, out, i = bytearray(b" " * 4096), 4096 - 16, bytearray(), 14
    while i < len(packed) and len(out) < size:
        flags = packed[i]
        i += 1
        for bit in range(8):
            if i >= len(packed):
                break
            if flags & 1 << bit:            # a byte as it is
                chunk = packed[i:i + 1]
                i += 1
            else:                           # 3 to 18 bytes from the window
                at = packed[i] | (packed[i + 1] & 0xF0) << 4
                chunk = bytearray()
                for k in range((packed[i + 1] & 15) + 3):
                    chunk.append(window[(at + k) & 4095])
                    window[pos] = chunk[-1]     # a run may repeat itself
                    pos = (pos + 1) & 4095
                i += 2
                out += chunk
                continue
            out += chunk
            window[pos] = chunk[0]
            pos = (pos + 1) & 4095
    return bytes(out[:size])


def share(tmp):
    """SHARE.EXE of MS-DOS 5, from its diskette."""
    packed = tmp / "SHARE.EX_"
    mt("mcopy", str(MSDOS5), "::SHARE.EX_", packed)
    exe = tmp / "SHARE.EXE"
    exe.write_bytes(expand(packed.read_bytes()))
    return exe


def run(which):
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        tools = [B / "sharetst.com", share(tmp)]
        boot = (reference.msdos if which == "ms" else reference.lionsdos)(tmp, tools)
        work = tmp / "work.img"
        disk(work)
        return reference.run(boot, work, STEPS, timeout=60)


@unittest.skipUnless(MSDOS5.exists(), f"no MS-DOS 5 at {MSDOS5}")
class Share(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            cls.ms, cls.ours = pool.map(run, ["ms", "ours"])

    def test_without(self):
        """No SHARE: modes are not enforced (an open file can be deleted,
        and then is not there for the rest)."""
        self.assertIn("delete: 0000", self.ours[0])
        self.assertEqual(self.ours[0], self.ms[0])

    def test_share_exe(self):
        """MS-DOS 5's SHARE.EXE loads on us, and every step comes out as
        on MS-DOS 5 with it."""
        self.assertEqual(self.ours[1], self.ms[1])
        self.assertIn("lock 4,4: 0000", self.ours[2])
        self.assertEqual(self.ours[2], self.ms[2])


if __name__ == "__main__":
    unittest.main()
