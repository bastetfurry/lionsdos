# SPDX-License-Identifier: GPL-3.0-only
"""EXE2BIN, compared with MS-DOS 5's: the same commands give the same
screens and the same files, byte for byte. The .EXE files have headers of
512 bytes, as LINK writes them: MS-DOS 5's EXE2BIN reads other headers
wrong (see Ours).

Left out of the comparison: the errorlevel (MS-DOS 5's: always 0; ours: 1
after an error), /? (our own words), images MS-DOS 5's turns into garbage
(a file shorter than its header says, a .COM smaller than 100h) and its
"Insufficient memory" for images close to 64 KB (ours takes up to
64 KB - 1)."""
import pathlib, struct, subprocess, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt, B
from test_dos import MSDOS5

MS = reference.MSTOOLS / "EXE2BIN.EXE"


def exe(cs=0, ip=0, ss=0, sp=0, relocs=(), size=0x40, hdr=32, maxalloc=0xFFFF, minalloc=0):
    """An .EXE file: hdr paragraphs of header, an image of size bytes"""
    img = bytes((i * 7 + 3) & 255 for i in range(size))
    total = hdr * 16 + len(img)
    h = struct.pack("<2s13H", b"MZ", total % 512, (total + 511) // 512, len(relocs), hdr,
                    minalloc, maxalloc, ss, sp, 0, ip, cs, 28, 0)
    for o, s in relocs:
        h += struct.pack("<HH", o, s)
    return h.ljust(hdr * 16, b"\0") + img


FILES = {
    "COM.EXE": exe(ip=0x100, size=0x130), "SAME.EXE": exe(ip=0x100, size=0x130),
    "BIN.EXE": exe(), "EXACT.EXE": exe(ip=0x100, size=0x100),
    "FIX.EXE": exe(relocs=[(2, 0), (0x10, 1)]), "FIX2.EXE": exe(relocs=[(2, 0)]),
    "FIX5.EXE": exe(relocs=[(0x3F, 0)]), "FIXOUT.EXE": exe(relocs=[(0x50, 0), (0, 0x1000)]),
    "MANY.EXE": exe(relocs=[(i * 2, 0) for i in range(150)], size=0x200),
    "COMFIX.EXE": exe(ip=0x100, size=0x130, relocs=[(0x102, 0)]),
    "IP10.EXE": exe(ip=0x10), "CS1.EXE": exe(cs=1), "SS.EXE": exe(ss=1),
    "SPONLY.EXE": exe(sp=0x10), "MAX0.EXE": exe(maxalloc=0, minalloc=0x10),
    "CS100.EXE": exe(cs=0x10, size=0x130), "CSF.EXE": exe(cs=0xFFF0, ip=0x100, size=0x130),
    "F000.EXE": exe(size=0xF000), "C10000.EXE": exe(ip=0x100, size=0x10000),
    "P0.EXE": exe(size=0x200), "H48.EXE": exe(hdr=64),
    "PLAIN.EXE": b"hello there, no header\r\n", "ZM.EXE": b"ZM" + exe()[2:],
    "COM.XYZ": exe(ip=0x100, size=0x130), "NOEXT": exe(ip=0x100, size=0x130),
}

COMMANDS = [
    "exe2bin", "exe2bin com", "exe2bin bin.exe", "exe2bin exact", "exe2bin p0", "exe2bin h48",
    "exe2bin fix|1234", "exe2bin fix2|xyz|5", "exe2bin fix5|ffff", "exe2bin fixout|1",
    "exe2bin many|a000", "exe2bin comfix", "exe2bin ip10", "exe2bin cs1", "exe2bin ss",
    "exe2bin sponly", "exe2bin max0", "exe2bin cs100", "exe2bin csf", "exe2bin f000",
    "exe2bin c10000", "exe2bin plain", "exe2bin zm", "exe2bin nothere", "exe2bin noext",
    "exe2bin com.xyz", "exe2bin com out", "exe2bin com x.com", "exe2bin com out2.",
    "exe2bin com b:\\", "exe2bin com b:", "exe2bin com c:\\x", "exe2bin com nodir\\x",
    "md d", "exe2bin com d", "exe2bin fix d\\|5", "exe2bin bin d\\y", "copy com.exe d\\c2.exe",
    "exe2bin d\\c2", "exe2bin same same.exe", "exe2bin com ro", "exe2bin com nul",
    "exe2bin /x com", "exe2bin com /x", "exe2bin *.exe", "exe2bin a b c", "exe2bin com.",
    "exe2bin d", "exe2bin a:com", "exe2bin com > o1.txt", "exe2bin ip10 > o2.txt",
    "exe2bin nothere > o3.txt", "exe2bin fix o4.bin > o4.txt|7", "exe2bin c10000 > o5.txt",
    "exe2bin com c:\\x > o6.txt", "exe2bin com ro > o7.txt", "exe2bin a b c > o8.txt",
    "exe2bin xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "exe2bin com d\\yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy", "dir /b d"]


def disk(path, files=FILES, fill=False):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    for name, data in files.items():
        f = path.with_name("x")
        f.write_bytes(data)
        mt("mcopy", str(path), f, "::" + name)
    f.write_bytes(b"old")
    mt("mcopy", str(path), f, "::RO.BIN")
    mt("mattrib", str(path), "+r", "::RO.BIN")
    if fill:                            # all but 2 KB taken
        out = subprocess.run(["mdir", "-i", str(path), "::"], capture_output=True,
                             text=True).stdout
        free = int(out.split("bytes free")[0].split("\n")[-1].replace(" ", ""))
        f.write_bytes(bytes(free - 2048))
        mt("mcopy", str(path), f, "::FILL.DAT")


def files(img):
    """Every file's path, attributes and bytes"""
    out = {}
    for line in reference.attributes(img):
        name = line.split("::", 1)[1]
        data = subprocess.run(["mtype", "-i", str(img), "::" + name],
                              capture_output=True).stdout
        out[name] = (line, data)
    return out


@unittest.skipUnless(MSDOS5.exists() and MS.exists(), "no MS-DOS 5 EXE2BIN")
class Exe2bin(unittest.TestCase):
    def test_convert(self):
        reference.compare(self, disk, COMMANDS[:COMMANDS.index("exe2bin nothere")], [MS],
                          ["exe2bin"], state=files)

    def test_names(self):
        reference.compare(self, disk, COMMANDS[COMMANDS.index("exe2bin nothere"):], [MS],
                          ["exe2bin"], state=files)

    def test_full(self):
        """No room for the output: a message, and no file left"""
        reference.compare(self, lambda p: disk(p, {"F000.EXE": exe(size=0xF000)}, fill=True),
                          ["exe2bin f000", "dir /b", "exe2bin f000 > o.txt"], [MS], ["exe2bin"],
                          state=files)


class Ours(unittest.TestCase):
    def run_ours(self, commands, given):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            img = tmp / "work.img"
            disk(img, given)
            out = reference.run(reference.lionsdos(tmp, ["exe2bin"]), img, commands)
            return out, {k: v[1] for k, v in files(img).items()}

    def test_ours(self):
        small = exe(hdr=2, relocs=[(4, 0)])
        trunc = exe(ip=0x100, size=0x130)[:0x200 + 0x80]
        out, got = self.run_ours(
            ["exe2bin /?", "exe2bin small|10", "exe2bin trunc", "exe2bin tiny", "exe2bin ffff",
             "exe2bin com", "if errorlevel 1 echo one", "exe2bin ip10",
             "if errorlevel 1 echo one", "exe2bin fix < empty.txt", "if errorlevel 1 echo one",
             "dir /b *.bin"],
            {"SMALL.EXE": small, "TRUNC.EXE": trunc, "TINY.EXE": exe(ip=0x100, size=0x80),
             "FFFF.EXE": exe(size=0xFFFF), "COM.EXE": FILES["COM.EXE"],
             "IP10.EXE": FILES["IP10.EXE"], "FIX.EXE": FILES["FIX.EXE"], "EMPTY.TXT": b""})
        self.assertIn("EXE2BIN [drive:][path]input [[drive:][path]output]", out[0])
        img = bytearray(small[0x20:])                          # a header of 32 bytes
        img[4:6] = struct.pack("<H", (struct.unpack_from("<H", img, 4)[0] + 0x10) & 0xFFFF)
        self.assertEqual(got["/SMALL.BIN"], bytes(img))
        self.assertEqual(out[2], "File cannot be converted")
        self.assertEqual(out[3], "File cannot be converted")
        self.assertEqual(got["/FFFF.BIN"], exe(size=0xFFFF)[0x200:])
        self.assertEqual(out[6], "")                            # errorlevel 0
        self.assertEqual(out[8], "one")
        self.assertEqual(out[10], "one")                        # input ended
        self.assertNotIn("/FIX.BIN", got)

    def test_small(self):
        self.assertLess((B / "exe2bin.com").stat().st_size, 2048)   # MS-DOS 5's: 8,424


if __name__ == "__main__":
    unittest.main()
