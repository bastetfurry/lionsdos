# Networking (plan, branch `network`)

An **extension** of ours: MS-DOS 5 has no network of its own. LionsDOS gets
an Ethernet driver, a resident TCP/IP stack and the tools one knows from
Unix, on a disk of their own.

**Not yet tested on real hardware.** Every test so far ran against
emulated cards, QEMU's and 86Box's NE2000 and NE1000. The IRQ detection of
NETSETUP and the timing of the 8-bit transfers on an XT have not met a real
card. Reports are very welcome.

## Decisions

- **The driver is a packet driver** (FTP Software's specification 1.11,
  INT 60h to 80h), in a module: `NE2000.KMD`. So mTCP, WATTCP programs and
  Arachne run on it too, and other cards' packet drivers (Crynwr's) run
  under our stack. Our own code; Crynwr's drivers are not copied.
- **The stack is resident**, `TCPIP.KMD`, on top of any packet driver: one
  copy, DHCP once at the start, small tools. It costs conventional memory
  while it is loaded; on a machine with upper memory `MODULE=`/`LOADMOD`
  put it there, and `LOADMOD /U TCPIP` gives it back.
- **Assembly** for the driver, the stack and the plain tools (`PING`,
  `TELNET`, `FTP`, `CURL` for http). **C with Open Watcom** (as `LUA.EXE`)
  for what needs cryptography: `SSH`, `SCP` and https in `CURL`. Nobody
  will log in by SSH from a 4.77 MHz XT, so speed there is not a goal; they
  must work against a current OpenSSH (curve25519, ed25519,
  chacha20-poly1305 or aes-ctr).
- **Distribution:** on 360 and 720 KB a disk of its own, `LIONSNET`,
  with its own `NETSETUP`; on 1.2 and 1.44 MB the same files in a folder
  `NET` (the 720 KB disk has 89 KB free, the network takes 230).

## Parts, in the order they are built

1. (done) **`NE2000.KMD`**: NE2000 and NE1000 (DP8390 with remote DMA).
   `MODULE=NE2000.KMD [INT=60] [IO=300] [IRQ=3] [/8]`. Byte transfers on an
   8088/8086 (8-bit slot) or with `/8`, word transfers otherwise on an
   NE2000. Basic and extended functions of the specification; handles with
   type filters; its own stack for the receivers it calls; `LOADMOD /U`.
   Test: `PKTTEST.COM` asks QEMU's gateway for its address by ARP.
2. (done) **`TCPIP.KMD`**: ARP, IPv4, ICMP echo, UDP, DNS, the DHCP client; an
   interface for programs (sockets, through a far entry found by INT 2Fh).
   `PING`, `IPCONFIG` (shows, renews), `HOST`. Tested out on the Internet
   with lionscade.de, which its owner lets us ping.
3. (done) **TCP** in `TCPIP.KMD`: up to two connections, `TCP=` at load
   time says how many. `NC` (as netcat) to try it.
4. (done) **`NTPDATE`**: the date and time from an NTP server, for the
   certificates and keys later; the zone as on Linux, `TZ=Europe/Berlin`
   (the tz database's names, their rules in a file built from the host's
   `/usr/share/zoneinfo`), or a POSIX string as `TZ=CET-1CEST,M3.5.0,M10.5.0/3`
   (in quotes if it has `<>`: `SET TZ="<+0530>-5:30"`).
5. (done) **`TELNET`** with VT100/ANSI.
6. (done) **`FTP`**, passive mode.
7. (done) **`CURL`**, http GET to a file or the screen; with curl's
   errorlevels, the base for an updater.
8. (https done) **C library** for `TCPIP.KMD` (Open Watcom), cryptography
   (X25519, ChaCha20-Poly1305, SHA-2, HMAC, HKDF, ECDSA P-256/P-384, RSA),
   checked against test vectors; https in `CURL` (TLS 1.3, `CURLS.EXE`);
   (done) **`SSH`** and **`SCP`** (`SSH.EXE`, Ed25519).
9. (done) **`NETSETUP`** and the disk: finds the card, asks DHCP or fixed address,
   writes `CONFIG.SYS`/`AUTOEXEC.BAT`, copies the files.
10. (done) **`LDUPDATE`**: the next LionsDOS from the web page, or from a
   server or proxy of one's own.

## Done so far

**`NE2000.KMD`** keeps 2 KB, 512 bytes of it the stack for receivers. mTCP's
`DHCP`, `PING` and `PKTTOOL` run on it, with words and with bytes.

**`TCPIP.KMD`** keeps 13.3 KB without TCP connections, 4 KB more for each
one: 5 KB of code, two frames of 1514 bytes (one coming in, one going
out), a queue of 3.1 KB for frames handled later, three UDP sockets with
640 bytes each for what waits there, eight ARP entries.

    MODULE=TCPIP.KMD [INT=60] [TCP=2] [IP=a.b.c.d [MASK=] [GW=] [DNS=]]

Without `IP=` it asks DHCP while it loads ("TCPIP: asking DHCP", a few
seconds). With both modules a 640 KB PC has 591 KB free for programs.

- **Finding it:** by its name in the kernel's list of modules
  (`INT 2Fh AX=4C44h BX=5`); its entry is right behind the module's header,
  at offset 26, and called far with AH = the function. No interrupt of its
  own. [utils/tcpip.inc](../utils/tcpip.inc) has the functions, errors and
  structures; [utils/net.inc](../utils/net.inc) what the tools share.
- **Functions:** settings (read, set), DHCP, a name's address, the time in
  the timer's counts, echo out and the last echo back, UDP sockets (open,
  send, receive, close).
- **Receiving:** the packet driver's receiver deals with most frames at
  once, while the driver's interrupt runs: data for a socket into its
  buffer, an echo reply into a record. A question to us, ARP or ping, is
  answered in the frame's own buffer, and the answer waits in a queue; so do
  TCP's segments. Each call of a program works through the queue first,
  then sends what TCP has to: so nothing is sent from inside the interrupt,
  which some vendors' drivers would not like, and a connection changes only
  between calls. With no program calling, nobody is answered; a full queue
  drops the frame (TCP sends it again).
- **TCP:** functions to open (connect or listen), send, receive, ask the
  state, close one's side (FIN), free and reset; none of them waits but
  freeing, up to 5 s for the FIN's ACK. Each connection has 2 KB rings
  each way: what we sent stays until it is acknowledged; our window is
  what is free of the other. Segments out of order are dropped (the other
  side sends them again); the first not acknowledged goes again after 1 s,
  doubled each time, six times before it gives up; a window of 0 is asked
  about with one byte. MSS 1460 both ways.
- **Its buffers lie behind the file:** the start-up code first moves itself
  to 14 KB into the block and runs there, so the file holds no zeros
  (5.8 KB). The TCP connections lie over the start-up code, cleared as it
  ends; `TCP=0` keeps none of them.
- **The time:** the BIOS's ticks and the timer's count, 1193182 a second.
  It never goes back: QEMU counts the timer round before the tick's
  interrupt comes, and so may a real PC for a moment.

**`PING`** (as Linux's: `-c`, `-s`, until Esc), **`HOST`**, **`IPCONFIG`**
(shows; `/RENEW`; a fixed address), **`NC`** (connects or listens;
standard input out, what comes in to the standard output). 1 to 1.8 KB each.

**`NTPDATE`** (3.2 KB) asks an NTP server (SNTP, version 4), takes half the
way there and back into account, and sets DOS's date and time and, on an
AT, the battery clock: `CLOCK$` writes it, as MS-DOS's does, so `DATE`
and `TIME` keep theirs, too. The zone: `TZ` names one of the tz database's, looked
up in `TZ.DAT` (6.9 KB, 597 zones, 93 rules; `tools/mktz.py` builds it from
`utils/tz.txt`, which `mktz.py --update` takes from the host's
`/usr/share/zoneinfo`), or is a POSIX string; daylight saving by its
`Mm.w.d/time` rules, in either hemisphere; NTP's seconds past 2036 too.

**`TELNET`** (5.5 KB) negotiates echo, suppress-go-ahead, the terminal type
(`ANSI`) and the window's size, and refuses the rest. The terminal,
[utils/vt.inc](../utils/vt.inc), for `SSH` later too, writes through the
BIOS, so it works on any adapter: cursor movement, erasing, inserting and
deleting lines and characters, the scroll region, colours (16, bold,
blinking, reverse), deferred wrapping at the last column, the DEC line
drawing set in G0 and G1, ESC [ 6 n and ESC [ c answered; the cursor keys
in both modes, Home/End/Insert/Delete/Page keys, F1 to F12. UTF-8 is
shown as the PC's characters, 369 of them, heavy and double lines as the
nearest ones, accents dropped where the PC has no letter
([tools/mkcp437.py](../tools/mkcp437.py)); `-R` takes the bytes as they
are, for BBSes, and so does ANSI's ESC [ 11 m.

**`CURL`** (3.7 KB) asks as HTTP/1.0 with a `Host:` line, so the server
neither keeps the connection nor sends the body in chunks; it trusts
`Content-Length:` where there is one (more is cut, less is curl's error
18). curl's options `-o -O -s -f -i -I -L -H` and its errorlevels (1, 2,
3, 6, 7, 8, 18, 22, 23, 28, 42, 47, 52, 55, 56), so an updater in a batch
file can tell what went wrong; unlike curl, a file not complete is
deleted. `-L` follows up to 20 times: whole URLs, paths, and names beside
the last path; to https it stops with error 1.

**`FTP`** (4.2 KB), as Unix's: the commands come from the standard input,
so `FTP -n host < SCRIPT.TXT` runs a script (shown as if typed). Always
passive, and the data connection goes to the address the control
connection went to, not to the one in the `227` reply (behind NAT, or
SLiRP, that one is wrong). Binary by default; ASCII changes nothing, as
DOS and the wire both end lines with CR LF. Errorlevel 1 if any command
failed.

Both stand on [utils/conn.inc](../utils/conn.inc): connect and wait,
send all, receive with 60 s without a byte as the limit, lines; Esc,
Ctrl-C and Ctrl-Break stop the waiting, and what is open is reset.
The network tools take words in quotes now (net.inc's `nextarg`), for `-H`.

**https** is [netc/](../netc), C for Open Watcom (`-ml -0`), which
also builds on Linux against sockets for quick tests (`make curls-host`,
`make cryptest-host`). `CURL.COM` hands an https URL to `CURLS.EXE`
beside it, with its command line as it came; `CURLS` does http too, and
`-k` (no check) and `-v` (the steps and their times).

- `crypto.h`: SHA-256/384/512, HMAC, HKDF, ChaCha20-Poly1305, X25519,
  ECDSA P-256/P-384, RSA PKCS#1 v1.5 and PSS. One Montgomery core,
  16-bit limbs, for all of them (`bn.c`); its inner loops in
  `bnasm.asm`: `muladd`, `sqrfix` (squares cost half) and `redc`, the
  reduction for primes of few terms (2^255 - 19, P-256, P-384) without
  multiplying. ECDSA: both scalars at once in 2-bit windows over a table
  of 16 points, and the end compared as X = r Z^2, without inverting.
- `tls.c`: TLS 1.3 client, TLS_CHACHA20_POLY1305_SHA256 with X25519 only
  (a HelloRetryRequest or a TLS 1.2 server is an error), records up to
  16 KB, KeyUpdate, tickets passed over.
- `x509.c`: DER, names (wildcards, IP addresses), dates (a day of slack:
  the clock is local time), the chain up to a root of `CERTS.DAT`
  ([tools/mkcerts.py](../tools/mkcerts.py) from `utils/roots.txt`,
  Mozilla's roots with RSA, P-256 or P-384 keys: 112, 37 KB; the keys
  are random, so it does not compress), and `CERTS.LRN`: the CA
  certificates found good, so the next chain ends there.
- `net.c` and `dosasm.asm` call `TCPIP.KMD`; `rand.c` is a SHA-256 pool
  fed with the timer and the times packets came.

Time on a 4.77 MHz 8088 (MartyPC, `CRYPTEST.EXE`): X25519 60 s, ECDSA
P-256 109 s, P-384 298 s, RSA-2048 52 s, RSA-4096 207 s, SHA-256 and
ChaCha20-Poly1305 well under a second for a record. A server waits 300 s
(Apache's `Timeout`) for our Finished after its certificates, then 20 s
for the request, so all checks must fit into those 300 s. Against
lionscade.de (P-384 all the way) an XT needs 12 minutes there even with
`CERTS.LRN`: **no https on XTs**, their users have a proxy for old
machines anyway. 286 at 8 MHz (86Box): X25519 10 s, P-256 19 s, P-384
52 s, RSA-2048 8 s, so its handshake fits. 486DX-33: 64 KB from
lionscade.de in 38 s the first time, 22 s with `CERTS.LRN`.

**SSH** is `SSH.EXE` ([netc/ssh.c](../netc/ssh.c) the protocol,
[netc/sshmain.c](../netc/sshmain.c) the program); `SCP.COM` (524 bytes)
starts it with `/SCP` first, as `CURL` starts `CURLS`, so the 79 KB are
on the disk once.

- Key exchange curve25519-sha256 with strict kex (OpenSSH's answer to
  Terrapin), cipher chacha20-poly1305@openssh.com (ChaCha20 as the IETF
  has it, with the counter's top word 0), host keys Ed25519, ECDSA P-256
  and P-384, RSA with rsa-sha2-512/256. OpenSSH 10 warns that
  curve25519 is not post-quantum; it still takes it.
- Logging in: an Ed25519 key, then the password, then
  keyboard-interactive. Keys in `%SSHKEYDIR%` (`C:\DOS\SSHKEYS`):
  `ID25519` in OpenSSH's own form, not encrypted, `ID25519.PUB`, `KNOWN`
  as `known_hosts` (`[host]:port` for other ports). `SSH -keygen` takes
  its randomness from the times between keys typed; `net_stamp` reads
  the timer chip itself when `TCPIP.KMD` is not there.
- [netc/ed25519.c](../netc/ed25519.c): extended coordinates on the same
  Montgomery numbers; d, sqrt(-1) and the base point worked out at the
  start. Checked against 60 signatures of Python's `cryptography`.
- The terminal is TELNET's `vt.inc`, linked in by
  [netc/vtc.asm](../netc/vtc.asm) as a segment of its own (DS = CS).
  `pty-req` with `ansi`; `~.` after Enter ends it.
- SCP speaks the old protocol (`scp -t`, `scp -f` there), which every
  OpenSSH server still has; DOS's names go in small letters; `*` and `?`
  here. Not yet: `-r`, `-p`.

The C library now builds without `-zt`, so zeroed buffers go into
DGROUP's BSS and not into the file (`SSH.EXE` 103 to 79 KB, `CURLS.EXE`
77 to 70).

Not yet: urgent data; TCP has no window scaling, timestamps or SACK and
does not measure the time a round takes; a lease is not renewed by itself; IP fragments are dropped,
and so are headers with options.

**NETSETUP** ([utils/netsetup.asm](../utils/netsetup.asm), 4 KB) does
what SETUP does for the system:

- The card at the ports NE2000.KMD tries; NE1000 or NE2000 by its address
  PROM, all 16 pairs compared (an NE1000's address may begin 00 00). Its
  IRQ: a remote DMA of two bytes with that interrupt on, interrupts off,
  and the 8259's request register read before and after (the second one's
  too on an AT); the line stays up until the ISR is cleared, so no handler
  is needed. A remote DMA of no bytes, as Linux probes, only pulses the
  line in 86Box, too short for the register. No IRQ, or more than one: it
  asks. A packet driver loaded already: the card is left alone.
- DHCP or a fixed address (mask, gateway, name server); the zone checked
  against TZ.DAT and written as TZ.DAT spells it, a POSIX string in quotes
  when it has `<>`; NTPDATE at each start or not.
- Copies the diskette's files but its `.TXT` into `C:\DOS` (or the folder
  given; `SET SSHKEYDIR=` then follows it). In CONFIG.SYS and AUTOEXEC.BAT
  it removes the lines it writes (`MODULE=` with NE2000.KMD or TCPIP.KMD,
  any path; `SET TZ=`, `SET SSHKEYDIR=`, `NTPDATE`) and adds its own at
  the end, so running it again changes them instead of adding more.

**LDUPDATE** ([utils/ldupdate.asm](../utils/ldupdate.asm), 2.5 KB) puts
together what is there: CURL fetches, MOUNT mounts, SETUP /U installs.

- The server holds `latest.txt` beside the 1.44 MB disk (it has all of
  it, the network in `NET`); `tools/mkdist.py` writes it: `LionsDOS 0.6`,
  then the image's name and CRC-32, then what is new, from
  [NEWS.txt](NEWS.txt). Publish both together.
- The server: https://bastetfurry.github.io/lionsdos/, `/SERVER url`, or
  `SERVER=url` in `LDUPDATE.CFG` next to it. GitHub Pages only serves
  https, which an XT has not: there the user names a proxy of their own;
  we run none. The file names are put behind the url as they are, so a
  proxy's `...?url=` works.
- Newer is the version against the running kernel's (INT 2Fh AX=4C44h
  BX=0; the number and the banner come from `kernel/defs.inc`).
- The image goes to `C:\LDUPDATE.IMG` and is checked: CRC-32, as zlib's,
  enough for a broken download; https or one's own proxy is the trust.
  Then MOUNT to the first free letter from D:, `SETUP /U` from it, `MOUNT
  /D`, and the image deleted. SETUP /U copies the folder `NET` too where
  `C:\DOS\TCPIP.KMD` is, so LDUPDATE, CURL and the stack are new as well.

## Tests

QEMU: `-netdev user` with `-device ne2k_isa,iobase=0x300,irq=3`; its user
network has DHCP (10.0.2.15), a gateway (10.0.2.2) and DNS (10.0.2.3), and
`guestfwd`/`hostfwd` reach servers the tests start on the host (telnet,
ftp, http, an sshd of its own on a free port). The same tests run on 86Box
(`PC=86box`) with its Novell NE2000 and SLiRP; our patch,
[tests/86box/network.patch](../tests/86box/network.patch), lets it lose a
share of the frames at random each way (`-netdev user,...,loss=5` in the
tests, `NET_LOSS` for 86Box) and binds its forwarded ports to 127.0.0.1.
TCP passes with 5 % lost each way in the suite, and with 20 % by hand.
TELNET logs in to a telnet service in the test that checks the options
and draws a screen of escape sequences, which the test reads back from
the video memory. CURL fetches from a web server in the test (60000
bytes, redirects, 404, a body cut short) and, with the Internet, sees
lionscade.de send http on to https; FTP runs a script against an FTP
server in the test that names 127.0.0.1 in its passive replies; both
again with 5 % lost on 86Box. CURLS fetches by https from servers in the
test with certificates of the test's own roots (P-256 under P-384, RSA
with PSS, one with a CA between it and the root, for `CERTS.LRN`) and
must refuse those expired, for another name or of an unknown root.
SSH logs in to an sshd of the test's own (OpenSSH, as this user, on a free
port of 127.0.0.1, its own host key and `authorized_keys`): a command and
its errorlevel, a file as its input, a key made with `-keygen` on DOS,
`SCP` both ways and with `*.TXT`, the terminal with `sh` (`$TERM`, `tput
cols`, `~.`), another host key refused. Passwords are not tested: an sshd
that is not root cannot check them.
NETSETUP runs from a diskette in B: onto a hard disk with a CONFIG.SYS and
AUTOEXEC.BAT of their own (an old TCPIP.KMD line, a SET TZ): the card and
IRQ 3 found, an unknown zone refused, the files copied, the lines as they
should be; that disk starts with DHCP; NETSETUP again from C:\DOS with the
driver loaded, a fixed address and a POSIX zone, and it starts with that and
pings. In QEMU and on 86Box; by hand on 86Box's IBM XT, an NE1000 at 320h
and IRQ 5 (86Box never raises IRQ 2 for its NE2000 cards).
LDUPDATE updates an "old" C: with the network from a web server here with
mkdist's 1.44 MB disk and a latest.txt saying 9.9 (LDUPDATE.CFG names it,
without http:// and a /); before that one saying the version that runs
(/SERVER), nothing newer, and a damaged image, refused and deleted. After
it the system, C:\DOS and the network are new, CMDLITE.COM still the shell,
CONFIG.SYS and AUTOEXEC.BAT as they were, nothing left in C:\; the disk
checks clean and starts with the network.
mTCP's tools on our driver
as the reference for the packet driver interface.
