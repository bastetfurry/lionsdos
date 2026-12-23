# SPDX-License-Identifier: GPL-3.0-only
"""Other DOSes as references next to MS-DOS 5: FreeDOS 1.4 and DR DOS 6.0.

Where the DOSes differ (docs/COMPATIBILITY.md calls these quirks), each one is
checked for what is written there, so the table stays true. And our MEM on
FreeDOS's kernel, whose memory blocks are laid out differently.

The diskettes are testprograms/freedos14.img (FreeDOS 1.4's 720k
x86BOOT.img) and testprograms/drdos6.img (DR DOS 6.0's system diskette);
a test leaves out a DOS whose diskette is missing.
"""
import concurrent.futures, pathlib, re, tempfile, unittest
import reference
from reference import B, mt
from test_dos import MSDOS5

SYSTEMS = {"ms": (MSDOS5, reference.msdos), "ours": (B / "lionsdos.sys", reference.lionsdos),
           "fd": (reference.FREEDOS, reference.freedos), "dr": (reference.DRDOS6, reference.drdos)}


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "::")
    (path.parent / "A.TXT").write_bytes(b"hello\r\n")
    mt("mcopy", str(path), path.parent / "A.TXT", "::A.TXT")


def run(which, commands, tools=(), autoexec=None):
    """The commands on B: under one DOS, started with autoexec (bytes) as
    its AUTOEXEC.BAT if given."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        boot = SYSTEMS[which][1](tmp, list(tools))
        if autoexec is not None:
            bat = tmp / "AUTOEXEC.BAT"
            bat.write_bytes(autoexec)
            mt("mcopy", str(boot), "-o", bat, "::AUTOEXEC.BAT")
        work = tmp / "work.img"
        disk(work)
        return reference.run(boot, work, commands, timeout=60)


def present():
    return [name for name, (image, _) in SYSTEMS.items() if image.exists()]


class Quirks(unittest.TestCase):
    def test_pipe_redirection(self):
        """> in front of a pipe: MS-DOS and FreeDOS send it to the pipe's
        last command, DR DOS ignores it, we give it to its own command."""
        want = {"ms": ("", "piped"), "fd": ("", "piped"),
                "dr": ("piped", "hello"), "ours": ("piped", "")}
        commands = ["echo x > a.txt | echo piped", "type a.txt"]
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            got = dict(zip(present(), pool.map(lambda w: run(w, commands), present())))
        for which, out in got.items():
            with self.subTest(dos=which):
                self.assertEqual(tuple(out), want[which])

    def test_first_environment(self):
        """Without PATH in AUTOEXEC.BAT: MS-DOS and we start with an empty
        PATH=, FreeDOS with PATH=., DR DOS with none."""
        want = {"ms": "PATH=", "ours": "PATH=", "fd": "PATH=.", "dr": None}
        bat = b"@echo off\r\nprompt $p$g\r\n"
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            got = dict(zip(present(), pool.map(lambda w: run(w, ["set"], autoexec=bat), present())))
        for which, (out,) in got.items():
            with self.subTest(dos=which):
                paths = [line for line in out.splitlines() if line.startswith("PATH=")]
                self.assertEqual(paths, [want[which]] if want[which] else [], out)


@unittest.skipUnless(reference.FREEDOS.exists(), f"no FreeDOS at {reference.FREEDOS}")
class FreeDOS(unittest.TestCase):
    def test_mem(self):
        """Our MEM on FreeDOS's memory: the blocks add up, and it finds as
        much free as FreeDOS's own MEM."""
        ours, theirs = run("fd", ["a:mem /v", "a:\\freedos\\bin\\mem"], [B / "mem.com"])
        parts, totals = ours.split("Bytes\n")[1].split("\n\n")[:2]
        sizes = [int(line.split()[0]) for line in parts.splitlines()]
        self.assertEqual(sum(sizes), int(totals.split()[0]), ours)
        self.assertIn("COMMAND   program", parts)
        free = re.search(r"(\d+)  free, (\d+) KB", totals)
        conventional = re.search(r"Conventional +(\d+)K +(\d+)K +(\d+)K", theirs)
        self.assertEqual(free.group(2), conventional.group(3), (ours, theirs))


if __name__ == "__main__":
    unittest.main()
