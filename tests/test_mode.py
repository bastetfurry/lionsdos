# SPDX-License-Identifier: GPL-3.0-only
"""MODE, compared with MS-DOS 5's: the same commands give the same screen,
and the printers and serial ports get the same bytes. Then what ours does
beyond it, and the console on a serial line (CTTY COM1).

Left out of the comparison: the status of a serial port (ours shows its
settings too), 19200 baud and up, mark and space parity (MS-DOS's cannot),
errors in a batch file's output (ours go to standard error), and the
errorlevel where MS-DOS's is odd: 1 after a status that worked (its code
page part fails), 0 after "Illegal device name" when rerouting and after
"Unable to shift screen". Ours: 0, 1 and 1."""
import pathlib, shutil, socket, sys, tempfile, time, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt, keynames
from test_dos import MSDOS5
from vm import QEMU, VM

B = reference.B
MS = reference.MSTOOLS


def disk(path):
    path.write_bytes(bytes(737280))
    mt("mformat", str(path), "-f", "720", "-v", "WORK", "-N", "12345678", "::")
    for name, text in SCREENS.items():
        f = path.with_name("x")
        f.write_bytes(text.encode())
        mt("mcopy", str(path), f, "::" + name)


def el(commands):
    """Each command, then whether it gave an errorlevel (not after QUIRKS)"""
    return [c for command in commands
            for c in ((command,) if quirk(command) else (command, "if errorlevel 1 echo EL"))]


def quirk(command):
    """MS-DOS's errorlevel is odd here"""
    return ("/st" in command or command in ("mode con", "mode lpt1=com3") or
            command.endswith((",r", ",l")))


# Two serial ports and two printers, each into a file
def ports(tmp):
    return lambda side: [a for kind, n in (("serial", 1), ("serial", 2), ("parallel", 1),
                                           ("parallel", 2))
                         for a in (f"-{kind}", f"file:{tmp}/{side}-{kind}{n}")]


PORTS = el([
    "mode com1:9600,n,8,1", "mode com1 baud=2400 parity=e data=7 stop=2", "mode com1:96",
    "mode com1:110", "mode com1:150,o,5,1.5", "mode com2:1200,n,8", "mode com3:9600",
    "mode com1:9600,n,9", "mode com1:9600,n,8,3", "mode com1:9600,x", "mode com1:1200,n,8,1,p",
    "mode com1:1200,n,8,1,e", "mode com1:1200,n,8,1,n", "mode com1 retry=b",
    "mode com1 data=8", "mode com1:1200,e,8,1,x", "mode com1:1200 /status",
    "mode com1:96,n,,2", "mode com1:96,n,8,,", "mode com1:96,,,,b", "mode com1: 96 , n , 8",
    "mode com1 96", "mode com1 baud=9600,data=8", "mode com5", "mode com1:96000",
    "mode com1:96xyz", "mode com1:9", "mode com1:12000", "mode com1 baud=11",
    "mode lpt1", "mode lpt1:132,8", "mode lpt1:80,,p", "mode lpt1 /status",
    "mode lpt1 retry=r", "mode lpt1 /sta", "mode lpt1:,6", "mode lpt1 /status",
    "mode lpt1:100", "mode lpt1:132,7", "mode lpt4", "mode lpt1=com3", "mode lpt1=com2",
    "mode lpt1 /status", "mode lpt3=com1", "mode lpt3:132", "mode lpt1 cols=81",
    "mode lpt1 foo=1", "mode lpt1 /x", "mode lpt2 132 8", "mode /status lpt3",
    "mode lpt2 cols=80,lines=6", "mode x", "mode /?x"]) + [
    "echo to com2> com2", "echo to the printer> prn", "mode lpt1", "echo to lpt1> prn",
    "echo to lpt2> lpt2", "echo to com1> com1", "mode lpt2=com1", "echo lpt2 to com1> lpt2",
    "mode lpt2"]

# Each changes the screen, keeps what T /V says (mode, columns, rows), and
# puts the screen back: the comparison is made on an 80x25 screen.
SCREEN_MODES = {"A": "40", "B": "bw40", "C": "co40", "D": "bw80", "E": "80", "F": "co80",
                "G": "co80,43", "H": "co80,50", "I": "con lines=43", "J": "con cols=40",
                "K": "40,25", "L": "con cols=40 lines=50", "M": "bw40 25",
                "N": "con cols=40 lines=43", "O": "con lines=43 > nul\r\nmode con lines=50",
                "P": "con lines=43 > nul\r\nmode con lines=25",
                "Q": "con lines=50 > nul\r\nmode con lines=43"}
SCREENS = {f"V{k}.BAT": "@echo off\r\nmode %s > out.txt\r\nt /V >> out.txt\r\n"
                        "mode con cols=80 lines=25 > nul\r\nmode co80 > nul\r\ntype out.txt\r\n" % v
           for k, v in SCREEN_MODES.items()}

SCREEN = [f"v{k}" for k in SCREEN_MODES] + ["t /V"] + el([
    "mode con", "mode con /status", "mode con lines=30", "mode con cols=81",
    "mode con rate=32 delay=1", "mode con: rate=1 delay=4", "mode con rate=0 delay=1",
    "mode con rate=1 delay=0", "mode con rate=33", "mode con delay=5", "mode con rate=10",
    "mode con rate=10,delay=1", "mode co80,r", "mode co80,l", "mode mono", "mode cga",
    "mode co80 rate=10", "mode 40,x", "mode co80,60", "mode con x"])

PLAIN = [f"v{k}" for k in "ABCDEF"] + el([
    "mode con", "mode co80,43", "mode con lines=43", "mode con cols=80 lines=25",
    "mode con rate=20 delay=2"])


@unittest.skipUnless(MSDOS5.exists() and (MS / "MODE.COM").exists() and (MS / "ANSI.SYS").exists(),
                     "no MS-DOS 5 MODE")
class Mode(unittest.TestCase):
    def compare(self, commands, ansi=False, extra=None, mspc=None):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            t = tmp / "T.COM"                       # the test helper, on both
            shutil.copyfile(B / "t.com", t)
            ms, ours = [MS / "MODE.COM", t], ["mode", t]
            if ansi:
                config = tmp / "CONFIG.SYS"
                config.write_bytes(b"DEVICE=ANSI.SYS\r\n")
                ms += [config, MS / "ANSI.SYS"]
                ours += [config, B / "ansi.sys"]
            reference.compare(self, disk, commands, ms, ours,
                              extra=extra and extra(tmp), mspc=mspc)
            return {f.name: f.read_bytes() for f in tmp.glob("*-*")}

    def test_ports(self):
        # MS-DOS's takes a printer that is ready again at once, as 86Box's is,
        # for one with an error
        out = self.compare(PORTS, extra=ports, mspc=QEMU)
        for name in ["serial1", "serial2", "parallel1", "parallel2"]:
            with self.subTest(port=name):
                self.assertEqual(out[f"ours-{name}"], out[f"ms-{name}"])
        self.assertIn(b"\x0f\x1b0", out["ours-parallel1"])       # 132 columns, 8 lines
        self.assertEqual(out["ours-serial2"], b"to com2\r\nto the printer\r\n")

    def test_screen(self):
        self.compare(SCREEN, ansi=True)

    def test_screen_without_ansi(self):
        self.compare(PLAIN)


class Ours(unittest.TestCase):
    """What ours does beyond MS-DOS's"""

    def test_beyond(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            boot = reference.lionsdos(tmp, ["mode", "t"])
            work = tmp / "work.img"
            disk(work)
            commands = [
                "mode com1:115200,m,8,1", "t /S", "mode com1", "mode com1:19,s,7,2", "t /S",
                "mode com1:57600,n,8", "t /S", "mode com1 /status", "mode com1:300,o,6",
                "mode com1", "mode lpt1:,,b", "mode lpt1:,,b", "mode com1:9600,n,8,1,b",
                "mode mono > out.txt", "type out.txt", "mode /?"]
            out = reference.run(boot, work, commands)
        self.assertEqual(out[:8], [
            "COM1: 115200,m,8,1,-", "2B 0001",                 # line control, divisor
            "Status for device COM1:\n-----------------------\nCOM1: 115200,m,8,1\n"
            "Retry=NONE",
            "COM1: 19200,s,7,2,-", "3E 0006", "COM1: 57600,n,8,1,-", "03 0002",
            "Status for device COM1:\n-----------------------\nCOM1: 57600,n,8,1\n"
            "Retry=NONE"])
        self.assertIn("COM1: 300,o,6,1\n", out[9])
        self.assertEqual(out[10], "LPT1: not rerouted\n\nResident portion of MODE loaded\n\n"
                                  "Infinite retry on parallel printer time-out")
        self.assertEqual(out[11], "LPT1: not rerouted\n\nInfinite retry on parallel "
                                  "printer time-out")       # once is enough
        self.assertEqual(out[12], "COM1: 9600,n,8,1,b")
        # (a real VGA can; SeaBIOS's says it cannot)
        self.assertEqual(out[13], "Function not supported on this computer - MONO" if VM is QEMU else "")
        self.assertEqual(out[14], "")                           # standard error
        self.assertIn("MODE COMn", out[15])

    def test_serial_console(self):
        """MODE COM1, then CTTY COM1: the console is a terminal on COM1"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            big = tmp / "BIG.TXT"
            big.write_bytes(b"".join(b"line %d of a long file\r\n" % i for i in range(3000)))
            boot = reference.lionsdos(tmp, ["mode", big])
            line = tmp / "com1"
            with VM(boot, keep=True, extra=["-serial", f"unix:{line},server=on,wait=off"]) as vm:
                vm.wait_for(">")
                s = socket.socket(socket.AF_UNIX)
                s.connect(str(line))
                vm.type(keynames("mode com1:9600,n,8,1\n"))
                vm.wait_for("COM1: 9600,n,8,1,-")
                vm.type(keynames("ctty com1\n"))
                self.assertTrue(receive(s).endswith(b"A:\\>"))
                s.send(b"ver\r")
                self.assertIn(b"LionsDOS", receive(s))
                s.send(b"type big.txt\r")
                time.sleep(1.5)
                s.send(b"\x03")                         # Ctrl-C: read ahead, seen
                out = receive(s)
                self.assertIn(b"^C\r\n", out)
                self.assertNotIn(b"line 2999", out)
                s.send(b"echo ab\x08c\r")               # editing on the terminal
                self.assertIn(b"\r\nac\r\n", receive(s))
                s.send(b"ctty con\r")
                time.sleep(1)
                vm.type(keynames("echo back\n"))
                vm.wait_for("back\n\nA:\\>")


def receive(s, timeout=20):
    """What comes from the line until a prompt, and then quiet"""
    out, end = b"", time.monotonic() + timeout
    s.setblocking(False)
    quiet = 0
    while time.monotonic() < end:
        try:
            data = s.recv(4096)
        except BlockingIOError:
            if quiet >= 10 and out.rstrip().endswith(b">"):
                return out.rstrip(b" ")
            quiet += 1
            time.sleep(0.05)            # (86Box only runs meanwhile)
            continue
        quiet = 0
        if not data:
            break
        out += data
    raise AssertionError(f"no prompt on the line: {out[-300:]!r}")


if __name__ == "__main__":
    unittest.main()
