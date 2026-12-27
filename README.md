# LionsDOS

A DOS for the IBM PC, written from scratch in 8086 assembly. It aims to be
compatible with MS-DOS 5, starts on an IBM XT with an 8088, and also runs
Windows 3.x on a 386.

Version 0.6, an alpha. Free software under the GNU General Public License, version 3.

**Try it in your browser:** [LionsDOS on an IBM XT](https://bastetfurry.github.io/lionsdos/)
with all its tools and Paku Paku, or [Doom on a 32-bit PC](https://bastetfurry.github.io/lionsdos/doom/),
running with DOS/4GW. Your own diskette images can go into drive A: on both.

## Why

I was disappointed at another recent DOS project that was clearly vibe-coded, apparently in the bad "make no mistakes" way. 
Nothing works and the people behind it abused a name from my childhood to present it all,
making me ponder that i could do much better. And of course FOSS, which follows my code of honor with using AI.

Yes, i know that FreeDOS exists, but that one works less favorable for retro machines. I speak from experience.

So i started pondering what the goal would be, gathered some games and software to test against where i knew
that they would pose a challenge to get a proper working kernel, with everything i ever wanted as QoL and where
i saw the drawbacks of the old ways.

In essence, the LionsDOS kernel is not fully monolithic anymore but has a concept from Linux, Modules. They take less memory for the same work and for the target audience, retro machines, every kilobyte of conventional memory counts. On memory constrained systems you can even leave out the stuff that makes protected mode Windows work, giving back some memory. For details, check docs/MEMORYLAYOUT.md, it has technical details and comparison to other DOSes.

Also something i always missed in the old DOS days, giving extensions a default program. With the environment variable EXECUTEWITH you can now set your favorite interpreter for your BASIC, Lua, Perl, whatever script files to automatically launch them. There sure was a third party DOS extension for that back then, but here it is part of the OS.

And another neat trick, no reboot after tinkering with fdisk. Sounds like nothing, but it is one of the small QoL things.

Almost a week with my favorite partner in crime, Claude, 
and now we have a fully working lean DOS with compatibility in mind. 
It will still be rough around the edges, as any software would, but with time (and tokens ^^') even these can
be filed down.

All the basic tools are there, pure machine code. And for a scripting language we chose Lua, because it was there. MicroPython was also in the race but it would have needed 32 bit, leaving the XT and 286 out of an on-board scripting language.

Most tools are inspired by Linux tools, fdisk for example. And the editor is nano inspired, its binary is 5.2k, and it is good enough to edit some config files. The whole DOS is 180k (145k data, rest is documentation) as of 23rd December 2026 minus the Lua interpreter which comes on a separate disk in the 360k distribution. And of course the OS can be safely used from a ROM-Disk. So for those that want to modify a Tidalwave PDA, have at it.

Download the disk images and give it a spin, pull requests welcome. <3

Back to Claude.

## What it is

- **The system:** `LIONSDOS.SYS` and `COMMAND.COM`. These two files are a
  whole working DOS, 47 KB together. `CMDLITE.COM` is a smaller shell, as
  MS-DOS 5's: without long names and Windows 2000's `FOR`, 13 KB, and it
  needs 16 KB to start where `COMMAND.COM` needs 25 KB. `SETUP` offers it,
  and suggests it on an 8088 or 8086.
- **Memory:**
  - With no `CONFIG.SYS`, a program gets 602 KB of a 640 KB PC (MS-DOS 5:
    578 KB, DR DOS 6.0: 573 KB).
  - With `DOS=HIGH` on a 286 or later: 623 KB (MS-DOS 5: 622 KB).
  - Details are in [docs/MEMORYLAYOUT.md](docs/MEMORYLAYOUT.md).
- **MS-DOS 5's layouts:** the PSP, MCB, List of Lists, SFT, CDS and the
  swappable data area are laid out as in MS-DOS 5, because programs peek
  into them.
- **Its own tools:**

  ```
  MEM, FDISK, FORMAT, SYS, CHKDSK, EDIT, ATTRIB, LABEL, MORE, FIND, SORT,
  TREE, COMP, FC, XCOPY, REPLACE, DISKCOPY, DISKCOMP, SUBST, JOIN, ASSIGN,
  APPEND, MODE, LOADFIX, DOSKEY, PRINT, DEBUG, EXE2BIN, KEYB, ANSI.SYS
  ```

  Each was compared with MS-DOS 5's own where possible. `/?` explains every
  command, in our own words, from `HELP.DAT`; `MAN COPY` has more, with
  examples, and `MAN INTRO` is for those new to DOS. `SETUP` puts the system on a
  hard disk.
- **Things MS-DOS does not have:**
  - Kernel modules, loaded only when wanted ([docs/MODULES.md](docs/MODULES.md)):
    - `XMS.KMD`: extended memory and `DOS=HIGH`, in place of `HIMEM.SYS`.
    - `LTEMS.KMD`: EMS 4.0 on a Lo-tech EMS board.
    - `EMM386.KMD`: upper memory, EMS, VCPI (for DOS extenders) and VDS
      (for SCSI cards) on a 386, in place of `EMM386.EXE`; Windows 3.x runs
      with it. `SETUP` offers it.
    - `DOSMGRTB.KMD`: what Windows 3.x in 386 enhanced mode asks DOS about
      itself.
    - `ATAPI.KMD` (`ATA8086.KMD` on an 8086): an IDE CD-ROM drive, in place
      of a vendor's driver.
    - `CDEX.KMD`: CD-ROM drives as DOS drives, in place of `MSCDEX`, with
      the long names of Joliet and Rock Ridge CDs.
    - `IMGDISK.KMD` and `IMGCD.KMD`: disk images and ISO files as drives;
      `MOUNT GAME.ISO` loads them.
    - `LFN.KMD`: long file names as Windows 95 keeps them, its calls for DOS
      programs, and `COMMAND.COM` showing and taking them.
    - `MOUSE.KMD`: finds a serial or PS/2 mouse and loads the smallest
      driver for it, 2.3 to 2.7 KB, in place of `MOUSE.COM`; wheels too.
      `SETUP` offers it.
  - `FOR` in `COMMAND.COM` as Windows 2000's: `/D /R /L /F` and the `%~`
    modifiers, and `/S` of ours for 8.3 names.
  - `LESS`, a pager.
  - `LUA`, the Lua 5.5 language for scripts.
  - `DISKCOPY` and `DISKCOMP` that also work with image files; `DISKCOPY` also
    copies hard disks, partitions and CDs to image files and back, numbered
    by `LSBLK`, which lists the disks and their drive letters.
  - `EMSDISK.SYS`, a RAM disk in expanded memory.
  - The network, from an 8088 on ([docs/NETWORK.md](docs/NETWORK.md)):
    `NE2000.KMD`, a packet driver for NE2000 and NE1000 cards, and
    `TCPIP.KMD`, a resident TCP/IP stack with DHCP; `PING`, `HOST`,
    `IPCONFIG`, `NC`, `NTPDATE`, `TELNET`, `FTP`, `CURL`, and on a 286 or
    later https, `SSH` and `SCP`. `NETSETUP` sets it up, `LDUPDATE` brings
    the next LionsDOS. So far tested with emulated cards only.
- **DOS games on a web page:** `make web` writes one HTML file holding
  LionsDOS, the game and an emulated XT. It needs no server.

## What runs

These were tried, though nothing has been used for long:

- **Games:** Monkey Island 1, Loom, Commander Keen 1, Catacomb 3-D,
  Paku Paku; Doom 1.9 (shareware) with DOS/4GW, installed from its own
  installer, with and without `XMS.KMD`.
- **Applications:** Norton Commander, Turbo Pascal 5.5, QBasic, WordStar 3.30,
  dBASE II, SideKick.
- **Multitasking:** DESQview 1.03 and 2.25.
- **Windows:**
  - Windows 3.0 in all three modes.
  - Windows for Workgroups 3.11 in 386 enhanced mode, with its file sharing
    across DOS boxes.

Details, and every difference from MS-DOS 5 that we know of, are in
[docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

Everything has been tried on emulators, [86Box](https://github.com/86Box/86Box),
the cycle-accurate XT of [MartyPC](https://github.com/dbalsom/martypc) and
QEMU. On real hardware it has started on one PC so far, a Tandy 1000; the
network has only met emulated cards.
Reports from real hardware are very welcome, working or not.

## Trying it

The quickest way is the [live demo](https://bastetfurry.github.io/lionsdos/):
LionsDOS with all its tools on an emulated XT with VGA and a 40 MB hard disk,
in the browser, with Paku Paku to play. Diskette images of your own go into
drive A:, and what is written on them can be downloaded again. A second page
runs [Doom](https://bastetfurry.github.io/lionsdos/doom/), a DOS/4GW
program, on a 32-bit PC emulated by [v86](https://github.com/copy/v86).
GitHub builds both after every push (`make demo`, `make doom`).

Ready-made diskette images of 360 KB, 720 KB, 1.2 MB and 1.44 MB are on the
[releases page](https://github.com/bastetfurry/lionsdos/releases). GitHub
builds them from this repository (`.github/workflows/dist.yml`).

To build them yourself, you need NASM, Python 3 and mtools; QEMU to run it.

    make            # build/lionsdos.img, a 1.44 MB diskette that starts
    make run        # start it in QEMU
    make dist       # diskettes of 360 KB, 720 KB, 1.2 MB and 1.44 MB in build/dist

Each distribution diskette starts by itself and has a `README.TXT`. To put
LionsDOS on a hard disk, start from one and type `SETUP`; it asks which shell
you want, and whether to load `EMM386.KMD` and the mouse driver.

More targets:

- `make lua` builds `LUA.EXE` with Open Watcom ([lua/README.md](lua/README.md)).
- `make emu` builds the XT emulator the tests use (Rust).
- `make 86box` builds a windowless 86Box with a control socket for the tests
  (CMake, Ninja, Qt 6); its ROMs come from `~/.local/share/86Box/roms` or
  `$ROMS86`.
- `make web GAME=folder` writes a game's page (see the Makefile for its
  options).

## How it is tested

The rule is to compare, not guess. `make test` runs the same programs on
LionsDOS and on MS-DOS 5 and compares what they print and what they leave on
the disk. Some tests also use FreeDOS 1.4 and DR DOS 6.0 as references.

They run on emulators that rebuild the hardware: 86Box, as a 486 and a
Pentium board with their own Award BIOS and IBM's VGA BIOS, and MartyPC, a
cycle-accurate IBM XT. With `FLOPPY=real` 86Box's diskettes take as long as
real ones. `make test PC=qemu` is the quick test for in between, with QEMU
in 86Box's place.

> **Warning: QEMU is not the full truth for writing an operating system.**
> It is made to run systems, not to rebuild the hardware. Its BIOS is friendlier
> than those of real PCs, and its CPU does not check everything a real one
> does. LionsDOS passed all its tests on QEMU while, on a real BIOS or CPU,
> F11 and F12 were missing, `MEM` found no extended memory, copies to and
> from it reported errors and some programs hung at their start. Whatever
> passes on QEMU only is not tested yet.

The tests need a few things this repository does not include, and they skip
without them:

- an MS-DOS 5 boot diskette as `testprograms/msdos5.img`, and MS-DOS 5's
  tools in `testprograms/dos5drv`;
- `make emu` for the XT tests;
- `make 86box` and 86Box's ROMs (without them, only `PC=qemu` works).

No third-party programs or disk images are in the repository, and none will
be.

## Where things are

| Directory | What |
|---|---|
| `boot/` | boot sector and MBR |
| `kernel/` | `LIONSDOS.SYS` |
| `command/` | `COMMAND.COM`, and `CMDLITE.COM` from the same files |
| `utils/` | the external commands |
| `drivers/`, `modules/` | device drivers and kernel modules |
| `lua/` | Lua for DOS |
| `web/` | the XT as WebAssembly, for game pages |
| `tests/` | the test suite and its test programs |
| `tools/` | disk images, distribution, web pages |
| `docs/` | what is compatible, the modules, memory, the plan |

In `docs/`:

- [COMPATIBILITY.md](docs/COMPATIBILITY.md): every call, setting, command
  and program, measured against MS-DOS 5.
- [MODULES.md](docs/MODULES.md): kernel modules, and how to write one.
- [MEMORYLAYOUT.md](docs/MEMORYLAYOUT.md): where things are in memory, and
  how much is left, next to MS-DOS 5 and DR DOS 6.0.
- [PLAN.md](docs/PLAN.md): the design rules and what is planned.

## License

GPLv3, see [LICENSE](LICENSE). `lua/src` is Lua 5.5.1 as Lua.org ships it,
under the MIT licence. The web player uses MartyPC's core, also MIT.
