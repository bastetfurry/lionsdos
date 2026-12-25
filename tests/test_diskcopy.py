# SPDX-License-Identifier: GPL-3.0-only
"""DISKCOPY and DISKCOMP, compared with MS-DOS 5's: the same commands,
answers and diskette swaps give the same screens, errorlevels and
diskettes. Then our extension, disk image files."""
import hashlib, pathlib, re, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt

TOOLS = ["DISKCOPY.COM", "DISKCOMP.COM"]
EL = b"@echo off\r\n" + b"".join(
    b"if errorlevel %d if not errorlevel %d echo level %d\r\n" % (n, n + 1, n)
    for n in range(9))


def formatted(path, kb, label, files=()):
    path.write_bytes(bytes(kb * 1024))
    mt("mformat", str(path), "-f", str(kb), "-v", label, "-N", "12345678", "::")
    for i, size in enumerate(files):
        f = path.with_name(f"{path.stem}_{i}.bin")
        f.write_bytes(bytes((i * 7 + n * 13) & 255 for n in range(size)))
        mt("mcopy", str(path), f, f"::F{i}.BIN")


MEDIA = {
    "S360": lambda p: formatted(p, 360, "SOURCE", [5000, 40000, 120000]),
    "T360": lambda p: formatted(p, 360, "SOURCE", [5000, 40000, 120001]),
    "D360": lambda p: formatted(p, 360, "TARGET"),
    "U360": lambda p: p.write_bytes(bytes(360 * 1024)),
    "S720": lambda p: formatted(p, 720, "BIG", [300000, 200000]),
    "D720": lambda p: formatted(p, 720, "TARGET"),
    "T720": lambda p: formatted(p, 720, "BIG", [300000, 200001]),
}


READY = r"(\. \. \.|\?)$"            # a key to press, a question


def serialless(data):
    """A diskette with the serial number in its boot sector left out"""
    if len(data) > 512 and data[38] == 0x29:
        data = data[:39] + data[43:]
    return hashlib.md5(data).hexdigest()


def screen(text):
    return re.sub(r"(Volume Serial Number is )\w{4}-\w{4}", r"\1XXXX-XXXX", text)


def side(tmp, names, boot, made=None):
    """A system diskette and the media for one side: made anew, or copies
    of those made for the other side (to have the same dates)"""
    tmp.mkdir()
    media = {}
    for name in names:
        media[name] = tmp / f"{name}.img"
        if made:
            media[name].write_bytes(made[name].read_bytes())
        else:
            MEDIA[name](media[name])
    el = tmp / "EL.BAT"
    el.write_bytes(EL)
    return boot(tmp, el), media


class DiskCopy(unittest.TestCase):
    maxDiff = None
    def compare(self, start, commands, names=tuple(MEDIA)):
        """start: the diskette in B: to begin with"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            results, made = [], None
            for which, boot in (
                    ("ms", lambda t, el: reference.msdos(t, TOOLS + [el])),
                    ("ours", lambda t, el: reference.lionsdos(t, ["diskcopy", "diskcomp", el]))):
                image, media = side(tmp / which, names, boot, made)
                made = made or {n: tmp / f"{n}.orig" for n in media}
                for n, p in media.items():
                    if not made[n].exists():
                        made[n].write_bytes(p.read_bytes())
                out = reference.run(image, media[start], commands, timeout=120,
                                    snap=True, media=media, ready=READY)
                results.append(([screen(o) for o in out],
                                {n: serialless(p.read_bytes()) for n, p in media.items()}))
            (want, wdisks), (got, gdisks) = results
            for command, w, g in zip(commands, want, got):
                with self.subTest(command=command):
                    self.assertEqual(g, w)
            self.assertEqual(gdisks, wdisks)

    def test_copy(self):
        """One drive: onto a formatted diskette, an unformatted one, one of
        another format; /1 /V; no drives named; two passes for 720 KB."""
        self.compare("S360", [
            "diskcopy b: b:|!<ret>|@B=D360|!<ret>|!n", "el",
            "diskcopy b: b:|@B=S360|!<ret>|@B=U360|!<ret>|!n", "el",
            "diskcopy b: b: /1 /v|@B=S360|!<ret>|@B=D720|!<ret>|!n",
            "diskcopy|@B=S720|!<ret>|@B=D720|!<ret>|@B=S720|!<ret>|@B=D720|!<ret>|!n",
        ])

    def test_trouble(self):
        """Write protection, an empty drive, an unformatted source, copying
        another, bad drives and parameters."""
        self.compare("S360", [
            "diskcopy b: b:|!<ret>|@B=D360:ro|!<ret>|@B=D360|!<ret>|!n", "el",
            "diskcopy b:|@B=-|!<ret>|@B=S360|!y|!<ret>|@B=D360|!<ret>|!n", "el",
            "diskcopy b: b:|@B=U360|!<ret>|@B=D360|!<ret>|@B=S360|!n", "el",
            "diskcopy b: b:|@B=S360|!<ret>|@B=D360|!<ret>|!y|!<ret>|@B=U360|!<ret>|!n",
            "diskcopy b: c:", "el",
            "diskcopy b: z:",
        ])

    def test_two_drives(self):
        """A: and B:, the system diskette taken out of A: and put back"""
        self.compare("D720", [
            "diskcopy a: b:|@A=S720|!<ret>|@A=boot|!n", "el",
            "diskcomp a: b:|@A=S720|!<ret>|@A=boot|!n", "el",
            "diskcomp a: b:|@A=T720|!<ret>|@A=boot|!n", "el",
        ])

    def test_compare(self):
        """The same, different, of another format; /1 /8; and again"""
        self.compare("S360", [
            "diskcomp b: b:|!<ret>|!<ret>|!n", "el",
            "diskcomp b: b:|!<ret>|@B=T360|!<ret>|!n", "el",
            "diskcomp|@B=S360|!<ret>|@B=S720|!<ret>|!n", "el",
            "diskcomp b: b: /1 /8|@B=S360|!<ret>|@B=T360|!<ret>|!y|!<ret>|!<ret>|!n",
            "diskcomp b: c:", "el",
        ])


class Images(unittest.TestCase):
    """Our extension: disk image files on either side"""
    def test_images(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            image, media = side(tmp / "ours", ["S360", "U360", "S720"],
                                lambda t, el: reference.lionsdos(t, ["diskcopy", "diskcomp", el]))
            source = media["S360"].read_bytes()
            out = reference.run(image, media["S360"], [
                "diskcopy b: a:\\s.img|!<ret>|!n", "el",
                "diskcomp a:\\s.img b:|!<ret>|!n", "el",
                "diskcopy a:\\s.img b:|@B=U360|!<ret>|!n", "el",
                "diskcomp a:\\s.img b:|@B=S720|!<ret>|!n", "el",
                "diskcopy b: b:\\x.img",
                "diskcopy a:\\none.img b:|!n", "el",
                "diskcopy a:\\s.img a:s.img", "el",
            ], timeout=120, media=media, ready=READY)
            self.assertIn("Insert SOURCE diskette in drive B:", out[0])
            self.assertNotIn("TARGET", out[0])
            self.assertIn("Copying 40 tracks", out[0])
            self.assertIn("level 0", out[1])
            self.assertNotIn("FIRST", out[2])
            self.assertIn("Insert SECOND diskette in drive B:", out[2])
            self.assertIn("Compare OK", out[2])
            self.assertIn("level 0", out[3])
            self.assertIn("Formatting while copying", out[4])
            self.assertNotIn("Serial", out[4])
            self.assertIn("level 0", out[5])
            self.assertIn("Drive types or diskette types", out[6])
            self.assertIn("level 4", out[7])
            self.assertIn("The image file is on the diskette drive", out[8])
            self.assertIn("Cannot open A:\\NONE.IMG", out[9])
            self.assertNotIn("Insert", out[9])
            self.assertIn("level 3", out[10])
            self.assertIn("The source and the target are one file", out[11])   # (ours)
            self.assertIn("level 4", out[12])
            self.assertEqual(media["U360"].read_bytes(), source)
            copy = tmp / "s.img"
            mt("mcopy", str(image), "::S.IMG", copy)
            self.assertEqual(copy.read_bytes(), source)


class OnTheXT(unittest.TestCase):
    """The IBM XT's BIOS (no media types to set, its own diskette table) and
    its 8088: a copy onto an unformatted diskette, then compared"""
    def test_xt(self):
        from reference import build, B
        from vm import XT, keynames
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = tmp / "boot.img"
            build(boot, "360", B / "boot.bin", B / "mbr.bin",
                  [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                   (B / "diskcopy.com", "DISKCOPY.COM"), (B / "diskcomp.com", "DISKCOMP.COM")])
            for name in ("S360", "U360"):
                MEDIA[name](tmp / f"{name}.img")

            with XT(str(boot), "360k") as xt:
                answered = [None]               # the screen the last key answered

                def until(end):
                    for _ in range(600):
                        screen = xt.screen()
                        if screen.rstrip().endswith(end) and screen != answered[0]:
                            return screen
                        xt.run(100)
                    self.fail(f"no {end!r}:\n{xt.screen()}")

                def answer(end, disk, key):
                    answered[0] = until(end)    # a new question, not the last one
                    xt.cmd(f"disk {disk}")      # (kept by the XT as it is left)
                    xt.run(500)                 # it empties the keyboard after asking
                    xt.type(keynames(key))

                xt.wait_for("A:\\>")
                for tool, said in (("diskcopy", "Formatting while copying"),
                                   ("diskcomp", "Compare OK")):
                    xt.type(keynames(f"cls\n{tool} a: a:\n"))
                    answer(". . .", tmp / "S360.img", "\n")
                    answer(". . .", tmp / "U360.img", "\n")
                    answer("?", boot, "n")
                    self.assertIn(said, until("A:\\>"))


if __name__ == "__main__":
    unittest.main()
