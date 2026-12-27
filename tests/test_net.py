# SPDX-License-Identifier: GPL-3.0-only
"""The network (docs/NETWORK.md), a LionsDOS extension. QEMU's ne2k_isa at
300h, IRQ 3, on its user network: gateway 10.0.2.2, DNS 10.0.2.3, and DHCP
gives 10.0.2.15.

NE2000.KMD, the packet driver: PKTTEST.COM (tests/progs/pkttest.asm) asks
the gateway for its address by ARP. mTCP ("make emu" fetches it) is the
reference for the interface: its DHCP gets an address, PING sends frames
that go round the receive ring.

TCPIP.KMD with PING, HOST and IPCONFIG; out on the Internet they ask for
lionscade.de, whose owner does not mind (skipped without the Internet).
Its TCP with NC: to a server here (QEMU's 10.0.2.2 is this host), and from
here through a port QEMU forwards to NC -L. NTPDATE asks an NTP server here
that says what time the test wants; Python's zoneinfo says what that is in
the zone. TELNET logs in to a telnet service here that checks what it is
told and draws on its screen. CURL asks a web server here; FTP an FTP
server here, as a script on its standard input."""
import http.server, os, pathlib, re, socket, struct, sys, tempfile, threading, time, unittest
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from vm import EMU, VM, BoxVM, keynames

B = reference.B
MTCP = EMU / "mtcp"
NIC = ["-netdev", "user,id=n", "-device", "ne2k_isa,netdev=n,iobase=0x300,irq=3"]
BOX = VM is BoxVM                       # 86Box: its Novell NE2000, our patch
MAC = "00:00:D8:12:34:56" if BOX else "52:54:00:12:34:56"
GATEWAY = "52:55:0A:00:02:02"


def command(vm, line, wait=2.0, until=None):
    """What a command prints; until a prompt ("A:\\>"): until it is done"""
    vm.type(keynames("cls\n"))
    time.sleep(0.3)
    vm.type(keynames(line + "\n"))
    if until and until.endswith(":\\>"):     # (the line typed has one)
        end = time.monotonic() + wait
        while vm.screen().count(until) < 2:
            if time.monotonic() > end:
                raise AssertionError(f"{line!r} not done:\n{vm.screen()}")
            time.sleep(0.2)
    elif until:
        vm.wait_for(until, wait)
    else:
        time.sleep(wait)
    lines = [l.rstrip() for l in vm.screen().splitlines()[1:]]
    return "\n".join(l for l in lines if l and not re.match(r"[A-Z]:\\>$", l))


class Driver(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        tmp = pathlib.Path(self.tmp.name)
        files = ["loadmod", "find", B / "pkttest.com", B / "ne2000.kmd"]
        if MTCP.exists():
            cfg = tmp / "TCP.CFG"
            cfg.write_bytes(b"PACKETINT 0x60\r\n")
            files += [cfg, MTCP / "dhcp.exe", MTCP / "ping.exe", MTCP / "pkttool.exe"]
        self.vm = VM(reference.lionsdos(tmp, files), extra=NIC)
        self.vm.wait_for(">")

    def tearDown(self):
        self.vm.close()
        self.tmp.cleanup()

    def test_arp(self):
        out = command(self.vm, "loadmod ne2000")
        self.assertIn(f"NE2000 at 300h, IRQ 3, INT 60h: {MAC}", out)
        out = command(self.vm, "pkttest", until="frames")
        self.assertIn(f"INT 60h NE2000 class 1 type 54 level 2 {MAC}", out)
        self.assertIn(f"gateway {GATEWAY}", out)
        self.assertIn("frames in 1 out 1", out)

    def test_bytes_unload(self):
        """/8, as on an XT; LOADMOD /U, and again at another INT"""
        command(self.vm, "loadmod ne2000 /8")
        self.assertIn(f"gateway {GATEWAY}", command(self.vm, "pkttest", until="frames"))
        self.assertIn("unloaded", command(self.vm, "loadmod /u ne2000"))
        self.assertIn("No packet driver", command(self.vm, "pkttest"))
        out = command(self.vm, "loadmod ne2000 int=7a io=300h irq=3")
        self.assertIn("INT 7Ah", out)
        self.assertIn(f"gateway {GATEWAY}", command(self.vm, "pkttest", until="frames"))
        self.assertIn("Already loaded", command(self.vm, "loadmod ne2000"))
        command(self.vm, "loadmod /u ne2000")
        self.assertIn("no card found", command(self.vm, "loadmod ne2000 io=280"))
        self.assertIn("NE2000: INT=60 to 80", command(self.vm, "loadmod ne2000 int=50"))

    @unittest.skipUnless(MTCP.exists(), "needs make emu (mTCP)")
    def test_mtcp(self):
        for mode in "", " /8":
            with self.subTest(mode=mode or "words"):
                command(self.vm, "loadmod ne2000" + mode)
                command(self.vm, "set mtcpcfg=a:\\tcp.cfg", 0.5)
                self.assertIn("IPADDR 10.0.2.15", command(self.vm, "dhcp", 30, "Settings written"))
                # 20 frames of 1066 bytes: round the ring of 15 KB
                out = command(self.vm, "ping -count 20 -size 1024 10.0.2.2", 60, "Replies lost")
                self.assertIn("Packets sent: 20, Replies received: 20, Replies lost: 0", out)
                out = command(self.vm, "pkttool stats 0x60", 10, "Packets lost")
                self.assertIn("Name: NE2000", out)
                self.assertIn(f"MAC address: {MAC}", out)
                self.assertRegex(out, r"Errors in: +0 ")
                self.assertRegex(out, r"Packets lost: +0 ")
                self.assertIn("unloaded", command(self.vm, "loadmod /u ne2000"))


def internet():
    """lionscade.de's address as the host sees it, or None"""
    try:
        return socket.gethostbyname("lionscade.de")
    except OSError:
        return None


class Stack(unittest.TestCase):
    TOOLS = ["loadmod", B / "ne2000.kmd", B / "tcpip.kmd", B / "ping.com", B / "host.com",
             B / "ipconfig.com", B / "ntpdate.com", B / "tz.dat"]

    def boot(self, config=None):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        files = list(self.TOOLS)
        if config:
            (tmp / "CONFIG.SYS").write_bytes(config.replace("\n", "\r\n").encode())
            files.append(tmp / "CONFIG.SYS")
        self.vm = VM(reference.lionsdos(tmp, files), extra=NIC)
        self.addCleanup(self.vm.close)
        return self.vm.wait_for("A:\\>", 40)

    def test_config(self):
        """MODULE= for both: DHCP while it starts"""
        screen = self.boot("MODULE=NE2000.KMD\nMODULE=TCPIP.KMD\n")
        self.assertIn("TCPIP: 10.0.2.15, mask 255.255.255.0, gateway 10.0.2.2, DNS 10.0.2.3",
                      screen)
        out = command(self.vm, "ipconfig")
        for line in ("Address  10.0.2.15", "Mask     255.255.255.0", "Gateway  10.0.2.2",
                     "DNS      10.0.2.3", f"MAC      {MAC}",
                     "DHCP     from 10.0.2.2, lease 86400 s", "Driver   packet driver at INT 60h"):
            self.assertIn(line, out)
        out = command(self.vm, "ping -c 2 -s 1000 10.0.2.2", 10, "packet loss")
        self.assertIn("1008 bytes from 10.0.2.2: icmp_seq=2 ttl=255", out)
        self.assertIn("2 packets transmitted, 2 received, 0% packet loss", out)

    def test_static(self):
        """IP= without DHCP; IPCONFIG changes it, /RENEW asks DHCP; unloading"""
        self.boot()
        self.assertIn("TCPIP.KMD is not loaded", command(self.vm, "ipconfig"))
        command(self.vm, "loadmod ne2000")
        out = command(self.vm, "loadmod tcpip ip=10.0.2.20 gw=10.0.2.2 dns=10.0.2.3")
        self.assertIn("TCPIP: 10.0.2.20, mask 255.255.255.0, gateway 10.0.2.2, DNS 10.0.2.3",
                      out)
        self.assertNotIn("DHCP", out)
        self.assertIn("1 received", command(self.vm, "ping -c 1 10.0.2.2", 5, "packet loss"))
        out = command(self.vm, "ipconfig 10.0.2.30 255.255.0.0")
        self.assertIn("Address  10.0.2.30", out)
        self.assertIn("Mask     255.255.0.0", out)
        self.assertIn("Gateway  10.0.2.2", out)
        self.assertIn("DHCP     no", out)
        self.assertIn("Usage", command(self.vm, "ipconfig 10.0.2.300"))
        out = command(self.vm, "ipconfig /renew", 15, "Driver")
        self.assertIn("Address  10.0.2.15", out)
        self.assertIn("DHCP     from 10.0.2.2", out)
        self.assertIn("3 received", command(self.vm, "ping -c 3 10.0.2.2", 8, "packet loss"))
        self.assertIn("TCPIP unloaded", command(self.vm, "loadmod /u tcpip"))
        self.assertIn("NE2000 unloaded", command(self.vm, "loadmod /u ne2000"))

    @unittest.skipUnless(internet(), "no Internet")
    def test_internet(self):
        self.boot("MODULE=NE2000.KMD\nMODULE=TCPIP.KMD\n")
        out = command(self.vm, "host lionscade.de", 10, "address")
        self.assertIn(f"lionscade.de has address {internet()}", out)
        out = command(self.vm, "host nonexistent.invalid", 10, "found")
        self.assertIn("Host nonexistent.invalid not found", out)
        out = command(self.vm, "ping -c 3 lionscade.de", 15, "packet loss")
        self.assertIn(f"PING lionscade.de ({internet()}) 56(84) bytes of data.", out)
        self.assertRegex(out, r"64 bytes from [0-9.]+: icmp_seq=3 ttl=\d+ time=\d+\.\d ms")
        self.assertIn("3 packets transmitted, 3 received, 0% packet loss", out)
        out = command(self.vm, "ping -c 1 nonexistent.invalid", 10, "known")
        self.assertIn("ping: nonexistent.invalid: name not known", out)
        command(self.vm, "set tz=Europe/Berlin", 0.5)
        out = command(self.vm, "ntpdate -q pool.ntp.org", 15, "A:\\>")
        self.assertRegex(out, r"server [0-9.]+, stratum \d+, offset ")
        shown = re.search(r"\w{3} (\w{3} [ \d]\d \d\d:\d\d:\d\d) (CES?T) (\d{4})", out)
        self.assertTrue(shown, out)
        when = datetime.strptime(f"{shown[1]} {shown[3]}", "%b %d %H:%M:%S %Y")
        berlin = datetime.now(ZoneInfo("Europe/Berlin"))
        self.assertLess(abs((berlin.replace(tzinfo=None) - when).total_seconds()), 60)
        self.assertEqual(shown[2], berlin.strftime("%Z"))


class Tcp(unittest.TestCase):
    """20 KB each way, more than the rings hold: in at the same time as out,
    and the half-close: each side ends sending first, then reads to the end"""
    SIZE = 20000
    LOSS = ""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        self.data = os.urandom(self.SIZE)
        (tmp / "IN.DAT").write_bytes(self.data)
        self.back = bytes(reversed(self.data))
        (tmp / "BACK.DAT").write_bytes(self.back)
        self.fwd = socket.socket()
        self.fwd.bind(("127.0.0.1", 0))
        port = self.fwd.getsockname()[1]
        self.fwd.close()
        nic = ["-netdev", f"user,id=n,hostfwd=tcp:127.0.0.1:{port}-:7{self.LOSS}",
               "-device", "ne2k_isa,netdev=n,iobase=0x300,irq=3"]
        self.fport = port
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        files = [B / "ne2000.kmd", B / "tcpip.kmd", B / "nc.com", "fc", tmp / "CONFIG.SYS",
                 tmp / "IN.DAT", tmp / "BACK.DAT"]
        self.vm = VM(reference.lionsdos(tmp, files), extra=nic)
        self.addCleanup(self.vm.close)
        self.vm.wait_for("A:\\>", 40)

    def serve(self, sock, out):
        """Echo all, then close"""
        conn, _ = sock.accept()
        conn.settimeout(60)
        with conn:
            while chunk := conn.recv(4096):
                out.append(chunk)
                conn.sendall(chunk)

    def test_echo(self):
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        sock.listen(1)
        sock.settimeout(60)
        got = []
        server = threading.Thread(target=self.serve, args=(sock, got))
        server.start()
        port = sock.getsockname()[1]
        out = command(self.vm, f"nc 10.0.2.2 {port} < in.dat > out.dat", 60, "A:\\>")
        server.join(60)
        sock.close()
        self.assertEqual(b"".join(got), self.data)
        out = command(self.vm, "fc /b in.dat out.dat", 10, "FC:")
        self.assertIn("no differences", out.lower())

    def call(self, got):
        """Calls NC -L: sends all, then takes what comes"""
        for _ in range(100):                    # (the emulator takes it before NC)
            with socket.create_connection(("127.0.0.1", self.fport), 10) as conn:
                conn.settimeout(120)
                try:
                    conn.sendall(self.data)
                    conn.shutdown(socket.SHUT_WR)
                    while chunk := conn.recv(4096):
                        got.append(chunk)
                except OSError:
                    pass
            if got:
                return
            time.sleep(0.5)                     # (a thread of its own: the host's time)

    def test_listen(self):
        got = []
        caller = threading.Thread(target=self.call, args=(got,))
        caller.start()
        command(self.vm, "nc -l 7 < back.dat > got.dat", 120, "A:\\>")
        caller.join(120)
        self.assertEqual(b"".join(got), self.back)
        out = command(self.vm, "fc /b in.dat got.dat", 10, "FC:")
        self.assertIn("no differences", out.lower())

    def test_refused(self):
        out = command(self.vm, "nc 10.0.2.2 1", 15, "nc:")
        self.assertIn("nc: connection refused", out)


@unittest.skipUnless(BOX, "loses frames on 86Box only (tests/86box/network.patch)")
class TcpLoss(Tcp):
    """The same, with 5 % of the frames lost each way, at random"""
    LOSS = ",loss=5"


class Ntp(unittest.TestCase):
    """The zones by name and as POSIX strings, both changes of the time
    in both hemispheres, past NTP's 2036, and the battery clock"""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        files = [B / "ne2000.kmd", B / "tcpip.kmd", B / "ntpdate.com", B / "tz.dat",
                 tmp / "CONFIG.SYS"]
        # the PC's clock its own, not the host's: what NTPDATE sets is kept
        self.vm = VM(reference.lionsdos(tmp, files), extra=NIC + ["-rtc", "clock=vm"])
        self.addCleanup(self.vm.close)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(self.sock.close)
        self.sock.bind(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]
        self.now = self.since = 0
        threading.Thread(target=self.serve, daemon=True).start()
        self.vm.wait_for("A:\\>", 40)

    def serve(self):
        """Version 4, a server, stratum 2; what the client sent as its time
        back as the origin"""
        while True:
            try:
                data, peer = self.sock.recvfrom(100)
                t = self.now + 2208988800 + (self.clock() - self.since if self.since else 0)
                stamp = struct.pack(">II", int(t) & 0xFFFFFFFF, int(t % 1 * 2**32))
                self.sock.sendto(bytes([0x24, 2, 6, 0xEC]) + bytes(20) + data[40:48] + stamp * 2,
                                 peer)
            except OSError:
                return

    def clock(self):
        """Seconds: the PC's on 86Box"""
        return self.vm.ms / 1000 if BOX else time.time()

    def ntpdate(self, tz, utc, args=""):
        command(self.vm, f"set tz={tz}", 0.5)
        self.now = datetime.fromisoformat(utc).replace(tzinfo=timezone.utc).timestamp()
        return command(self.vm, f"ntpdate {args}10.0.2.2:{self.port}", 8, "A:\\>")

    def test_zones(self):
        for tz, utc in (("Europe/Berlin", "2027-07-15 12:34:56.5"),
                        ("Europe/Berlin", "2027-01-15 12:00:00"),
                        ("Europe/Berlin", "2027-03-28 00:59:59"),
                        ("Europe/Berlin", "2027-03-28 01:00:00"),
                        ("Europe/Berlin", "2027-10-31 00:59:59"),
                        ("Europe/Berlin", "2027-10-31 01:00:00"),
                        ("Australia/Sydney", "2027-07-15 12:00:00"),
                        ("Australia/Sydney", "2027-01-15 12:00:00"),
                        ("America/New_York", "2027-11-07 05:59:59"),
                        ("America/New_York", "2027-11-07 06:00:00"),
                        ("Asia/Kolkata", "2030-12-31 23:59:59"),
                        ("", "2040-02-29 12:00:00")):
            with self.subTest(tz=tz, utc=utc):
                out = self.ntpdate(tz, utc)
                self.assertIn(f"server 10.0.2.2, stratum 2, offset ", out)
                want = datetime.fromtimestamp(self.now, ZoneInfo(tz or "UTC"))
                self.assertIn(want.strftime("%a %b %e %H:%M:%S %Z %Y"), out)

    def test_posix(self):
        """Not by name: the string itself; DST without rules: the US's"""
        self.assertIn("Thu Jul 15 08:00:00 EDT 2027",
                      self.ntpdate("EST5EDT", "2027-07-15 12:00:00"))
        self.assertIn("Thu Jul 15 17:30:00 IST 2027",
                      self.ntpdate("IST-5:30", "2027-07-15 12:00:00"))
        self.assertIn("Thu Jul 15 17:30:00 +0530 2027",       # (quotes: <> redirect)
                      self.ntpdate('"<+0530>-5:30"', "2027-07-15 12:00:00"))
        self.assertIn("Fri Jan 15 23:00:00 AEDT 2027",
                      self.ntpdate("AEST-10AEDT,M10.1.0,M4.1.0/3", "2027-01-15 12:00:00"))
        self.assertIn("ntpdate: TZ=Mars/Olympus: unknown time zone",
                      self.ntpdate("Mars/Olympus", "2027-07-15 12:00:00"))
        self.assertIn("Usage", command(self.vm, "ntpdate -x"))

    def test_clock(self):
        """-Q leaves the clock; without, DOS's clock and the battery's"""
        self.ntpdate("Europe/Berlin", "2027-07-15 12:00:00", "-q ")
        self.since = self.clock()               # the server's time runs on
        out = self.ntpdate("Europe/Berlin", "2027-07-15 12:00:00")
        self.assertNotRegex(out, r"offset [+-][0-9]\.")    # (-Q set nothing)
        out = self.ntpdate("Europe/Berlin", "2027-07-15 12:00:00", "-q ")
        self.assertRegex(out, r"offset [+-][01]\.")
        self.vm.cmd("system_reset")
        self.vm.wait_for("A:\\>", 40)
        self.vm.type(keynames("date\n"))
        self.vm.wait_for("Enter new date", 5)
        self.assertIn("07-15-2027", self.vm.screen())

    def test_silent(self):
        """A server that does not answer"""
        self.sock.close()
        out = command(self.vm, f"ntpdate 10.0.2.2:{self.port}", 12, "answer")
        self.assertIn(f"ntpdate: no answer from 10.0.2.2", out)


IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240
ECHO, SGA, TTYPE, NAWS = 1, 3, 24, 31


class Telnetd:
    """A telnet service on a port of this host, for one call: what the
    client says about its options, and its data, as it comes"""

    def __init__(self, raw=False):
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(1)
        self.sock.settimeout(120)
        self.port = self.sock.getsockname()[1]
        self.said, self.data, self.error = [], bytearray(), None
        self.conn = None
        self.thread = threading.Thread(target=self.run, args=(raw,), daemon=True)
        self.thread.start()

    def get(self):
        """The next byte, or None after a command (in self.said)"""
        b = self.conn.recv(1)[0]
        if b != IAC:
            return b
        verb = self.conn.recv(1)[0]
        if verb == IAC:
            return IAC
        if verb == SB:
            sub = bytearray()
            while (c := self.conn.recv(1)[0]) != IAC or self.conn.recv(1)[0] != SE:
                sub.append(c)
            self.said.append(("SB", bytes(sub)))
        elif verb in (WILL, WONT, DO, DONT):
            self.said.append((verb, self.conn.recv(1)[0]))

    def byte(self):
        """The next byte of data"""
        while (b := self.get()) is None:
            pass
        return b

    def line(self, echo):
        out = bytearray()
        while not out.endswith(b"\r\n"):
            out.append(self.byte())
            if echo:
                self.conn.sendall(out[-1:])
        return bytes(out[:-2])

    def wait(self, what):
        while what not in self.said:
            self.get()

    def run(self, raw):
        try:
            self.conn, _ = self.sock.accept()
            self.conn.settimeout(120)
            if raw:                             # a BBS: the PC's own characters
                self.conn.sendall("╔═╗ Grüß\r\nREADY".encode("cp437"))
                self.get()
                return
            self.conn.sendall(bytes([IAC, DO, TTYPE, IAC, DO, NAWS, IAC, WILL, ECHO, IAC, WILL, SGA]))
            for what in (WILL, TTYPE), (WILL, NAWS), (DO, ECHO), (DO, SGA):
                self.wait(what)
            self.conn.sendall(bytes([IAC, SB, TTYPE, 1, IAC, SE]))
            self.wait(("SB", bytes([TTYPE, 0]) + b"ANSI"))
            self.conn.sendall(b"login: ")
            self.user = self.line(echo=True)
            self.conn.sendall(b"\r\nPassword: ")
            self.password = self.line(echo=False)
            self.conn.sendall(SCREEN.encode())
            self.answers = bytes(self.byte() for _ in range(len("\x1b[10;1R\x1b[?1;2c")))
            self.conn.sendall(b"\x1b[20;1HREADY")
            while not self.data.endswith(b"exit\r\n"):
                self.data.append(self.byte())
        except Exception as e:                  # (the test says what it missed)
            self.error = e
        finally:
            if self.conn:
                self.conn.close()
            self.sock.close()


# What the service draws: rows from 0, as the test reads them
SCREEN = ("\x1b[2J\x1b[H\x1b[1;33;44mYellow on blue\x1b[0m"
          "\x1b[3;5HAt 3,5"
          "\x1b[5;1HGrüße ─│┌┐ ✓ “quoted”"
          "\x1b[6;1H\x1b(0lqqk\x1b(B x\x0e\x1b)0mqj\x0f"
          "\x1b[7;1Habcdef\x1b[7;3H\x1b[2P"
          "\x1b[8;1Habcdef\x1b[8;3H\x1b[2@"
          "\x1b[9;1Hxxxxxxxxxx\x1b[9;4H\x1b[K"
          "\x1b[15;1Hbelow\x1b[12;14r\x1b[12;1Hone\r\ntwo\r\nthree\r\nfour\x1b[r"
          "\x1b[16;79Hab\x1b[7mc\x1b[0m"
          "\x1b[10;1H\x1b[6n\x1b[c")


def vram(vm):
    """The text screen's bytes, characters and their colours"""
    if BOX:
        return bytes.fromhex(vm.box("memr 0xB8000 4000")["data"])
    vm.screen()
    return (vm.dir / "vram").read_bytes()


def rows(vm):
    data = vram(vm)
    return [data[i:i + 160:2].decode("cp437").rstrip() for i in range(0, 4000, 160)]


class Telnet(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        files = [B / "ne2000.kmd", B / "tcpip.kmd", B / "telnet.com", tmp / "CONFIG.SYS"]
        self.vm = VM(reference.lionsdos(tmp, files), extra=NIC)
        self.addCleanup(self.vm.close)
        self.vm.wait_for("A:\\>", 40)

    def test_session(self):
        """Options, login with the host's echo, a screen of VT100 and ANSI,
        the answers to questions, keys; the host ends it"""
        host = Telnetd()
        out = command(self.vm, f"telnet 10.0.2.2 {host.port}", 30, "login:")
        self.assertIn("Trying 10.0.2.2...", out)
        self.assertIn("Connected to 10.0.2.2.", out)
        self.assertIn("Escape character is '^]'.", out)
        self.vm.type(keynames("lion\n"))
        self.vm.wait_for("Password:", 10)
        self.assertIn("login: lion", self.vm.screen())
        self.vm.type(keynames("Secret\n"))
        self.vm.wait_for("READY", 20)
        self.assertEqual((host.user, host.password), (b"lion", b"Secret"))
        self.assertIn(("SB", bytes([NAWS, 0, 80, 0, 25])), host.said)
        self.assertEqual(host.answers, b"\x1b[10;1R\x1b[?1;2c")
        screen = rows(self.vm)
        self.assertEqual(screen[0], "Yellow on blue")
        self.assertEqual(vram(self.vm)[1], 0x1E)        # bright yellow on blue
        self.assertEqual(screen[2], "    At 3,5")
        self.assertEqual(screen[4], "Grüße ─│┌┐ √ \"quoted\"")
        self.assertEqual(screen[5], "┌──┐ x└─┘")
        self.assertEqual(screen[6], "abef")
        self.assertEqual(screen[7], "ab  cdef")
        self.assertEqual(screen[8], "xxx")
        self.assertEqual(screen[11:15], ["two", "three", "four", "below"])
        self.assertEqual(screen[15][78:], "ab")         # wraps: c on the next line
        self.assertEqual(screen[16], "c")
        self.assertEqual(vram(self.vm)[16 * 160 + 1], 0x70)
        for key in ("up", "f1", "home", "delete", "backspace"):
            self.vm.key(key)
            time.sleep(0.2)
        self.vm.type(keynames("exit\n"))
        self.vm.wait_for("Connection closed by foreign host.", 20)
        host.thread.join(10)
        self.assertIsNone(host.error)
        self.assertEqual(bytes(host.data), b"\x1b[A\x1bOP\x1b[1~\x1b[3~\x7fexit\r\n")
        self.vm.wait_for("A:\\>", 5)

    def test_raw(self):
        """-R: the PC's characters as they come, no UTF-8; Ctrl-] ends it"""
        host = Telnetd(raw=True)
        command(self.vm, f"telnet -r 10.0.2.2 {host.port}", 30, "READY")
        self.assertIn("╔═╗ Grüß", self.vm.screen())
        self.vm.key("ctrl", "bracket_right")
        self.vm.wait_for("Connection closed.", 10)

    def test_refused(self):
        out = command(self.vm, "telnet 10.0.2.2 1", 20, "Unable")
        self.assertIn("telnet: Unable to connect to remote host: connection refused", out)


def level(vm, n, prompt="A:\\>"):
    """Is the errorlevel n?"""
    test = f"if errorlevel {n}" + (f" if not errorlevel {n + 1}" if n < 255 else "")
    out = command(vm, f"{test} echo LEVEL", 2, prompt)
    return "LEVEL" in out.replace("echo LEVEL", "")


class Web(http.server.BaseHTTPRequestHandler):
    """What CURL asks for; it keeps what it was asked"""
    asked = []

    def log_message(self, *args):
        pass

    def answer(self, code, body=b"", headers=(), length=None):
        self.send_response(code)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body) if length is None else length))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        Web.asked.append((self.command, self.path, dict(self.headers)))
        path = self.path.split("?")[0]
        if path == "/big.bin":
            self.answer(200, Web.big, [("Content-Type", "application/octet-stream")])
        elif path in ("/hello.txt", "/dir/other.txt"):
            self.answer(200, b"Hello, " + path.encode() + b"\r\n")
        elif path == "/moved":
            self.answer(302, b"see there", [("Location", "/hello.txt")])
        elif path == "/dir/x":
            self.answer(301, headers=[("Location", "other.txt")])
        elif path == "/loop":
            self.answer(302, headers=[("Location", "/loop")])
        elif path == "/secure":
            self.answer(301, headers=[("Location", "https://example.org/")])
        elif path == "/short":
            self.answer(200, b"x" * 50, length=100)
        else:
            self.answer(404, b"no such thing\r\n")


def lossy(loss):
    """NIC, losing loss % of the frames each way (86Box)"""
    return ["-netdev", f"user,id=n{loss}", "-device", "ne2k_isa,netdev=n,iobase=0x300,irq=3"]


class Curl(unittest.TestCase):
    LOSS = ""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        Web.big = os.urandom(60000)
        Web.asked = []
        (tmp / "BIG.REF").write_bytes(Web.big)
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
        self.addCleanup(self.server.server_close)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.shutdown)
        self.url = f"http://10.0.2.2:{self.server.server_address[1]}"
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        files = [B / "ne2000.kmd", B / "tcpip.kmd", B / "curl.com", "fc",
                 tmp / "CONFIG.SYS", tmp / "BIG.REF"]
        self.vm = VM(reference.lionsdos(tmp, files), extra=lossy(self.LOSS))
        self.addCleanup(self.vm.close)
        self.vm.wait_for("A:\\>", 40)

    def curl(self, args, n=0, wait=60):
        out = command(self.vm, f"curl {args}", wait, "A:\\>")
        self.assertTrue(level(self.vm, n), f"not errorlevel {n}:\n{out}")
        return out

    def test_files(self):
        """A file of 60000 bytes with -o, the meter; to the screen; -O"""
        out = self.curl(f"-o big.bin {self.url}/big.bin", wait=120)
        self.assertIn("60000 of 60000 bytes", out)
        self.assertIn("no differences", command(self.vm, "fc /b big.bin big.ref", 10, "FC:").lower())
        method, path, headers = Web.asked[0]
        self.assertEqual((method, path), ("GET", "/big.bin"))
        self.assertEqual(headers["Host"], self.url[7:])
        self.assertEqual(headers["User-Agent"], "curl/LionsDOS")
        out = self.curl(f"{self.url}/hello.txt")
        self.assertIn("Hello, /hello.txt", out)
        self.assertNotIn("bytes", out)
        self.curl(f"-sO {self.url}/hello.txt?x=1")
        self.assertIn("Hello, /hello.txt", command(self.vm, "type hello.txt", 2))
        self.assertEqual(Web.asked[-1][1], "/hello.txt?x=1")

    def test_headers(self):
        """-i, -I (HEAD), -H, quoted"""
        out = self.curl(f'-i -H "X-Lions: roar" {self.url}/hello.txt')
        self.assertIn("HTTP/1.0 200 OK", out)
        self.assertIn("Content-Length: 19", out)
        self.assertIn("Hello, /hello.txt", out)
        self.assertEqual(Web.asked[-1][2]["X-Lions"], "roar")
        out = self.curl(f"-I {self.url}/hello.txt")
        self.assertIn("Content-Length: 19", out)
        self.assertNotIn("Hello", out)
        self.assertEqual(Web.asked[-1][0], "HEAD")

    def test_redirects(self):
        """-L: on the same server, beside the path; not without -L; too often;
        to https"""
        self.assertIn("see there", self.curl(f"{self.url}/moved"))
        self.assertIn("Hello, /hello.txt", self.curl(f"-L {self.url}/moved"))
        self.assertIn("Hello, /dir/other.txt", self.curl(f"-L {self.url}/dir/x"))
        out = self.curl(f"-sL {self.url}/loop", 47)
        self.assertIn("curl: (47) Maximum (20) redirects followed", out)
        out = self.curl(f"-sL {self.url}/secure", 1)   # (CURLS.EXE: class Curls)
        self.assertIn("curl: (1) https needs CURLS.EXE beside CURL.COM", out)

    def test_errors(self):
        """-f; less than the server said (the file goes); no server; bad URLs"""
        self.assertIn("no such thing", self.curl(f"{self.url}/nothing"))
        out = self.curl(f"-sf -o no.txt {self.url}/nothing", 22)
        self.assertIn("curl: (22) The requested URL returned error: 404", out)
        out = self.curl(f"-o short.txt {self.url}/short", 18)
        self.assertIn("curl: (18) transfer closed", out)
        self.assertIn("File not found", command(self.vm, "dir no.txt", 2))
        self.assertIn("File not found", command(self.vm, "dir short.txt", 2))
        out = self.curl("http://10.0.2.2:1/", 7)
        self.assertIn("curl: (7) Failed to connect to 10.0.2.2 port 1: connection refused", out)
        self.assertIn("curl: (3) URL rejected", self.curl("http://:80/", 3))
        self.assertIn('curl: (1) Protocol "ftp" not supported', self.curl("ftp://x/", 1))
        self.assertIn("Usage", self.curl("-x", 2))

    @unittest.skipUnless(internet(), "no Internet")
    def test_internet(self):
        """lionscade.de sends http on to https"""
        out = self.curl("-sI http://lionscade.de/")
        self.assertRegex(out, r"HTTP/1\.\d 301")
        self.assertIn("Location: https://lionscade.de/", out)


def certificate(name, key, issuer=None, ca=False, names=(), days=(-1, 30)):
    """A certificate for key: signed by issuer, (cert, key), or by itself"""
    import datetime as dt, ipaddress
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes
    from cryptography.x509.oid import NameOID
    subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)])
    by, by_key = issuer or (None, key)
    now = dt.datetime.now(dt.timezone.utc)
    b = (x509.CertificateBuilder().subject_name(subject)
         .issuer_name(by.subject if by else subject).public_key(key.public_key())
         .serial_number(x509.random_serial_number())
         .not_valid_before(now + dt.timedelta(days[0])).not_valid_after(now + dt.timedelta(days[1]))
         .add_extension(x509.BasicConstraints(ca=ca, path_length=None), critical=True))
    if names:
        b = b.add_extension(x509.SubjectAlternativeName(
            [x509.IPAddress(ipaddress.ip_address(n)) if n[0].isdigit() else x509.DNSName(n)
             for n in names]), critical=False)
    return b.sign(by_key, hashes.SHA384() if ca or by and by.signature_hash_algorithm.name == "sha384"
                  else hashes.SHA256())


class Curls(unittest.TestCase):
    """CURLS.EXE, https: TLS 1.3 from servers here, with the test's own roots
    in CERTS.DAT (tools/mkcerts.py); CURL.COM hands https over to it"""

    @classmethod
    def setUpClass(cls):
        import ssl
        sys.path.insert(0, str(pathlib.Path(__file__).parent.parent / "tools"))
        import mkcerts
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.primitives.asymmetric import ec, rsa
        cls.tmp = tempfile.TemporaryDirectory()
        tmp = pathlib.Path(cls.tmp.name)
        ec_key, rsa_key = ec.generate_private_key(ec.SECP384R1()), rsa.generate_private_key(65537, 2048)
        stranger_key = ec.generate_private_key(ec.SECP256R1())
        ec_root = (certificate("Lions Test EC", ec_key, ca=True), ec_key)
        rsa_root = (certificate("Lions Test RSA", rsa_key, ca=True), rsa_key)
        stranger = (certificate("Stranger", stranger_key, ca=True), stranger_key)
        here = ("10.0.2.2", "lions.test")
        leaf_ec, leaf_rsa = ec.generate_private_key(ec.SECP256R1()), rsa.generate_private_key(65537, 2048)
        mid_key = ec.generate_private_key(ec.SECP384R1())
        mid = (certificate("Lions Test Middle", mid_key, ec_root, ca=True), mid_key)
        servers = {                             # like Let's Encrypt's ECDSA, and RSA
            "ec": (certificate("ec", leaf_ec, ec_root, names=here), leaf_ec),
            "mid": (certificate("mid", leaf_ec, mid, names=here), leaf_ec, mid[0]),
            "rsa": (certificate("rsa", leaf_rsa, rsa_root, names=here), leaf_rsa),
            "expired": (certificate("old", leaf_ec, ec_root, names=here, days=(-30, -2)), leaf_ec),
            "elsewhere": (certificate("other", leaf_ec, ec_root, names=("other.test",)), leaf_ec),
            "stranger": (certificate("s", leaf_ec, stranger, names=here), leaf_ec)}
        (tmp / "roots.txt").write_text(pathlib.Path("utils/roots.txt").read_text()   # (and the world's)
                                       + "\n".join(mkcerts.line(c) for c, _ in (ec_root, rsa_root)) + "\n")
        mkcerts.build(tmp / "roots.txt", tmp / "CERTS.DAT")
        cls.ports = {}
        for name, (cert, key, *chain) in servers.items():
            pem = tmp / f"{name}.pem"
            pem.write_bytes(b"".join(c.public_bytes(serialization.Encoding.PEM) for c in [cert, *chain])
                            + key.private_bytes(serialization.Encoding.PEM,
                                                serialization.PrivateFormat.PKCS8,
                                                serialization.NoEncryption()))
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.minimum_version = ssl.TLSVersion.TLSv1_3
            ctx.load_cert_chain(pem)
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
            server.socket = ctx.wrap_socket(server.socket, server_side=True,
                                            do_handshake_on_connect=False)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            cls.ports[name] = server
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        Web.big = os.urandom(60000)
        (tmp / "BIG.REF").write_bytes(Web.big)
        cls.disk = reference.lionsdos(tmp, [B / "ne2000.kmd", B / "tcpip.kmd", B / "curl.com",
                                            B / "curls.exe", tmp / "CERTS.DAT", "fc",
                                            tmp / "CONFIG.SYS", tmp / "BIG.REF"])

    @classmethod
    def tearDownClass(cls):
        for server in cls.ports.values():
            server.shutdown()
            server.server_close()
        cls.tmp.cleanup()

    def setUp(self):
        Web.asked = []
        self.vm = VM(self.disk, extra=NIC)
        self.addCleanup(self.vm.close)
        self.vm.wait_for("A:\\>", 40)

    def url(self, server, path="/hello.txt"):
        return f"https://10.0.2.2:{self.ports[server].server_address[1]}{path}"

    def curl(self, args, n=0, wait=60):
        out = command(self.vm, f"curl {args}", wait, "A:\\>")
        self.assertTrue(level(self.vm, n), f"not errorlevel {n}:\n{out}")
        return out

    def test_fetch(self):
        """ECDSA (P-256 under P-384) and RSA (PSS); 60000 bytes; -v; http on
        to https with -L"""
        self.assertIn("Hello, /hello.txt", self.curl(self.url("ec")))
        out = self.curl("-v " + self.url("rsa"))
        self.assertIn("Hello, /hello.txt", out)
        self.assertIn("handshake done", out)
        self.assertEqual(Web.asked[-1][2]["Host"], self.url("rsa")[8:].split("/")[0])
        out = self.curl(f"-o big.bin {self.url('ec', '/big.bin')}", wait=120)
        self.assertIn("60000 of 60000 bytes", out)
        self.assertIn("no differences", command(self.vm, "fc /b big.bin big.ref", 10, "FC:").lower())

    def test_learned(self):
        """A CA certificate between: checked once, then kept in CERTS.LRN"""
        self.assertIn("File not found", command(self.vm, "dir certs.lrn", 2))
        self.assertIn("Hello", self.curl(self.url("ec")))
        self.assertIn("File not found", command(self.vm, "dir certs.lrn", 2))
        self.assertIn("Hello", self.curl(self.url("mid")))
        self.assertRegex(command(self.vm, "dir certs.lrn", 2), r"CERTS +LRN +24 ")
        self.assertIn("Hello", self.curl(self.url("mid")))
        self.assertIn("SSL certificate problem", self.curl(f"-s {self.url('stranger')}", 60))
        self.assertRegex(command(self.vm, "dir certs.lrn", 2), r"CERTS +LRN +24 ")

    def test_refused(self):
        """Expired, another name, an unknown root: not with -k; no CERTS.DAT"""
        for server, why in [("expired", "a certificate has expired"),
                            ("elsewhere", "the certificate is for another name"),
                            ("stranger", "the certificate's issuer is not known")]:
            out = self.curl(f"-s {self.url(server)}", 60)
            self.assertIn(f"curl: (60) SSL certificate problem: {why}", out)
            self.assertIn("Hello", self.curl(f"-sk {self.url(server)}"))
        command(self.vm, "del certs.dat", 2)
        out = self.curl(f"-s {self.url('ec')}", 77)
        self.assertIn("CERTS.DAT cannot be read", out)

    @unittest.skipUnless(internet(), "no Internet")
    def test_internet(self):
        """lionscade.de: Let's Encrypt's ECDSA chain, from http with -L"""
        out = self.curl("-sIL http://lionscade.de/", wait=120)
        self.assertRegex(out, r"HTTP/1\.\d 200")


SSHD = pathlib.Path("/usr/bin/sshd")


class Sshd:
    """OpenSSH's sshd as this user, on a free port of 127.0.0.1: its own host
    key, the keys it lets in in its own authorized_keys"""

    def __init__(self, tmp, hostkey="ed25519", port=0):
        import subprocess
        self.tmp = tmp
        free = socket.socket()
        free.bind(("127.0.0.1", port))
        self.port = free.getsockname()[1]
        free.close()
        key = tmp / f"host_{hostkey}"
        if not key.exists():
            subprocess.run(["ssh-keygen", "-q", "-t", hostkey, "-N", "", "-f", key], check=True)
        self.auth = tmp / "authorized_keys"
        self.auth.touch()
        self.auth.chmod(0o600)
        (tmp / "sshd_config").write_text(
            f"Port {self.port}\nListenAddress 127.0.0.1\nHostKey {key}\nPidFile none\n"
            f"AuthorizedKeysFile {self.auth}\nStrictModes no\nUsePAM no\n"
            "PasswordAuthentication no\nKbdInteractiveAuthentication no\n")
        self.proc = subprocess.Popen([SSHD, "-D", "-e", "-f", tmp / "sshd_config"],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(50):
            with socket.socket() as c:
                if not c.connect_ex(("127.0.0.1", self.port)):
                    break
            time.sleep(0.1)
        self.hostkey = (str(key) + ".pub")

    def close(self):
        self.proc.terminate()
        self.proc.wait()


@unittest.skipUnless(SSHD.exists(), "no sshd")
class Ssh(unittest.TestCase):
    """SSH.EXE and SCP.COM against an sshd here, logged in as this user"""

    def setUp(self):
        import getpass, subprocess
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        self.sshd = Sshd(tmp)
        self.addCleanup(self.sshd.close)
        self.at = f"{getpass.getuser()}@10.0.2.2"
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "test",
                        "-f", tmp / "ID25519"], check=True)
        self.sshd.auth.write_text((tmp / "ID25519.pub").read_text())
        self.data = os.urandom(50000)
        (tmp / "DATA.BIN").write_bytes(self.data)
        (tmp / "IN.TXT").write_bytes(b"three\r\nlines\r\nhere\r\n")
        (tmp / "TWO.TXT").write_bytes(b"two\r\n")
        (tmp / "BACK.REF").write_bytes(self.data[::-1])
        self.remote = tmp / "remote"
        self.remote.mkdir()
        (self.remote / "there.bin").write_bytes(self.data[::-1])
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        files = [B / "ne2000.kmd", B / "tcpip.kmd", B / "ssh.exe", B / "scp.com", "fc",
                 tmp / "CONFIG.SYS", tmp / "DATA.BIN", tmp / "IN.TXT", tmp / "TWO.TXT",
                 tmp / "BACK.REF"]
        if self._testMethodName != "test_keygen":
            files.append(tmp / "ID25519")
        self.vm = VM(reference.lionsdos(tmp, files), extra=NIC)
        self.addCleanup(self.vm.close)
        self.vm.wait_for("A:\\>", 40)
        command(self.vm, "set SSHKEYDIR=A:\\", 2)

    def ssh(self, args, n=0, wait=60):
        out = command(self.vm, f"ssh -p {self.sshd.port} {args}", wait, "A:\\>")
        self.assertTrue(level(self.vm, n), f"not errorlevel {n}:\n{out}")
        return out

    def test_command(self):
        """A command and its errorlevel; stdin from a file; the host key kept,
        then known; another key refused"""
        out = self.ssh(f"-y {self.at} echo hello; exit 3", 3)
        self.assertIn("hello", out)
        self.assertIn("kept in A:\\KNOWN", out)
        out = self.ssh(f"{self.at} tr a-z A-Z < in.txt")
        self.assertIn("THREE\nLINES", out.replace("\r", ""))
        self.assertNotIn("kept", out)
        known = command(self.vm, "type known", 2)
        self.assertIn(f"[10.0.2.2]:{self.sshd.port} ssh-ed25519 ", known)
        command(self.vm, "copy known known.old", 2)
        self.sshd.close()
        self.sshd = Sshd(pathlib.Path(self.tmp.name), "ecdsa", self.sshd.port)
        self.addCleanup(self.sshd.close)
        self.sshd.auth.write_text((pathlib.Path(self.tmp.name) / "ID25519.pub").read_text())
        out = self.ssh(f"{self.at} echo no", 255)
        self.assertIn("has another host key", out)
        self.assertNotIn("\nno", out)

    def test_keygen(self):
        """-keygen with keys typed for the randomness; its key lets us in"""
        self.vm.type(keynames(f"ssh -keygen\n"))
        self.vm.wait_for("Type at random", 10)
        self.vm.type(keynames("lions roar at dawn " * 4))
        out = self.vm.wait_for("authorized_keys", 30)
        self.assertIn("A:\\ID25519 and A:\\ID25519.PUB written", out)
        pub = command(self.vm, "type id25519.pub", 2)
        line = re.search(r"ssh-ed25519 [A-Za-z0-9+/=]+ lionsdos", pub.replace("\n", "")).group(0)
        self.sshd.auth.write_text(line + "\n")
        self.assertIn("lions", self.ssh(f"-y {self.at} echo lions"))

    def test_scp(self):
        """50000 bytes there and back, FC; *.TXT, in small letters there; a
        file not there"""
        port, remote = self.sshd.port, self.remote
        out = command(self.vm, f"scp -y -P {port} data.bin {self.at}:{remote}/", 60, "A:\\>")
        self.assertTrue(level(self.vm, 0), out)
        self.assertEqual((remote / "data.bin").read_bytes(), self.data)
        out = command(self.vm, f"scp -q -P {port} {self.at}:{remote}/there.bin back.bin", 60, "A:\\>")
        self.assertTrue(level(self.vm, 0), out)
        self.assertIn("no differences", command(self.vm, "fc /b back.bin back.ref", 10, "FC:").lower())
        out = command(self.vm, f"scp -q -P {port} *.txt {self.at}:{remote}", 60, "A:\\>")
        self.assertTrue(level(self.vm, 0), out)
        self.assertEqual((remote / "two.txt").read_bytes(), b"two\r\n")
        self.assertTrue((remote / "in.txt").exists())
        out = command(self.vm, f"scp -q -P {port} {self.at}:{remote}/none.bin x.bin", 60, "A:\\>")
        self.assertTrue(level(self.vm, 1), out)
        self.assertIn("No such file", out)

    def test_terminal(self):
        """sh with a terminal: what it says on the screen, ~. ends it"""
        self.vm.type(keynames(f"ssh -y -t -p {self.sshd.port} {self.at} sh\n"))
        self.vm.wait_for("$", 30)
        self.vm.type(keynames("echo T=$TERM; tput cols\n"))
        screen = self.vm.wait_for("T=ansi", 10)
        self.assertRegex(screen, r"T=ansi\s+80")
        self.vm.type(keynames("\n~."))
        self.assertIn("Connection to 10.0.2.2 closed", self.vm.wait_for("closed", 10))


class Ftpd:
    """An FTP server on a port of this host, its files in root: passive
    only, and it says 127.0.0.1 there, as one behind a NAT would"""

    def __init__(self, root):
        self.root = root
        self.said = []
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(4)
        self.port = self.sock.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def close(self):
        self.sock.close()

    def serve(self):
        while True:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self.session, args=(conn,), daemon=True).start()

    def session(self, conn):
        conn.settimeout(120)
        f = conn.makefile("rwb", buffering=0)
        cwd, user, pasv, rnfr = pathlib.PurePosixPath("/"), None, None, None

        def say(text):
            f.write(text.encode() + b"\r\n")

        def local(name):
            path = (cwd / name) if name else cwd
            parts = [p for p in path.parts if p not in ("/", ".")]
            out = []
            for part in parts:
                if part == "..":
                    out and out.pop()
                else:
                    out.append(part)
            return self.root.joinpath(*out), "/" + "/".join(out)

        def data():
            c, _ = pasv.accept()
            pasv.close()
            c.settimeout(60)
            return c

        say("220-Lions' den FTP")
        say("220 ready")
        try:
            while line := f.readline():
                cmd, _, arg = line.decode().rstrip("\r\n").partition(" ")
                cmd = cmd.upper()
                self.said.append((cmd, arg))
                path, name = local(arg)
                if cmd == "USER":
                    user = arg
                    say("331 Password, please")
                elif cmd == "PASS":
                    say("230 Welcome" if (user, arg) == ("lion", "secret") else "530 No")
                    user = user if arg == "secret" else None
                elif not user:
                    say("530 Log in first")
                elif cmd == "TYPE":
                    say(f"200 Type set to {arg}")
                elif cmd == "SYST":
                    say("215 UNIX Type: L8")
                elif cmd == "PWD":
                    say(f'257 "{cwd}" is the current directory')
                elif cmd in ("CWD", "CDUP"):
                    path, name = local(arg if cmd == "CWD" else "..")
                    if path.is_dir():
                        cwd = pathlib.PurePosixPath(name)
                        say("250 OK")
                    else:
                        say("550 No such directory")
                elif cmd == "PASV":
                    pasv = socket.socket()
                    pasv.bind(("127.0.0.1", 0))
                    pasv.listen(1)
                    pasv.settimeout(30)
                    p = pasv.getsockname()[1]
                    say(f"227 Entering Passive Mode (127,0,0,1,{p >> 8},{p & 255})")
                elif cmd in ("LIST", "NLST"):
                    say("150 Here it comes")
                    with data() as c:
                        for entry in sorted(path.iterdir()):
                            if cmd == "LIST":
                                size = entry.stat().st_size
                                c.sendall(f"-rw-r--r-- 1 lion lion {size:8} Dec 26 12:00 "
                                          f"{entry.name}\r\n".encode())
                            else:
                                c.sendall(entry.name.encode() + b"\r\n")
                    say("226 Directory send OK")
                elif cmd == "RETR":
                    if not path.is_file():
                        pasv.close()
                        say("550 No such file")
                        continue
                    say(f"150 Opening BINARY mode data connection for {arg}")
                    with data() as c:
                        c.sendall(path.read_bytes())
                    say("226 Transfer complete")
                elif cmd == "STOR":
                    say("150 Ok to send data")
                    got = bytearray()
                    with data() as c:
                        while chunk := c.recv(4096):
                            got += chunk
                    path.write_bytes(got)
                    say("226 Transfer complete")
                elif cmd == "DELE":
                    path.unlink()
                    say("250 Deleted")
                elif cmd == "MKD":
                    path.mkdir()
                    say(f'257 "{name}" created')
                elif cmd == "RMD":
                    path.rmdir()
                    say("250 Removed")
                elif cmd == "RNFR":
                    rnfr = path
                    say("350 Ready for RNTO")
                elif cmd == "RNTO":
                    rnfr.rename(path)
                    say("250 Renamed")
                elif cmd == "QUIT":
                    say("221 Goodbye")
                    break
                else:
                    say("502 Not implemented")
        except Exception as e:
            self.said.append(("ERROR", repr(e)))
        finally:
            conn.close()


class Ftp(unittest.TestCase):
    LOSS = ""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        tmp = pathlib.Path(self.tmp.name)
        self.root = tmp / "root"
        self.root.mkdir()
        self.data = os.urandom(30000)
        (tmp / "UP.DAT").write_bytes(self.data)
        (self.root / "readme.txt").write_bytes(b"Roar!\r\n")
        (self.root / "pub").mkdir()
        (self.root / "pub" / "down.bin").write_bytes(bytes(reversed(self.data)))
        (tmp / "DOWN.REF").write_bytes(bytes(reversed(self.data)))
        self.ftpd = Ftpd(self.root)
        self.addCleanup(self.ftpd.close)
        script = ["user lion secret", "pwd", "put up.dat", "cd pub", "get down.bin",
                  "mkdir new", "rename /up.dat new/up.bin", "ls new", "cdup", "delete readme.txt",
                  "get nothing.txt", "quote SYST", "bye"]
        (tmp / "SCRIPT.TXT").write_bytes("\r\n".join(script).encode() + b"\r\n")
        (tmp / "CONFIG.SYS").write_bytes(b"MODULE=NE2000.KMD\r\nMODULE=TCPIP.KMD\r\n")
        files = [B / "ne2000.kmd", B / "tcpip.kmd", B / "ftp.com", "fc", "find",
                 tmp / "CONFIG.SYS",
                 tmp / "UP.DAT", tmp / "DOWN.REF", tmp / "SCRIPT.TXT"]
        self.vm = VM(reference.lionsdos(tmp, files), extra=lossy(self.LOSS))
        self.addCleanup(self.vm.close)
        self.vm.wait_for("A:\\>", 40)

    def test_script(self):
        """Commands from a file: up, down, directories, names, a file that is
        not there (errorlevel 1), a command as it is"""
        out = command(self.vm, f"ftp -n 10.0.2.2 {self.ftpd.port} < script.txt > out.txt",
                      180, "A:\\>")
        self.assertTrue(level(self.vm, 0) is False and level(self.vm, 1), out)
        self.assertEqual((self.root / "pub" / "new" / "up.bin").read_bytes(), self.data)
        self.assertFalse((self.root / "readme.txt").exists())
        out = command(self.vm, "fc /b down.bin down.ref", 10, "FC:")
        self.assertIn("no differences", out.lower())
        self.assertNotIn("nothing.txt", command(self.vm, "dir", 3).lower())
        self.assertIn(("PASS", "secret"), self.ftpd.said)
        self.assertNotIn("ERROR", [c for c, _ in self.ftpd.said], self.ftpd.said)
        out = command(self.vm, "type out.txt", 3)       # (the end of it)
        for line in ("up.bin", "550 No such file", "215 UNIX Type: L8", "221 Goodbye"):
            self.assertIn(line, out)
        for word, lines in (("220", ["220-Lions' den FTP", "220 ready"]),
                            ("Conn", ["Connected to 10.0.2.2."]),
                            ("pwd", ["ftp> pwd"]),
                            ("current", ['257 "/" is the current directory']),
                            ("up.dat", ["local: up.dat remote: up.dat"])):
            out = command(self.vm, f'find "{word}" out.txt', 5, "A:\\>")
            for line in lines:
                self.assertIn(line, out)
        out = command(self.vm, 'find "bytes" out.txt', 5, "A:\\>")
        self.assertRegex(out, r"30000 bytes sent in \d+\.\d secs")
        self.assertRegex(out, r"30000 bytes received in \d+\.\d secs")

    def test_login(self):
        """At the keyboard: the name and the password (not shown), ls, a
        wrong command, bye"""
        command(self.vm, f"ftp 10.0.2.2 {self.ftpd.port}", 20, "Name (10.0.2.2):")
        self.vm.type(keynames("lion\n"))
        self.vm.wait_for("Password:", 10)
        self.vm.type(keynames("secret\n"))
        self.vm.wait_for("200 Type set to I", 10)
        self.assertNotIn("secret", self.vm.screen())
        self.vm.type(keynames("ls\n"))
        self.vm.wait_for("226 Directory send OK", 20)
        self.assertIn("readme.txt", self.vm.screen())
        self.vm.type(keynames("frobnicate\n"))
        self.vm.wait_for("?Invalid command.", 5)
        self.vm.type(keynames("bye\n"))
        self.vm.wait_for("221 Goodbye", 10)

    def test_refused(self):
        out = command(self.vm, "ftp 10.0.2.2 1", 20, "ftp>")
        self.assertIn("ftp: 10.0.2.2: connection refused", out)
        self.vm.type(keynames("ls\n"))
        self.vm.wait_for("Not connected.", 5)
        self.vm.type(keynames("quit\n"))


@unittest.skipUnless(BOX, "loses frames on 86Box only (tests/86box/network.patch)")
class CurlLoss(Curl):
    """The 60000 bytes, with 5 % of the frames lost each way"""
    LOSS = ",loss=5"
    test_headers = test_redirects = test_errors = test_internet = None


@unittest.skipUnless(BOX, "loses frames on 86Box only (tests/86box/network.patch)")
class FtpLoss(Ftp):
    """The script, with 5 % of the frames lost each way"""
    LOSS = ",loss=5"
    test_login = test_refused = None


class NetSetup(unittest.TestCase):
    """NETSETUP from the network diskette in B: onto a hard disk with
    LionsDOS: it finds the card and its IRQ, copies the files into C:\\DOS
    and puts its lines into CONFIG.SYS and AUTOEXEC.BAT, those of others
    kept, its own of before gone; the PC starts with the network then.
    Again from C:\\DOS, with the driver loaded: the card's line stays, a
    fixed address, and nothing copied."""

    def answer(self, vm, answers):
        seen = []
        for wait, typed in answers:
            seen.append(vm.wait_for(wait, 60))
            vm.type(keynames(typed + "\n"))
        return "\n".join(seen + [vm.wait_for("network starts with the next start", 120)])

    def test_setup(self):
        from test_setup import CHS, files, text
        from mkimage import build
        import mkdist
        tmp = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        hd, net = tmp / "hd.img", tmp / "net.img"
        (tmp / "config.sys").write_bytes(b"FILES=30\r\nmodule = c:\\old\\tcpip.kmd ip=1.2.3.4\r\nBUFFERS=20")
        (tmp / "autoexec.bat").write_bytes(b"@echo off\r\nset tz=UTC\r\necho my own\r\n")
        build(hd, "hd", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (B / "command.com", "COMMAND.COM"),
               (tmp / "config.sys", "CONFIG.SYS"), (tmp / "autoexec.bat", "AUTOEXEC.BAT")], chs=CHS)
        names = [f for f in mkdist.NET if (B / f).exists()]
        (tmp / "readme.txt").write_bytes(b"not copied\r\n")
        build(net, "720", B / "boot.bin", B / "mbr.bin",
              [(B / f, f.upper()) for f in names] + [(tmp / "readme.txt", "README.TXT")])
        with VM(str(hd), hd=True, keep=True, b=net, extra=NIC) as vm:
            vm.wait_for("C:\\>", 40)
            vm.type(keynames("b:netsetup\n"))
            screen = self.answer(vm, [("Which (1-2, Enter for 1)?", ""), ("Enter for UTC:", "mars/olympus"),
                                      ("Enter for UTC:", "europe/berlin"), ("NTPDATE (Y/N)?", "y")])
        self.assertIn(f"NE2000 at 300h, address {MAC}", screen)
        self.assertIn("It uses IRQ 3", screen)
        self.assertIn("TZ.DAT does not know that zone.", screen)
        self.assertNotIn("README.TXT", screen)
        self.assertEqual(files(hd, "::DOS"), sorted(f.upper() for f in names))
        self.assertEqual(text(hd, "CONFIG.SYS"), "FILES=30\nBUFFERS=20\n"
                         "MODULE=C:\\DOS\\NE2000.KMD IO=300 IRQ=3\nMODULE=C:\\DOS\\TCPIP.KMD\n")
        self.assertEqual(text(hd, "AUTOEXEC.BAT"), "@echo off\necho my own\n"
                         "SET TZ=Europe/Berlin\nC:\\DOS\\NTPDATE\n")
        with VM(str(hd), hd=True, keep=True, extra=NIC) as vm:
            screen = vm.wait_for("C:\\>", 90)
            self.assertIn("TCPIP: 10.0.2.15, mask 255.255.255.0, gateway 10.0.2.2, DNS 10.0.2.3", screen)
            vm.type(keynames("cls\nc:\\dos\\netsetup\n"))
            screen = self.answer(vm, [("Enter for 1)?", "2"), ("(as 192.168.1.20):", "10.0.2.300"),
                                      ("(as 192.168.1.20):", "10.0.2.16"), ("Enter for 255.255.255.0", ""),
                                      ("(Enter for none):", "10.0.2.2"), ("(Enter for the gateway):", "10.0.2.3"),
                                      ("Enter for UTC:", "<+0530>-5:30"), ("NTPDATE (Y/N)?", "n")])
        self.assertIn("A packet driver is loaded", screen)
        self.assertNotIn("Copying", screen)
        self.assertEqual(text(hd, "CONFIG.SYS"), "FILES=30\nBUFFERS=20\nMODULE=C:\\DOS\\NE2000.KMD IO=300 IRQ=3\n"
                         "MODULE=C:\\DOS\\TCPIP.KMD IP=10.0.2.16 MASK=255.255.255.0 GW=10.0.2.2 DNS=10.0.2.3\n")
        self.assertEqual(text(hd, "AUTOEXEC.BAT"), '@echo off\necho my own\nSET TZ="<+0530>-5:30"\n')
        with VM(str(hd), hd=True, extra=NIC) as vm:
            screen = vm.wait_for("C:\\>", 40)
            self.assertIn("TCPIP: 10.0.2.16", screen)
            vm.type(keynames("cls\nc:\\dos\\ping -c 1 10.0.2.2\n"))
            self.assertIn("1 received", vm.wait_for("packet loss", 20))



class Files(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


class Update(unittest.TestCase):
    """LDUPDATE: an "old" LionsDOS on C:, the network on it (CMDLITE.COM as
    the shell, XCOPY.COM and PING.COM junk); a server with mkdist's 1.44 MB
    disk and its latest.txt, which says 9.9. Not newer with /SERVER, a
    damaged image refused; then updated, the network too, CONFIG.SYS and
    AUTOEXEC.BAT as they were, LDUPDATE.CFG kept and nothing left in C:\\"""

    def test_update(self):
        from test_setup import CHS, files, text, data
        from test_tools import fsck
        from mkimage import build
        import functools, mkdist, zlib
        tmp = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        web = tmp / "web"
        disk, = mkdist.make(web / "now", formats=["1440"])
        lines = (web / "now/latest.txt").read_bytes().split(b"\r\n")
        self.assertEqual(lines[0], f"LionsDOS {mkdist.version()[0]}".encode())
        self.assertEqual(lines[1], f"{disk.name} {zlib.crc32(disk.read_bytes()):08X}".encode())
        (web / "new").mkdir()
        disk.rename(web / "new" / disk.name)
        (web / "new/latest.txt").write_bytes(b"\r\n".join([b"LionsDOS 9.9"] + lines[1:2] + [b"All new.", b"Really."]))
        (web / "bad").mkdir()
        (web / "bad" / disk.name).write_bytes(bytes(2048))
        (web / "bad/latest.txt").write_bytes(b"LionsDOS 9.9\n" + lines[1] + b"\n")
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Files, directory=str(web)))
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        port = server.server_address[1]

        hd = tmp / "hd.img"
        lite = tmp / "lite"
        lite.write_bytes((B / "cmdlite.com").read_bytes() + bytes(16))
        junk = tmp / "junk"
        junk.write_bytes(b"old")
        config = b"FILES=25\r\nMODULE=C:\\DOS\\NE2000.KMD\r\nMODULE=C:\\DOS\\TCPIP.KMD\r\n"
        (tmp / "config.sys").write_bytes(config)
        (tmp / "autoexec.bat").write_bytes(b"@echo off\r\nPATH C:\\DOS\r\n")
        (tmp / "ldupdate.cfg").write_bytes(b"; where\r\nserver=10.0.2.2:%d/new\r\n" % port)
        build(hd, "hd", B / "boot.bin", B / "mbr.bin",
              [(B / "lionsdos.sys", "LIONSDOS.SYS"), (lite, "COMMAND.COM"), (lite, "DOS/CMDLITE.COM"),
               (junk, "DOS/XCOPY.COM"), (junk, "DOS/PING.COM"), (tmp / "config.sys", "CONFIG.SYS"),
               (tmp / "autoexec.bat", "AUTOEXEC.BAT"), (tmp / "ldupdate.cfg", "DOS/LDUPDATE.CFG")]
              + [(B / f, "DOS/" + f.upper()) for f in ("mount.com", "loadmod.com", "imgdisk.kmd", "ne2000.kmd",
                                                     "tcpip.kmd", "curl.com", "ldupdate.com")], chs=CHS)
        with VM(str(hd), hd=True, keep=True, extra=NIC) as vm:
            vm.wait_for("C:\\>", 90)
            out = command(vm, f'ldupdate /server "http://10.0.2.2:{port}/now"', 60, "C:\\>")
            self.assertIn(f"Asking http://10.0.2.2:{port}/now/", out)
            self.assertIn(f"Nothing newer: the server has LionsDOS {mkdist.version()[0]}.", out)
            self.assertTrue(level(vm, 0, "C:\\>"))
            vm.type(keynames(f"cls\nldupdate /server:10.0.2.2:{port}/bad/\n"))
            vm.wait_for("Y/N)?", 60)
            vm.type(keynames("y\n"))
            out = vm.wait_for("start LDUPDATE again.", 120)
            self.assertIn("2048 of 2048 bytes", out)
            time.sleep(1)
            self.assertTrue(level(vm, 1, "C:\\>"))
            vm.type(keynames("cls\nldupdate\n"))
            out = vm.wait_for("Y/N)?", 60)
            self.assertIn(f"Asking http://10.0.2.2:{port}/new/", out)
            self.assertIn("LionsDOS 9.9 is there.\n\nAll new.\nReally.\n\nUpdate LionsDOS on C: to it", out)
            vm.type(keynames("y\n"))
            out = vm.wait_for("Restart the PC.", 900)
            self.assertIn("LionsDOS on C: is updated.", out)
            time.sleep(3)
            self.assertTrue(level(vm, 0, "C:\\>"))
        self.assertEqual(data(hd, "COMMAND.COM"), (B / "cmdlite.com").read_bytes())
        self.assertEqual(data(hd, "DOS/XCOPY.COM"), (B / "xcopy.com").read_bytes())
        self.assertEqual(data(hd, "DOS/PING.COM"), (B / "ping.com").read_bytes())
        self.assertEqual(data(hd, "LIONSDOS.SYS"), (B / "lionsdos.sys").read_bytes())
        self.assertEqual(data(hd, "CONFIG.SYS"), config)
        self.assertEqual(text(hd, "AUTOEXEC.BAT"), "@echo off\nPATH C:\\DOS\n")
        self.assertIn("LDUPDATE.CFG", files(hd, "::DOS"))
        self.assertIn("NETSETUP.COM", files(hd, "::DOS"))
        self.assertNotIn(b"the network", data(hd, "DOS/README.TXT").split(b"\r\n")[0])
        self.assertFalse({"LDUPDATE.IMG", "LDUPDATE.TXT"} & set(files(hd)))
        fsck(self, hd, CHS[2])
        with VM(str(hd), hd=True, extra=NIC) as vm:
            self.assertIn("TCPIP: 10.0.2.15", vm.wait_for("C:\\>", 90))


if __name__ == "__main__":
    unittest.main()
