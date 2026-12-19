# SPDX-License-Identifier: GPL-3.0-only
"""Bad sectors, and sectors that a reread fixes, compared with MS-DOS 5.

BADSEC (tests/progs/badsec.asm) makes chosen sectors fail to read through
INT 13h, for good or a number of times, under either DOS: the kernel's
retries, the critical error question (and which answers it offers), the
second FAT, DISKCOPY and DISKCOMP. The critical error question is worded
otherwise in LionsDOS, so only its kind and the answer are compared. On
the XT, an ImageDisk image with a sector whose data has a CRC error goes
through the IBM XT's BIOS and diskette controller as a real one would."""
import pathlib, re, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt, B
from test_diskcopy import EL, READY, screen

BADSEC = B / "badsec.com"


def text(name, lines):
    """A text file: lines numbered, 66 bytes each, so 8 to a sector"""
    return b"".join(b"%s %02d " % (name, i) + b"abcdefghij" * 6 + b"\r\n"
                    for i in range(1, lines + 1))


def medium(path, kb, tmp):
    """T1 to T6 of a cluster (2 sectors) each, then BIG.TXT of 7 sectors.
    On 360 KB: Tn is at LBA 10 + 2n, side 1 of track 0, then track 1; BIG
    at LBA 24 to 30, from side 0 sector 7 of track 1."""
    path.write_bytes(bytes(kb * 1024))
    mt("mformat", str(path), "-f", str(kb), "-v", "BAD", "-N", "12345678", "::")
    for n in range(1, 7):
        f = tmp / f"T{n}.TXT"
        f.write_bytes(text(b"T%d" % n, 15))
        mt("mcopy", str(path), f, f"::T{n}.TXT")
    f = tmp / "BIG.TXT"
    f.write_bytes(text(b"L", 48))
    mt("mcopy", str(path), f, "::BIG.TXT")
    return f.read_bytes()


def questions(out):
    """The critical error questions a command asked and their answers, as
    "ARIF i" (Abort, Retry, Ignore, Fail? I) or "ARF a"."""
    return [("ARIF " if m[1] else "ARF ") + m[2].lower()
            for m in re.finditer(r"Abort, Retry, (Ignore, )?Fail\? ?(\w)", out.split("\n=====\n")[-1])]


def sectors(data, want):
    """Which sectors of a file are as they should be"""
    return [data[i:i + 512] == want[i:i + 512] for i in range(0, len(want), 512)]


class BadSectors(unittest.TestCase):
    def sides(self, kb, commands, extra=(), media=None):
        """The commands on both DOSes, with diskette B: (and others in
        media: names to sizes) made once; returns for each side what the
        commands printed and the diskettes afterwards."""
        results = {}
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            made = tmp / "made"
            made.mkdir()
            self.big = medium(made / "B.img", kb, made)
            for name, size in (media or {}).items():
                if name == "C":         # a copy of B:
                    (made / "C.img").write_bytes((made / "B.img").read_bytes())
                else:                   # unformatted
                    (made / f"{name}.img").write_bytes(bytes(size * 1024))
            el = made / "EL.BAT"
            el.write_bytes(EL)
            for which, boot in (("ms", reference.msdos), ("ours", reference.lionsdos)):
                side = tmp / which
                side.mkdir()
                disks = {}
                for img in made.glob("*.img"):
                    disks[img.stem] = side / img.name
                    disks[img.stem].write_bytes(img.read_bytes())
                tools = [BADSEC, el] + [t.upper() + ".COM" if which == "ms" else t for t in extra]
                image = boot(side, tools)
                out = reference.run(image, disks["B"], commands, timeout=120, snap=True,
                                    media=disks, ready=READY)
                disks["boot"] = image
                results[which] = (out, {n: p.read_bytes() for n, p in disks.items()})
        return results

    def test_reads(self):
        """FAT 1 bad: read from FAT 2. A sector failing twice: not a word.
        Failing 7 times: one question, then Retry reads it. Bad for good:
        Ignore is offered for file data. Ignore in a read of several
        sectors: MS-DOS loses the rest of the read, LionsDOS only the bad
        sector (our extension)."""
        commands = [
            "a:badsec 1 0 0 2 0 1 0 1 5 2 1 0 1 7 7 1 0 1 9 0 1 1 0 8 0",
            "dir",
            "type t1.txt",
            "type t2.txt|r",
            "type t3.txt|a",
            "copy big.txt a:\\x.txt|i",
            "copy t4.txt t9.txt",
        ]
        res = self.sides(360, commands)
        (ms, msdisks), (ours, ourdisks) = res["ms"], res["ours"]
        self.assertEqual(ours[1], ms[1])                # FAT 2: free space known
        for i, asked in ((2, []), (3, ["ARIF r"]), (4, ["ARIF a"]), (5, ["ARIF i"])):
            with self.subTest(command=commands[i]):
                self.assertEqual(questions(ms[i]), asked)
                self.assertEqual(questions(ours[i]), asked)
        for out in (ms, ours):
            self.assertIn("T1 15 ", out[2])
            self.assertIn("T2 15 ", out[3])
            self.assertIn("1 file(s) copied", out[6])
        for disks in (msdisks, ourdisks):               # the FATs alike again
            fat = disks["B"][512:512 * 3]
            self.assertEqual(fat, disks["B"][512 * 3:512 * 5])
        copied = {}
        with tempfile.TemporaryDirectory() as tmp:
            for which, disks in (("ms", msdisks), ("ours", ourdisks)):
                image = pathlib.Path(tmp) / f"{which}.img"
                image.write_bytes(disks["boot"])
                got = pathlib.Path(tmp) / f"{which}.txt"
                mt("mcopy", str(image), "::X.TXT", got)
                copied[which] = sectors(got.read_bytes(), self.big)
        self.assertEqual(copied["ms"], [True, False, False, False, False, False, True])
        self.assertEqual(copied["ours"], [True, False, True, True, True, True, True])

    def test_directory(self):
        """A bad sector of the root directory: no Ignore"""
        res = self.sides(360, ["a:badsec 1 0 0 6 0", "dir|a"])
        for which in res:
            self.assertEqual(questions(res[which][0][1]), ["ARF a"], which)

    def test_diskcopy(self):
        """A sector failing 4 times is copied; one bad for good is an
        unrecoverable read error, errorlevel 3, and MS-DOS loses the rest of
        its track on the copy, LionsDOS only that sector; DISKCOMP of it.
        From B: to A:, as BADSEC goes by drive, not by diskette."""
        commands = [
            "a:badsec 1 1 0 4 4", "diskcopy b: a:|@A=U|!<ret>|@A=boot|!n", "el",
            "a:badsec 1 1 0 4 0", "diskcopy b: a:|@A=V|!<ret>|@A=boot|!n", "el",
            "diskcomp b: a:|@A=C|!<ret>|@A=boot|!n", "el",
        ]
        res = self.sides(720, commands, extra=["diskcopy", "diskcomp"],
                         media={"U": 720, "V": 720, "C": 720})
        (ms, msdisks), (ours, ourdisks) = res["ms"], res["ours"]
        for command, want, got in zip(commands, ms, ours):
            with self.subTest(command=command):
                self.assertEqual(screen(got), screen(want))
        self.assertIn("level 0", ours[2])
        self.assertIn("Unrecoverable read error on drive B:", ours[4])
        self.assertIn("level 3", ours[5])
        self.assertIn("level 3", ours[7])
        source = ourdisks["B"]

        def lost(disk):
            return [i for i in range(1, len(source) // 512)    # (not the boot sector)
                    if disk[i * 512:i * 512 + 512] != source[i * 512:i * 512 + 512]]
        self.assertEqual(lost(msdisks["U"]), [])
        self.assertEqual(lost(ourdisks["U"]), [])
        self.assertEqual(lost(msdisks["V"]), [21, 22, 23, 24, 25, 26])
        self.assertEqual(lost(ourdisks["V"]), [21])


class OnTheXT(unittest.TestCase):
    """A sector with a CRC error, through the IBM XT's BIOS and MartyPC's
    diskette controller: the kernel's question, Ignore; DISKCOPY and
    DISKCOMP of a diskette with it."""
    def test_xt(self):
        from reference import build
        from vm import XT, keynames
        from imd import imd
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            big = tmp / "BIG.TXT"
            big.write_bytes(text(b"L", 48))
            el = tmp / "EL.BAT"
            el.write_bytes(EL)
            boot = tmp / "boot.img"
            build(boot, "360", B / "boot.bin", B / "mbr.bin",
                  [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
                   (B / "diskcopy.com", "DISKCOPY.COM"), (B / "diskcomp.com", "DISKCOMP.COM"),
                   (el, "EL.BAT"), (big, "BIG.TXT")])
            raw = boot.read_bytes()
            lba = raw.find(big.read_bytes()[:66]) // 512 + 2      # its third sector
            bad = imd(raw, 9, bad=[(lba // 18, lba // 9 % 2, lba % 9 + 1)])
            (tmp / "bad.imd").write_bytes(bad)
            (tmp / "blank.img").write_bytes(bytes(360 * 1024))

            with XT(str(tmp / "bad.imd"), "360k") as xt:
                answered = [None]

                def until(*ends):
                    for _ in range(900):
                        screen = xt.screen()
                        if screen.rstrip().endswith(ends) and screen != answered[0]:
                            return screen
                        xt.run(100)
                    self.fail(f"no {ends!r}:\n{xt.screen()}")

                def answer(end, key, disk=None):
                    answered[0] = until(end)    # a new question, not the last one
                    if disk:
                        xt.cmd(f"disk {disk}")
                    xt.run(500)                 # it empties the keyboard after asking
                    xt.type(keynames(key))

                xt.wait_for("A:\\>")
                xt.type(keynames("type big.txt\n"))
                self.assertIn("Abort, Retry, Ignore, Fail?", until("?"))
                xt.type(keynames("i"))
                self.assertIn("L 48 ", until("A:\\>"))

                for tool in ("diskcopy", "diskcomp"):
                    xt.type(keynames(f"cls\n{tool} a: a:\n"))
                    answer(". . .", "\n")
                    answer(". . .", "\n", tmp / "blank.img")
                    answer("?", "n", tmp / "bad.imd")
                    answered[0] = None
                    until("A:\\>")
                    xt.type(keynames("el\n"))
                    out = until("A:\\>")
                    side = "side" if tool == "diskcomp" else "Side"
                    self.assertIn(f"Unrecoverable read error on drive A:\n{side} "
                                  f"{lba // 9 % 2}, track {lba // 18}", out)
                    self.assertNotIn("Compare error", out)     # the data came through
                    self.assertIn("level 3", out)


if __name__ == "__main__":
    unittest.main()
