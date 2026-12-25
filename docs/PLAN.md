# LionsDOS plan

A DOS written from scratch that runs on an XT, plays the classics, and lets
anyone put their own DOS game on a web page.

## Decisions

- **From scratch**, in 8086 assembly (NASM, `cpu 8086`). The MIT-licensed
  MS-DOS 4.0 source may be used as a reference. No DR-DOS/OpenDOS source.
- **License:** GPLv3.
- **Compatibility target:** MS-DOS 5. DR-DOS private APIs are out of scope;
  nice DR-DOS features are welcome.
- **Minimal system:** `LIONSDOS.SYS` and `COMMAND.COM`, nothing else needed.
- **Memory target:** at least 580 KB free on a 640 KB XT.

## Must run

| Software | What it is expected to exercise |
|---|---|
| Monkey Island 1, Loom | file I/O, memory, mouse, AdLib, disk prompts |
| Catacomb Abyss, Catacomb 3-D | EXE loading, EGA, optional XMS/EMS |
| Commander Keen | same, plus timing |
| Norton Commander 4 and its terminal | running child programs, internals, serial port |
| QBasic | large EXE, file I/O; the user supplies it, we never ship it |

The second column is an assumption until each program has been traced.

## Design rules

1. **Compare, don't guess.** Behaviour is checked by running the same test
   program on LionsDOS and on MS-DOS 5. A test must be seen to fail once.
2. **ROM-able later.** Kernel code never writes to its own segment, data is
   separate, and start-up code does not assume it was loaded from a disk.
3. **MS-DOS 5 layouts** for the structures programs peek at: PSP, MCB, List of
   Lists, SFT, CDS, SDA.
4. **Low loading is a trap.** A small DOS loads programs below 64 KB, which
   breaks some EXEPACKed files when A20 is on. Loom, Maniac Mansion and
   Civilization are EXEPACKed, so the kernel loads such files higher up when
   A20 is on (`ex_avoidlow`). Loom fails without that. `CALL 5`, the CP/M way
   to call DOS, needs the same wrap: dBASE II hangs on MS-DOS 5 in QEMU. We
   put a jump above 1 MB, so it runs.
5. **No third-party disks or games in the repository.** Tests that need them
   take a local path and are skipped without it.
6. **EXE or COM is decided by the file's `MZ` header**, never by its name:
   Keen 1 ships a `DEALERS.EXE` that is a COM file.

7. **Programs look for code, too.** SideKick searches the segment of the InDOS
   flag for `CMP BYTE [flag],0 / JNE / INT 28h` to find the critical error flag.
   Our idle routine is exactly that and lives in the data segment.

## Web games

`make web GAME=folder TITLE="My Game"` (or `tools/mkweb.py`) writes one HTML file
with LionsDOS, the game and the PC; it works without a server and loads nothing.
`BARE=1` makes a
page with only the screen; `web/bare.html` is also the pattern for own designs
(`TEMPLATE=my.html`). First game: Paku Paku 1.6, whose 160x100 CGA mode needs accurate hardware.

- **Emulator: MartyPC's core** as WebAssembly (`web/`), MIT licence. It is the
  cycle-accurate XT of our test suite, so a page runs the PC that we test on.
  About 7x real time in Chromium on the development PC. v86 emulates a much
  later PC; PCjs: see the trial below.
- The page contains GPLv3 programs (LionsDOS, GLaBIOS; XTIDE: GPLv2). Whoever publishes one
  has to offer their source code as well.
- **Hard disk:** XT-IDE with the XTIDE Universal BIOS; 20, 68 or 136 MB,
  whichever the game needs. The BIOS takes 23 s on an XT, most of it looking for a
  second disk, so the page runs at full speed until DOS starts (about 4 s).
- **Saving:** the sectors that the game writes go to IndexedDB once the disk has
  been quiet for 0.4 s, all in one transaction. They belong to exactly this disk
  image: packing the same files again gives the same image, but with another
  game file *or another LionsDOS version* players start anew. If the game is open
  in two tabs, the second to write stops saving and says so.
- **Cards:** the AdLib is always there. `VGA=1` puts a VGA with the free Bochs
  BIOS in place of the CGA; it does EGA modes as well. `ANSI=1` loads our
  `ANSI.SYS`. `MOUSE=1` loads CuteMouse
  (GPLv2; only davidebreso's version runs on an 8088) for a serial mouse: a click
  on the screen captures it, Esc releases it. `TURBO=1` means 7.16 MHz.
- **Speed**, times real time, in Chromium on the development PC: CGA 6, CGA turbo
  3, VGA 4, VGA turbo 2.4. The emulator counts every cycle; a much slower PC will
  not keep up. SIMD and other newer WebAssembly features gain nothing.
- Seen running with VGA and turbo: Commander Keen 1 (menu), Catacomb 3-D (first
  level, mouse and AdLib found), Loom (copy protection, AdLib, by mouse), Monkey
  Island (first screen). Catacomb 3-D shows a line or two of rubbish at the
  bottom edge. Not played any further.
- Not there: joystick, Sound Blaster.
- **Trial: PCjs as a second emulator for slower hosts** (2026-12-17, commit
  52a505b, MIT; its source put in a test page, debug code off). LionsDOS boots from a floppy
  with GLaBIOS and the Bochs VGA BIOS, no IBM ROM needed. Times real time, games
  running, 4.77 MHz, without turbo:

  | | MartyPC Chromium | PCjs Chromium | MartyPC Firefox | PCjs Firefox |
  |---|---|---|---|---|
  | Paku Paku (CGA) | 4.4 | 63 | 4.5 | 43 |
  | Commander Keen 1 (VGA) | 3.5 | 81 | 3.9 | 52 |
  | Catacomb 3-D (VGA) | 3.4 | 26-38 | 3.9 | 16-41 |

  - Its XT is too fast: 4 to 75 % more work per timer tick than MartyPC's, depending on
    the instructions. It counts no prefetch queue or bus.
  - It finds the VGA mode by the order in which IBM's BIOS writes the registers. With
    the Bochs BIOS, `outCRTCData()` must call `checkMode()` after CRTC registers
    6, 7, 9 and 17h as well; then EGA 320x200 is right.
  - Still wrong: Paku Paku's 160x100 mode (shows the top half only) and Catacomb's
    status bar (split screen). Keen's menu and map are right.
  - Not tried: hard disk, sound, mouse, a really slow host. Hard disk idea: a tiny ROM
    of our own that takes INT 13h and hands it to JavaScript through a port, so
    no IBM ROM.
  - Its README wants the copyright notice and links on every page that runs it.
- `make test-web` needs Node, Chromium and Firefox. Safari and phones: not tested.
- `make test` runs each test in its own process, `JOBS=8` at a time, longest first
  (`tests/run.py`); MS-DOS and LionsDOS side by side too. About 23 minutes on 16 cores
  (229 tests). Every line in `build/test.log` as
  `[Test-03][2026-12-19 14:55:02][INFO] test_tools Tools.test_mem: ...`. `JOBS=1` if a
  slow machine makes the screen timings fail.
- `make test` runs on 86Box (`BoxVM` of `tests/vm.py`) and MartyPC; that is the real
  test, before every release. `PC=qemu` is the quick one. 86Box is a
  486/33 (diskettes) or a Pentium 100 (hard disks, CDs) with Award BIOSes. The tests' clock
  is the emulated one. Only on QEMU: `PAM.SYS` (its chipset) and its own mice; MS-DOS's
  side stays on QEMU where 86Box brings out a quirk of it (a failed commit hangs it,
  `MODE` wants a printer that is busy for a while). What real BIOSes do and SeaBIOS
  does not: INT 16h AH=0 hides F11, F12 and other keys; INT 15h AH=87h leaves A20 off,
  AH=88h leaves carry as it was; a changed diskette fails once with 06h; INT 13h AH=18h
  refuses formats (0Ch); after AX=1201h BL=30h a VGA stays at 350 lines. And a 286 or
  later faults on a word at offset FFFFh, which QEMU does not check.

References (local copies, not in the repository): *MS-DOS Programmer's
Reference* (Microsoft, 1991) and *Undocumented DOS*.

## Distribution disks

`make dist` (or `tools/mkdist.py`) writes `build/dist/lionsdos-0.3-360k.img`,
`-720k`, `-1200k` and `-1440k`: each the whole system, starting by itself, with
`README.TXT` and the licence as `COPYING.TXT`. GPLv3 wants the source offered with the binaries:
`README.TXT` names https://github.com/bastetfurry/lionsdos, where it will be
published; `make dist SOURCE=<where>` names another place.

When it no longer fits on one disk, the distribution becomes several: the
first disk keeps the system and what MS-DOS has, a disk of additional tools
takes our own extensions. So far that is 360 KB only: its tools disk
(`-360k-tools.img`, files only) holds `LESS` and `LUA.EXE` (which needs
Open Watcom to build; without it the disks have no Lua). The larger disks
hold everything. SETUP copies the first disk only.
Ports of Unix tools would go there too; a `GREP` can build on FIND's line
reader and search (`utils/lines.inc`).
Also planned there: `DD` (its syntax still to be agreed on), perhaps no
longer needed: `DISKCOPY` reads and writes disk image files.
To explore with GREP: how big the regex engine gets, and whether tools
that share it (GREP, SED, ...) should load it as an overlay instead of
each carrying a copy. The same question for whole-track diskette access
(`utils/floppy.inc`, now in `DISKCOPY` and `DISKCOMP`, also wanted by
`FORMAT` and a `DD`): one overlay loader could serve both. For now it is
shared as source: a few hundred bytes a tool, less than an extra file
costs on a diskette.

## Boot contract

The boot sector finds `LIONSDOS.SYS` by name in the root directory, anywhere on
disk and fragmented or not. One sector serves FAT12 and FAT16. The kernel is
entered at `0800:0000` with the BIOS drive in DL and the boot sector, including
its BPB, still at `0000:7C00`. `SYS` and `FORMAT` must set the type field at 36h.

Limits: 512-byte sectors; BIOS CHS calls only, using the geometry in the BPB.

## Test machines

| Machine | Use | Limits |
|---|---|---|
| QEMU | fast runs, hard disks, A20 | not an XT |
| MartyPC core (`make emu`) | 4.77 MHz 8088, 640 KB, CGA | runner has 360K/720K floppy only so far; floppies load faster than real ones |
| 86Box | games with EGA and AdLib | driven by hand |
| MS-DOS 5.00 | reference, boots on QEMU and MartyPC | local copy |
| FreeDOS 1.4, DR DOS 6.0 | second references for quirks, where the DOSes differ (`tests/test_others.py`); our MEM on FreeDOS's kernel | local copies: `testprograms/freedos14.img` (the 720k `x86BOOT.img`), `testprograms/drdos6.img` |

## Kernel status

Files and directories can be read and changed. Started from the prompt, on a
hard disk in QEMU: Keen 1, Loom, Monkey Island 1 and Catacomb Abyss reach their
title, menu or game; Norton Commander 4 and QBasic work in short sessions; NC's
`TERM90` opens. Catacomb 3-D plays its first level, Turbo Pascal 5.5 compiles a
program that writes a file, Norton Utilities 4.5 starts, WordStar 3.30 and
dBASE II 2.4 run from their original 160 KB disks (FCBs) and save files.
The original installers of Loom (batch files) and Monkey Island (a program) ask
for their three disks in turn; the installed files are byte-identical to the
disks' and to an installation by MS-DOS 5, respectively.
SideKick 1.56 pops up and calculates on the emulated XT; under QEMU it does not
pop up, on MS-DOS 5 neither. DESQview 1.03 and 2.25 start, Windows 3.0 runs in
all three modes and Windows for Workgroups 3.11 in 386 enhanced mode. The whole
list is in [COMPATIBILITY.md](COMPATIBILITY.md). Not checked: sound, the serial
line, games on an XT, longer play.

`CONFIG.SYS` is read once and gone through three times: settings, `DEVICE=`,
`INSTALL=`. Settings come first because the tables they size must lie within
64 KB of the data segment, below the drivers. The start-up code sits in a memory
block of its own at the top meanwhile. Microsoft's `ANSI.SYS` and friends are
only for testing (`testprograms/dos5drv`, unpacked from the MS-DOS 5.00 disks);
our own `ANSI.SYS` (`drivers/`) was
written from the documentation and compared from the outside.

Floppies always go through INT 13h. A driver that teaches INT 13h a drive
the BIOS cannot handle, such as a high-density drive as `B:` on an XT, only has
to hook INT 13h for that drive number and set the drive count in the BIOS data
(0040:0010); after the `DEVICE=` lines the kernel looks at the count again, and
`B:` is a drive of its own. Programs that use INT 13h themselves find it, too.
86Box can emulate the controllers for testing it; MartyPC has only one.

`HDFD.SYS`, the driver for such a drive, is parked. The controllers of the PC
and XT and their clones read and write at 250 kbit/s only, fixed by the clock and
data separator around the 765, not by the BIOS. High-density disks need 500 kbit/s
(300 for 5.25" DD disks in a 1.2 MB drive), and the rate is set by the bits on the
disk: no driver can read them slower. With such a controller, a high-density drive
reads and writes DD disks only (720 KB in a 3.5" drive), and that needs no driver,
only the switches on the board. So the driver is for 8-bit cards that can switch
the rate (a register at 3F7h as on the AT), in place of their option ROM:
`DEVICE=HDFD.SYS /D:B /C:AUTO|AT|... /T:360|720|1.2|1.44`. `/T:` because an XT has
no CMOS to say which drive it is. All controllers in one file, only the one in
use stays resident. Tandy 1000: the TX's controller is DD only; the SL may have
a rate bit at 3F7h (bit 0, 0 = 500 kbit/s), unconfirmed; the first models have no DMA.

Known gaps (all of them: [COMPATIBILITY.md](COMPATIBILITY.md)):

- AH=6Ch ignores "commit after each write", and "no critical error handler"
  holds for the open only, not for later reads and writes
- our sector buffers are not visible through the List of Lists

Deliberate differences: the time of day is not rounded down when set; a write that does not fit
stores what does, where MS-DOS 5 drops that whole chunk (AX < CX on both).

From FatFs (as ideas, no code): sector window, remembered cluster per file, one
place that decodes FAT entries.

## COMMAND.COM

Small: what a batch file or a bare prompt needs. Done:

- Files: `DIR [/W /P /B /A] COPY [/A /B, a+b] DEL/ERASE REN TYPE MD RD CD`,
  drive change
- Batch: `IF [NOT] EXIST / DIREXIST / ERRORLEVEL / a==b`, `GOTO CALL FOR
  SHIFT ECHO PAUSE REM`, `%0`-`%9`, `%VAR%`
- System: `CLS SET PATH PROMPT VER VOL DATE TIME BREAK VERIFY CTTY EXIT`,
  `/C`, `/P`; `LH` as MS-DOS 5's
- Redirection and pipes
- INT 2Eh, for programs and Lua: the line runs in this shell, so `SET`
  and `CD` stay
- `EXECUTEWITH=EXT,PROGRAM;...` (ours): files with those extensions run with
  their program, `.LUA` with `LUA.EXE` for instance

`DIREXIST` is the keyword DR-DOS 7.03 uses.

TODO, an extension of ours: `IF DIREXIST A:\` is false when the drive has no
usable file system (no diskette, unformatted, unreadable), quietly: no
"Abort, Retry, Fail?". A batch file can then check a drive before using it,
without tricks. Documented as a LionsDOS extension, not as DR-DOS's.

TODO: `TRUENAME`, undocumented in MS-DOS 5 but there (AH=60h on a name).

TODO, tests: `DIR /S /P` is not compared with MS-DOS 5 (where its pages
break); PRINT's tests fail now and then when the whole suite loads the
machine (timing), never alone.

TODO: `/?`, in three steps (MS-DOS 5 has `/?` on all its commands; ours
have none):

- Without anything else, `/?` on a built-in command prints one line of what
  it takes, from COMMAND.COM itself, as a reminder: `DIR [path] /W /P /B
  /A:attr`. Only commands with arguments get one (not `CLS` or `VER`); some 30
  such lines, perhaps 400 to 500 bytes of the transient part, which costs
  programs no memory (see below). The external tools do the same with their
  own line.
- With the help file (`HELP.DAT`, say) somewhere along `PATH`, `/?` prints the
  command's quick help from it instead, as long as MS-DOS 5's. COMMAND.COM
  keeps the path where it found the file, so that the next `/?` opens it
  without searching `PATH`; if that open fails (deleted, moved, another
  diskette), it searches again. Where a page is in the file is not kept: the
  file begins with an index (names and offsets, one sector), read each time,
  so a newer file copied over the old one cannot give a wrong page. No
  position on the disk is kept either: a changed diskette writes nothing, and
  nothing would notice. The external tools read the same file, so their own
  quick help moves out of them too. Only help moves out: the messages stay in
  the programs, as in MS-DOS, since they must work when the file cannot be
  read (another diskette, the disk that failed). They are about 14% of all
  binaries (9% of COMMAND.COM, at most 29% of a tool); MS-DOS 5's quick help
  built in would add 0.5 to 1 KB to each tool.
- `MAN command`, as on Linux: a full page with examples, from a separate
  manual file kept small with light compression, shown with `LESS`. Both go
  onto the 360 KB set's tools disk, next to `LESS.COM` and `LUA.EXE`.

The resident part takes 1136 bytes plus 512 for the environment (MS-DOS 5.00:
4448 + 256; DR-DOS 7.03: 8800 + 256), leaving a program 605 KB on an XT
([MEMORYLAYOUT.md](MEMORYLAYOUT.md)). The rest sits
unowned at the top of memory. Programs may overwrite it; a checksum notices and
it is loaded again from `COMSPEC`. So commands cost programs no memory.

Deliberate differences: programs always get their full path in the environment,
where MS-DOS 5 may pass `\OUT\X.COM` or `A:\OUT\..\X.COM`; empty files are copied.

Later:

- `COMMAND.COM` takes the luxuries (long names, Windows 2000's `FOR`; perhaps
  history, completion, aliases): only its transient part grows, and that is
  not resident while a program runs.
- Done: `CMDLITE.COM`, a small shell for machines short of memory and for
  those who want no more than MS-DOS 5's and DR-DOS 6's. COMMAND.COM is 17104
  bytes and needs 1600 paragraphs (25.6 KB) to start; CMDLITE.COM is 12636
  and needs 1000, as COMMAND.COM did before long names (12606). Of the
  difference Windows 2000's `FOR` is 3.7 KB and long names 0.8 KB, both code;
  its texts are only 1.6 KB.
  - Built from the same files with `nasm -DLITE` as `build/cmdlite.com`, so
    every fix reaches both. `%ifndef LITE` leaves out `for.asm`, the long-name
    paths (`AH=71h`, quoted names, the long current directory) and their
    buffers; the plain `FOR` taken out of `batch.asm` in dd558db is back for
    it in `forlite.asm`. The resident part is the same in both.
  - Keeps every internal command, batch files, pipes, redirection, `COMMAND
    /C /P /E:`, INT 2Eh, and our small extensions: `FOR` inside `FOR`,
    `EXECUTEWITH`, `IF DIREXIST`, the errorlevel in BX after INT 2Eh. Without
    `FOR /D /R /L /F`, `/S` and `%~`; with `LFN.KMD` loaded it sees the short
    names, as MS-DOS 5 would. Later it reads `HELP.DAT` for `/?`, but has no
    one-line reminders of its own.
  - `SETUP` asks which shell, suggesting `CMDLITE.COM` on an 8088 or 8086,
    and copies the one chosen as `C:\COMMAND.COM`. Both stay in `C:\DOS`, so
    switching is one `COPY`. The 8088's suggestion is not tested: MartyPC
    has no hard disk, so SETUP stops before it asks.
  - Tests: `test_command`'s side-by-side comparison with MS-DOS 5 runs
    against both, the small memory test too; `FOR /F` and `%~` are refused
    in it as in MS-DOS 5. `CMDLITE.COM` goes onto every distribution disk
    (the 360 KB one has well over 100 KB free).
- `SHELL=...,DISCARD`: the kernel would keep the state of the shell and restart
  it. It saves at most the 1136 bytes, so only worth it if a program needs them

## Lua

The scripting language: Lua 5.5, unchanged from Lua.org, built with Open
Watcom as `LUA.EXE` (`lua/README.md`). Limited to 256 KB, as fantasy consoles
do; `utf8` and `debug` only when asked for (`LUA_LIBS`). The first C in
LionsDOS, so it stays apart from the system: `make` does not need Watcom.

`os.execute` goes through INT 2Eh, so `SET` and `CD` stay, and gets the
errorlevel; when COMMAND refuses (its transient part's memory is taken, or a
line runs already) it uses `COMSPEC /C`. `.LUA` files run by name with
`SET EXECUTEWITH=LUA,C:\DOS\LUA.EXE`. On 360 KB it is on the tools disk.

## Steps

1. **Foundation.** Boot sector, MBR, images, automated tests. *Done.*
2. **First program.** Console, FAT reading, memory, COM/EXE loading. *Done:*
   `tests/progs/core.asm` logs the same results as on MS-DOS 5.
3. **First web game** (*done*, see "Web games"). The packer: folder in, web
   page out.
   *Done when* a homebrew game plays in a browser from static files.
4. **Usable DOS.** File writing and `COMMAND.COM` and FCBs
   (*done*), `CONFIG.SYS` with `DEVICE=` (*done*), our own drivers.
   *Done when* batch files behave as on MS-DOS 5 and Keen plays.
5. **Classics.** TSRs, undocumented calls, XMS, mouse.
   *Done when* everything under "Must run" runs.
6. **Tools.** `MEM FDISK FORMAT SYS CHKDSK EDIT ATTRIB LABEL MORE FIND SORT TREE
   COMP FC XCOPY REPLACE DISKCOPY DISKCOMP` (*done*), and
   `LESS` of our own (for the additional tools disk). The rest of
   what MS-DOS 5 brings, each compared with its MS-DOS 5 counterpart
   (`tests/reference.py` runs the same commands on both), in this order:
   - disks and drives: `SUBST JOIN ASSIGN APPEND` (*done*)
   - the machine: `MODE LOADFIX DOSKEY PRINT` (*done*, DOSKEY with Tab
     completion of our own; PRINT plain text). `MODE COMx` with `CTTY COMx` is
     the console over a serial cable. Later: `PRINT` sends through optional
     printer drivers, ours or others' (an interface to be defined with them).
   - `SHARE`: the kernel calls SHARE as MS-DOS 5 does, so MS-DOS 5's
     `SHARE.EXE` works, and Windows for Workgroups' `VSHARE.386` without
     one (*done*). A `SHARE` of our own, for file locks and sharing modes
     without Windows, perhaps as a module: later, with the network.
   - for programmers: `DEBUG EXE2BIN` (*done*)
   - left out, for now or for good: `DOSSHELL QBASIC HELP` (Microsoft's own
     programs), `BACKUP RESTORE MIRROR UNDELETE UNFORMAT RECOVER` (a later
     `SCANDISK` and undelete of our own instead), `NLSFUNC GRAPHICS
     GRAFTABL FASTOPEN EDLIN EXPAND SETVER`.
   - `KEYB` of our own: `KEYB.COM` with a database file of layouts; only the
     chosen layout's table and a small INT 9h handler stay resident (goal:
     under 1 KB, as c't's German keyboard driver once was), never all of them.
     The major layouts first (US, German, UK, French, ...). (*done*: US UK GR
     FR, 437 and 850, 1 KB; more layouts go into `tools/keyboard.py`)
   Drivers: `ANSI.SYS` (*done*), `XMS.KMD` for HIMEM (*done*), `EMSDISK.SYS`
   for `RAMDRIVE /A` (*done*), `LTEMS.KMD`, EMS on a Lo-tech board (*done*),
   `DOSMGRTB.KMD` for Windows in 386 enhanced mode (*done*), `MOUSE.KMD`
   and its six drivers, INT 33h, the wheel too (*done*; left: Mouse Systems'
   protocol, real mice; TODO: the pointer in a Hercules
   card's graphics, 720x348, four banks of lines, and the BIOS does not know
   the mode), then
   `EMM386.KMD` (next, below), `RAMDRIVE SMARTDRV DRIVER PRINTER DISPLAY`.

   `EMM386.KMD`, a V86 monitor as a module, needing `XMS.KMD` as EMM386
   needs HIMEM. Its protected-mode part (GDT, IDT, TSS with the I/O bitmap,
   page tables, fault handlers) lives in extended memory; below 1 MB only a
   small part for INT 67h and switching. In this order:
   1. Done: the monitor: into V86 mode and out again (`LOADMOD /U`,
      for now in place of `EMM386 OFF`), interrupts reflected to real mode,
      privileged instructions emulated, INT 15h AH=87h and A20 (the BIOS,
      the keyboard controller, port 92h) done by the monitor, so that
      `XMS.KMD` works on unchanged. See [MODULES.md](MODULES.md).
   2. Done but VDS: the DMA ports trapped and a buffer, once memory is
      remapped (a diskette must not be written from the wrong place). To
      come: VDS, INT 4Bh, for bus-mastering drivers.
   3. Done: UMBs, `NOEMS` and `RAM`: RAM mapped into the free parts of
      C000-EFFF, handed to DOS through XMS 10h and 11h, as EMM386.EXE does.
   4. Done: EMS 4.0: LTEMS's INT 67h, split into a core
      (`modules/emscore.inc`) and a back end, with page tables as this one.
      Later perhaps: more than 255 pages, mappable conventional memory.
   5. Done: VCPI, for DOS extenders: Doom (DOS/4GW) runs, with its pages
      from XMS, and VCPITEST answers as under `EMM386.EXE`.
   6. Done: Windows for Workgroups 3.11 with the monitor loaded (the handover
      on INT 2Fh AX=1605h and the EMM import structure). Windows 3.0, too,
      without `DOS=UMB`. Open: a virtual device driver, a file of its own that
      only Windows 3.0 loads, to map upper memory into each DOS box, as
      `LoadHi` in `EMM386.EXE`; `DOSMGRTB.KMD` must lie low then, Windows reads
      its tables before that. And why 3.0a's enhanced mode does not start in
      QEMU, with or without the module.
   References: MS-DOS 5's `EMM386.EXE` first, JEMM386 (v5.87) second; also
   Ultima VII, which runs under no V86 monitor, for `OFF`. JEMM's source
   (github.com/Baron-von-Riedesel/Jemm) is read to understand, never copied:
   it is under the Artistic License 1.0, which the GPL does not take.

   CD-ROM, in this order:
   1. The redirector in the kernel, as MS-DOS 5 has it: a drive whose CDS
      says network goes to INT 2Fh AH=11h for everything (open, create,
      close, read, write, find first and next, attributes, rename, delete,
      directories, free space, seek from the end), with the swappable data
      area's fields filled as MS-DOS fills them (the names, the current SFT,
      the DTA, the search data) and SFT entries marked redirected. The
      network (step 7) uses the same. Tested with Microsoft's MSCDEX.EXE and
      a vendor's driver on LionsDOS against MS-DOS 5 with the same.
   2. `ATAPI.KMD`: a CD-ROM device driver as a module, as MSCDEX wants one
      (init, IOCTL input and output, read long, seek, the audio calls),
      ATAPI packets in PIO on the primary and secondary IDE ports, the
      first drive found or the one asked for. Tested under MSCDEX against
      the vendor's driver. *Done*, with `ATA8086.KMD` for an 8086
      ([MODULES.md](MODULES.md)).
   3. `CDEX.KMD`: our MSCDEX, on the redirector: ISO 9660 (perhaps High
      Sierra), the INT 2Fh AX=15xxh calls programs use (drives, the
      volume's files, absolute sectors, device requests). Side by side with
      MSCDEX. *Done* ([MODULES.md](MODULES.md)); High Sierra and Joliet
      too.
   4. `DISKCOPY D: FILE.ISO` (ours, not in MS-DOS): a CD's data track to an
      image file, through the AX=15xxh calls (150Bh: is it a CD drive,
      1508h: sectors of 2048 bytes; the size from the volume descriptor in
      sector 16), so under MSCDEX as under CDEX.KMD. DOS's file pointer
      and FAT end at 4 GB, a FAT16 partition at 2 GB. *Done*, and more:
      hard disks and partitions too, both ways, numbered by `LSBLK`
      (`#2`, `#2:1`); `utils/disks.inc` reaches them all.
   5. Mounting such an image as a drive: a module serving an ISO 9660 file
      through the redirector, as CDEX.KMD serves a drive (later others:
      diskette images, a FAT image).
   References: MSCDEX 2.23 and its CD-ROM device driver specification; the
   redirector as in "Undocumented DOS" (testprograms/); FreeDOS's SHSUCDX
   and UDVD2 read to understand, under their own licenses. QEMU has an IDE
   CD-ROM for data discs (no audio); the Ultima VII CD is one.

   Long file names: `LFN.KMD`, VFAT's long names and Windows 95's calls
   of INT 21h AH=71h, the kernel handing them over; `COMMAND.COM` shows
   and takes them when it is loaded. *Done* ([MODULES.md](MODULES.md)).
   Joliet's and Rock Ridge's names on `CDEX.KMD`'s drives, through a call
   of ours that other file systems' modules can answer too (*done*).
   Programs started by their long names (by their short ones), `FOR` with
   long names and Windows 2000's switches and `%~` modifiers, `CD` with
   blanks without quotes (*done*). Left: FAT32 (as such a module), ext and
   a read-only NTFS later; `( )` blocks over several lines for `FOR` and
   `IF`, with `ELSE`.

   TODO, what the CD-ROM steps left:
   - `CDEX.KMD`: an audio disc's tracks as files; unloading. (AH=15h's 06h,
     07h, 09h, 0Eh and 0Fh: *done*.)
   - `ATAPI.KMD`: the audio calls on a real drive (QEMU plays none; is the
     Q channel's track in BCD right?); raw sectors (READ CD); XT-IDE's
     ports for `ATA8086.KMD` on an XT.
   - The redirector: UNC names (AX=1123h); AX=111Dh when a process ends;
     FCB open and read on its drives; checking MSCDEX's calls of INT 2Fh
     AH=12h with TRACE2F; Dungeon Keeper from its CD.
   - SCSI: `ASPICD.KMD`, a CD-ROM driver on any card's ASPI manager (the
     ATAPI packets are SCSI commands, so most of `ATAPI.KMD` carries over).
     Then perhaps ASPI managers of our own for the cards emulators have:
     QEMU's LSI 53C895A and AM53C974, 86Box's Adaptec 1542 and BusLogic.
     Testing needs a vendor's ASPI manager for one of them.

   TODO, when there is time and a test setup:
   - A CD burner, of our own: an ISO image to a CD-R or CD-RW in one track
     (track at once), for drives that know MMC, as most ATAPI recorders do;
     not the early ones with their makers' own commands. From memory, to be
     checked with the MMC specification: 51h and 52h disc and track
     information, 55h page 05h the write mode, BBh the speed, 54h the laser's
     power, 2Ah write, 35h flush, 5Bh close, A1h blank a CD-RW. The data must
     not stop (2x: 300 KB/s), or the disc is lost on a drive without underrun
     protection; so read ahead into XMS. The setup: a real recorder and
     CD-RWs, its test mode first; QEMU's drive cannot burn.
7. **Network** (TODO pile). SLIP over a serial port first, then what else is
   wanted (a packet driver interface, file sharing, then a `SHARE` of our own).

   EDIT is used like nano and draws only what a key changed; a
   test measures it on the emulated XT. Later perhaps: undo, a mark to cut
   more than lines, waiting for retrace on a real CGA.

   Later a full `SCANDISK`: CHKDSK's checks, a surface scan that
   moves data off bad sectors and marks them, perhaps undo of what it repaired.
   To test it: `tests/progs/badsec.asm` makes sectors fail (for good or a few
   times) under any DOS, `tests/imd.py` makes diskette images with CRC errors
   for the XT. "Sector not found" waits for MartyPC, which reads a sector
   missing from its track as if it were there.
   CHKDSK repairs as the better of MS-DOS 5 and Linux's fsck.fat would.

   The kernel takes new partitions without a restart: FDISK reads
   the tables with the same code as the start-up (`kernel/partscan.inc`) and
   hands over a list, so the kernel keeps no partition code in memory.
8. **Bonus.** A ROM version: the kernel's code is never written to and
   its data is apart (design rule 2), but nothing builds a ROM image yet.
   Starting from a write-protected disk, as a ROM disk is, works. EMS:
   `LTEMS.KMD` for the Lo-tech board is *done*.

GPLv3 and games: shipping a separate game next to LionsDOS on one image should
be plain aggregation, but the packer must include the license and a link to the
LionsDOS source.
