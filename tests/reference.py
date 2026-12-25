# SPDX-License-Identifier: GPL-3.0-only
"""Run the same commands on MS-DOS 5 and on LionsDOS, and compare.

Each system starts from its own diskette in A:, with the prompt $P$G. The
disk to work on is in B:, a copy for each system, and the commands run on
it. What each command printed (the text between it and the next prompt)
and what the disk holds afterwards can be compared.

MS-DOS 5's tools come from testprograms/dos5drv (never in git).
"""
import concurrent.futures, pathlib, re, shutil, subprocess, sys, tempfile, time
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from mkimage import build, mt
from vm import VM, keynames
from test_dos import MSDOS5
B = ROOT / "build"
MSTOOLS = ROOT / "testprograms/dos5drv"
AUTOEXEC = b"@echo off\r\nprompt $p$g\r\npath a:\\\r\n"
SHELL = "command.com"                   # or cmdlite.com, for lionsdos()
PROMPT = re.compile(r"^[A-Z]:\\[^>]*>")


def msdos(tmp, tools):
    """MS-DOS 5's diskette with tools (names like "ATTRIB.EXE") on it."""
    img = pathlib.Path(tmp) / "msdos.img"
    shutil.copyfile(MSDOS5, img)
    bat = pathlib.Path(tmp) / "autoexec.bat"
    bat.write_bytes(AUTOEXEC)
    mt("mcopy", str(img), "-o", bat, "::AUTOEXEC.BAT")
    mt("mdel", str(img), "::CONFIG.SYS")
    for tool in tools:
        path = tool if isinstance(tool, pathlib.Path) else MSTOOLS / tool
        mt("mcopy", str(img), "-o", path, "::" + path.name)
    return img


FREEDOS = ROOT / "testprograms/freedos14.img"   # FreeDOS 1.4's 720k x86BOOT.img
DRDOS6 = ROOT / "testprograms/drdos6.img"       # DR DOS 6.0's system diskette


def other(tmp, image, tools, remove=("CONFIG.SYS",)):
    """A copy of another DOS's boot diskette, with our AUTOEXEC.BAT and
    tools (paths) on it, without the files that would run something else."""
    img = pathlib.Path(tmp) / image.name
    shutil.copyfile(image, img)
    for name in remove:
        subprocess.run(["mdel", "-i", str(img), "::" + name], capture_output=True)
    bat = pathlib.Path(tmp) / "autoexec.bat"
    bat.write_bytes(AUTOEXEC)
    mt("mcopy", str(img), "-o", bat, "::AUTOEXEC.BAT")
    for path in tools:
        mt("mcopy", str(img), "-o", path, "::" + path.name)
    return img


def freedos(tmp, tools):
    """FreeDOS 1.4's boot diskette, made to start a prompt instead of its
    installer: FreeCOM goes to the root."""
    img = other(tmp, FREEDOS, tools, ("FDCONFIG.SYS", "FDAUTO.BAT", "SETUP.BAT"))
    shell = pathlib.Path(tmp) / "COMMAND.COM"
    mt("mcopy", str(img), "::FREEDOS/BIN/COMMAND.COM", shell)
    mt("mcopy", str(img), "-o", shell, "::COMMAND.COM")
    return img


def drdos(tmp, tools):
    """DR DOS 6.0's system diskette (German)."""
    return other(tmp, DRDOS6, tools)


def lionsdos(tmp, tools):
    """Our diskette with tools (names like "attrib", or paths) on it."""
    img = pathlib.Path(tmp) / "lions.img"
    bat = pathlib.Path(tmp) / "autoexec.bat"
    bat.write_bytes(AUTOEXEC)
    build(img, "720", B / "boot.bin", B / "mbr.bin",
          [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / SHELL, "COMMAND.COM"),
           (bat, "AUTOEXEC.BAT")]
          + [(t, t.name) if isinstance(t, pathlib.Path) else (B / f"{t}.com", f"{t.upper()}.COM")
             for t in tools])
    return img


def run(boot, disk, commands, timeout=30, explore=False, snap=False, media=None,
        ready=None, extra=(), pc=None):
    """Type each command on drive B:; returns what each printed. In
    "cmd|a|b" the parts after "|" (one without blanks around it: a pipe has
    them) are typed one after the other, each once
    the screen has settled: answers to questions. "!x" is keys without
    Enter: "!x" one key, "!<esc>" a key by its name. "@B=name" puts another
    diskette into B: (or A:): one of media (a dict of paths), "boot" the
    one started from, "-" none; "name:ro" write-protected. extra: more
    arguments for QEMU; pc: QEMU or BoxVM, not VM. ready: a pattern
    the screen must end with before an answer (and after a key, a screen
    that has changed), for programs that are quiet a while before they ask. With snap, the screen before each
    answer is part of what the command printed."""
    out = []
    with (pc or VM)(boot, keep=True, b=disk, extra=extra) as vm:
        vm.wait_for(">", max(20, timeout))      # (MSCDEX on two drives: slow)
        vm.type(keynames("b:\n"))
        vm.wait_for("B:\\>")
        for command in commands:
            vm.type(keynames("cls\n"))
            time.sleep(0.3)
            command, *answers = re.split(r"(?<! )\|(?! )", command)
            vm.type(keynames(command + "\n"))
            screens = []
            asked = None                    # the screen a key last answered
            for answer in answers:          # each once the question stands
                settle(vm)
                end = time.monotonic() + timeout
                while ready and (vm.screen() == asked or
                                 not re.search(ready, vm.screen().rstrip())):
                    if time.monotonic() > end:
                        raise AssertionError(f"{command!r} did not ask:\n{vm.screen()}")
                    settle(vm)
                if not answer.startswith("@"):
                    asked = vm.screen()
                if snap:
                    screens.append("\n".join(l.rstrip() for l in
                                              vm.screen().rstrip().splitlines()))
                if answer.startswith("@"):  # another diskette
                    swap(vm, answer[1:], dict(media or {}, boot=boot))
                elif answer.startswith("!"):  # keys without Enter
                    vm.type(keys(answer[1:]))
                else:
                    vm.type(keynames(answer + "\n"))
            end = time.monotonic() + timeout
            last, stable = None, 0
            while True:                     # done: a prompt, and nothing changes
                time.sleep(0.2)
                screen = vm.screen().rstrip()
                lines = screen.splitlines()
                if lines and PROMPT.match(lines[-1]) and lines[-1].endswith(">"):
                    stable = stable + 1 if screen == last and not vm.busy() else 0
                    if stable >= (3 if len(lines) > 1 else 8):  # (it cleared the screen)
                        break
                last = screen
                if time.monotonic() > end:
                    if not explore:
                        raise AssertionError(f"{command!r} did not end:\n{screen}")
                    vm.type(keynames("q\n"))    # exploring: answer, look again
                    end = time.monotonic() + timeout
            lines = screen.splitlines()
            start = max((i for i, l in enumerate(lines) if l.endswith(">" + command)),
                        default=-1)
            out.append("\n=====\n".join(screens + [
                "\n".join(l.rstrip() for l in lines[start + 1:-1]).strip("\n")]))
    return out


def swap(vm, what, media):
    """"B=name" or "A=name:ro" or "B=-": see run"""
    drive, name = what.split("=")
    device = "floppy0" if drive == "A" else "floppy1"
    if name == "-":
        vm.cmd("eject", device=device, force=True)
        return
    ro = name.endswith(":ro")
    vm.cmd("blockdev-change-medium", device=device,
           filename=str(media[name.removesuffix(":ro")]), format="raw",
           **{"read-only-mode": "read-only" if ro else "read-write"})


def keys(text):
    """"q" or "<space>": keys for VM.type"""
    if text.startswith("<") and text.endswith(">"):
        return text[1:-1]
    return keynames(text)


def settle(vm, quiet=0.6):
    """Until the screen has not changed for a while."""
    last, since = None, time.monotonic()
    while True:
        time.sleep(0.1)
        screen = vm.screen()
        if screen != last or vm.busy():
            last, since = screen, time.monotonic()
        elif time.monotonic() - since >= quiet:
            return


def labels(disk):
    """The label in the root directory and the one in the boot sector."""
    data = pathlib.Path(disk).read_bytes()
    boot = data[43:54] if data[38] == 0x29 else None
    text = subprocess.run(["mdir", "-a", "-i", str(disk), "::"], check=True,
                          capture_output=True, text=True).stdout
    return text.splitlines()[0].strip(), boot


def attributes(disk):
    """Every file and directory with its attributes, as mtools sees them."""
    text = subprocess.run(["mattrib", "-/", "-i", str(disk), "::"], check=True,
                          capture_output=True, text=True).stdout
    return sorted(line.rstrip() for line in text.splitlines() if line.strip())


def compare(test, make_disk, commands, ms_tools, our_tools, state=attributes,
            snap=False, extra=None, normalize=None, mspc=None):
    """Both systems, the same commands on the same disk: the same output for
    each command, and the same disk afterwards. extra("ms") and extra("ours"):
    more arguments for each one's QEMU. normalize: applied to both outputs
    before comparing, for wording that need not match. mspc: QEMU for
    MS-DOS's side, where 86Box brings out a quirk of it."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        theirs, ours = tmp / "theirs.img", tmp / "ours.img"
        make_disk(theirs)
        shutil.copyfile(theirs, ours)
        ms, lions = msdos(tmp, ms_tools), lionsdos(tmp, our_tools)
        with concurrent.futures.ThreadPoolExecutor(2) as both:   # side by side
            want = both.submit(run, ms, theirs, commands, snap=snap,
                               extra=extra("ms") if extra else (), pc=mspc)
            got = both.submit(run, lions, ours, commands, snap=snap,
                              extra=extra("ours") if extra else ())
            want, got = want.result(), got.result()
        for command, w, g in zip(commands, want, got):
            with test.subTest(command=command):
                if normalize:
                    w, g = normalize(w), normalize(g)
                test.assertEqual(g, w)
        test.assertEqual(state(ours), state(theirs))
        return want, got
