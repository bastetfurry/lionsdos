# Kernel modules

An **extension** of ours, not in MS-DOS: parts of the system that only some
want are loaded when wanted, instead of making the kernel bigger for
everyone. There is `XMS.KMD`, extended memory and the HMA on a 286 or
later, in place of `HIMEM.SYS` ([modules/xms.asm](../modules/xms.asm)), and
`LTEMS.KMD`, expanded memory (EMS 4.0) on a Lo-tech 2 MB EMS board, in
place of its `LTEMM.EXE` ([modules/ltems.asm](../modules/ltems.asm)), and
`DOSMGRTB.KMD`, for (pseudo-)32-bit protected mode systems that run DOS
programs under them, such as Windows 3.0 and 3.11 in 386 enhanced mode
([modules/dosmgrtb.asm](../modules/dosmgrtb.asm), below), and
`EMM386.KMD`, upper memory and EMS on a 386, in place of `EMM386.EXE`
([modules/emm386.asm](../modules/emm386.asm), below), and
`ATAPI.KMD` and `ATA8086.KMD`, an IDE CD-ROM drive for MSCDEX, in place of
a vendor's driver ([modules/atapi.asm](../modules/atapi.asm), below), and
`CDEX.KMD`, CD-ROM drives as DOS drives, in place of MSCDEX
([modules/cdex.asm](../modules/cdex.asm), below), and `LFN.KMD`, long
file names as Windows 95 keeps them, with its calls for DOS programs
([modules/lfn.asm](../modules/lfn.asm), below), and `MOUSE.KMD`, which
finds the mouse and loads one of four small drivers for it
([modules/mousedrv.asm](../modules/mousedrv.asm), below).
Planned: a console on a VESA screen (`SVGA.KMD`).

    MODULE=file [arguments]             in CONFIG.SYS, among the drivers

    LOADMOD file[.KMD] [arguments]      load a module
    LOADMOD                             list the modules loaded
    LOADMOD /U name                     unload one

What it costs: nothing in the resident kernel but the pointer to the first
module and the call that returns it. The work is done by `LOADMOD` and by
the start-up code for `MODULE=`, which is dropped after the start; both use
[utils/kmdlink.inc](../utils/kmdlink.inc). A module costs what it keeps of
itself, rounded up to paragraphs, and its memory block's 16-byte header.

## Memory

`MODULE=` puts the module among the drivers, below `COMMAND.COM`: nothing is
left free around it. That is the way for modules that are always wanted.

With upper memory (`DOS=UMB`), both put a module there if it fits.

Otherwise `LOADMOD` loads as low in memory as it can. Not at the top:
`COMMAND.COM` keeps its transient part there (as MS-DOS's does) and would
load it over the module. `LOADMOD` first frees its environment and moves
itself to the top, so the module takes the environment's place if it fits,
or the place right behind `LOADMOD`'s PSP. What stays free below it is only
that: 352 bytes with an environment of 64 bytes.

The block belongs to the module itself (its owner is its own segment) and
carries its name, so `MEM /V` shows it by name.

## The file

A module is a flat binary assembled at offset 0 of its own segment, so it
needs no relocations. It starts with a header of 26 bytes
([utils/kmd.inc](../utils/kmd.inc) makes it):

| offset | | |
|---|---|---|
| 0 | 4 bytes | `KMD` and the version of this format, 1 |
| 4 | word | paragraphs it needs to start, its BSS too |
| 6 | word | offset of init |
| 8 | word | offset of exit, 0 if it cannot be unloaded |
| 10 | word | offset of a character device header in it, 0 for none |
| 12 | 8 bytes | its name, in capitals, blanks after it |
| 20 | dword | the next module; set by the loader |
| 24 | word | paragraphs it keeps; set by the loader |

The loader calls init far, with CS = DS = the module's segment, ES:SI =
the arguments and ES:DI = the path the module was loaded from (both end
with 0). With carry the module is not loaded, and DX
is a message in its segment (ends with 0, DX = 0 for none). Otherwise AX is
how many bytes it keeps from offset 0 (0: all), so start-up code goes at the
end and is dropped. From `MODULE=`, init may use only what INT 21h offers to
drivers loaded by `DEVICE=`.

Then the loader links the module's device into the chain right behind
`NUL`, so it is found before one of the same name. With the console bits (0
and 1 of its attributes) it is the console from now on, and handles open on
the old one go over to it.

## Unloading

`LOADMOD /U name`:

1. A module whose exit is 0 stays.
2. Its device comes out of the chain, but not while a handle is open on it
   ("In use"). If it is the console, the next console in the chain takes
   over, open handles too.
3. Exit is called like init. It must undo what init did, such as hooked
   interrupts, and refuse (carry, DX = a message) when it cannot, for example
   when another program hooked the same interrupt after it. Then the device
   goes back into the chain and the module stays.
4. Its memory is freed.

A module that has drives or a file system will have more pointing into it
(open files, buffers, drive tables): such a module should not be unloaded,
exit = 0.

## The kernel call

INT 2Fh AX=4C44h, BX = 5: ES:DI = the kernel's pointer to the first
module's header (0:0 = none); each header leads to the next. Without it
(MS-DOS) the call returns DI unchanged.

BX = 6: ES:DI = the table for `DOSMGRTB.KMD` (below), in the kernel's data.

BX = 7: CX:DX = the handler of INT 21h AH=71h (`LFN.KMD`'s; 0:0 = none,
and AH=71h fails with 7100h as without it). The kernel copies the table of
its routines and data the module uses (struc `LX` of
[utils/kmd.inc](../utils/kmd.inc)) to ES:DI and returns its code's segment
in AX. The handler is called far inside INT 21h, on the kernel's stack,
with the caller's registers in the kernel's frame.

BX = 8: a block driver in a module gets a drive, or gives it back, after the
start (`DEVICE=` can only do it in `CONFIG.SYS`). DL = the drive, ES:SI = 15
bytes (struc `ATT` of utils/kmd.inc): FEh, 9 zeros, the driver's header (far)
and its unit; or FFh for no drive. The caller picks a letter whose CDS is
free. Carry and AX = 5: a file is open on it; 15: beyond `LASTDRIVE`.

## DOSMGRTB.KMD

A system that runs DOS programs in virtual machines of a 386, such as
Windows 3.0 and 3.11 in 386 enhanced mode, has to know where DOS keeps the state of
the program it serves: which machine is in DOS, the registers DOS saved, and
so on. Windows' DOS manager (DOSMGR in `WIN386.EXE`) knows the MS-DOS
versions before it, and patches their code. A DOS that came later tells it
instead, through INT 2Fh AX=1607h BX=0015h; MS-DOS 5 does. Nobody answers
there in LionsDOS (nor in DR DOS 6), and DOSMGR then searches the kernel for
MS-DOS's own instructions, finds none and stops: "unsupported DOS version".
Standard mode (`WIN /S`) and real mode (`WIN /R`) of Windows 3.0 don't need
it; Windows for Workgroups 3.11 has 386 enhanced mode only.

`DOSMGRTB.KMD` answers as MS-DOS 5 does: a table of where the kernel keeps
these (in the kernel, 22 bytes, call 6 above; from DOS 5 on it also names
the List of Lists' first upper memory block, where Windows 3.11 links in
its own), and that what DOSMGR would patch is in place. One difference: where DOS starts in memory, which
MS-DOS 5 gives as 0 for 70h, is our kernel's segment; with 0 the DOS boxes
stay black.

When Windows starts (INT 2Fh AX=1605h) it also names what each virtual
machine needs its own copy of, as MS-DOS 6.22 does: the console's state, the
allocation strategy and the link to upper memory. Windows changes the last
for its machines; without this it stayed changed after Windows, and `MEM`
said "Memory blocks are damaged". It keeps 272 bytes. An XT has no
use for it; `SETUP` puts it in `CONFIG.SYS` on a 386:

    MODULE=C:\DOS\DOSMGRTB.KMD

It costs nothing when not loaded; other graphical systems of the time that
run DOS programs in a 386's virtual machines likely ask the same.

## EMM386.KMD

In place of MS-DOS 5's `EMM386.EXE`, and like it needing an XMS driver
before it, `XMS.KMD`. The same options, as far as there are any:

    MODULE=C:\DOS\XMS.KMD
    MODULE=C:\DOS\EMM386.KMD [KB] [RAM | NOEMS] [FRAME=seg] [I=from-to]
                             [X=from-to] [H=handles]
    DOS=UMB

- No option: EMS, 256 KB, no upper memory, as with `EMM386.EXE`. KB: 16 to
  4080 (`EMM386.EXE` goes to 32768; ours has at most 255 pages, the EMS
  core's limit).
- `RAM`: EMS and upper memory. `NOEMS`: upper memory, no EMS: no
  `EMMXXXX0` then (the device is called `EMMQXXX0`, as `EMM386.EXE`'s), so
  programs find none (VCPI answers all the same, see below).
- `FRAME`: the page frame's segment, A000 to E000 in steps of 400; else the
  first free 64 KB from C000h, D000h, E000h, else any 64 KB that are.
- `I` and `X`: segments that are free (I) or not (X) where it would see
  otherwise; X wins. Several of each, eight in all.
- `H`: EMS handles, 2 to 255 (64).

Free is what has no ROM (55h AAh, its length) and reads all the same,
00h or FFh, 16 KB at a time from C000h to DFFFh; E000h to EFFFh only as a
whole, as many BIOSes have code there. So it finds what `EMM386.EXE` finds:
in QEMU, CC00h to DFFFh (the VGA BIOS ends at C8DFFh, SeaBIOS lies from
E0000h), 80 KB with `NOEMS`, 16 KB before the frame at D000h with `RAM`.
The blocks are handed out as `EMM386.EXE` does it, a paragraph in and one
shorter (CC01h, 13FFh paragraphs), through XMS functions 10h and 11h:
`EMM386.KMD` hooks `XMS.KMD`'s entry for them, as the specification wants
it. `DOS=UMB` links them in as with MS-DOS; `DEVICEHIGH`, `LH`, `MODULE=`
and `LOADMOD` use them. Tested side by side with HIMEM and EMM386, every
XMS function with each option, the upper blocks, `LH`.

EMS is the same core as `LTEMS.KMD`'s ([modules/emscore.inc](../modules/emscore.inc)):
all of EMS 4.0, functions 40h to 5Dh, EMSCHK's checks the same; `EMSDISK.SYS`
works on it. What a window shows is in the page tables: the monitor writes
them when the core maps a page.

`SETUP` offers `NOEMS` and `RAM` when it writes `CONFIG.SYS` on a 386 with
1 MB of extended memory or more, but suggests neither.

What it costs: about 1.3 KB below 1 MB with `NOEMS`, with EMS 4.5 KB (the EMS
core and its tables, 64 handles); in extended memory the monitor's 36 KB,
32 KB for DMA (below), the upper memory, the EMS and up to 12 KB for
aligning them, in two blocks of XMS, and VCPI's reserve, 32 KB and 4 KB for
each 4 MB of memory.

DOS and its programs run in V86 mode of the 386, as under `EMM386.EXE`.
The protected-mode part (descriptor tables, the
task with its I/O bitmap, the page tables, the handlers) lives in
extended memory. In the monitor:

- Interrupts and exceptions of V86 mode go on to the real-mode vectors, as
  if there were no monitor: the BIOS, DOS and every handler a program
  installs work on as they are. A division by zero ends in DOS's
  "Divide overflow".
- INT 15h AH=87h, the BIOS's move, which `XMS.KMD` uses: done by the
  monitor, through two windows in its page tables. AH=89h (protected mode)
  is refused, as `EMM386.EXE` does.
- A20: the ports of the keyboard controller (60h, 64h) and port 92h are
  trapped. A20 stays on, and the monitor gives the first 64 KB above 1 MB
  the memory below it when a program switches it off: memory wraps as on an
  8086. `XMS.KMD` answers as without the monitor, tested function by
  function.
- DMA: the two 8237 controllers' ports and their page registers are
  trapped. What a program writes to a channel's address, count and page is
  kept and given to the controller when the channel is unmasked, as the
  page tables say: upper memory and the page frame get their physical
  address. Where a transfer is not one piece physically (across two EMS
  windows) or crosses 64 KB (128 KB for channels 5 to 7) there, it goes
  through a buffer of 16 KB (as `EMM386.EXE`'s D=16), copied back when the
  count has run out or the channel is masked. Reading the address back
  gives the program's own. Not through the buffer: transfers longer than
  16 KB, and those that go round and round (auto-initialize). Tested with
  a diskette read into upper memory and across two EMS windows, and
  written from there, side by side with `EMM386.EXE`; without the
  translation, both come out wrong. **Different:** only what the controller
  has moved is copied back; `EMM386.EXE` copies all of a buffer nothing was
  read into, over the program's memory.
- Reading CR0 (`MOV EAX, CR0`) works, it says protected mode; `SMSW` too.
  `HLT` is passed over: the program goes on at once, as if an interrupt
  had come. Other privileged instructions (`MOV CR3`, `LGDT`, ...) stop
  the machine with a message in the top line, "EMM386: a program did what
  V86 mode does not allow, exception 0D at segment:offset"; Enter restarts
  it. In the BIOS (segment F000h) they restart it at once, for a BIOS
  that restarts that way on Ctrl+Alt+Del.

VDS 1.0, the Virtual DMA Services (INT 4Bh AH=81h, bit 5 of 0040:007Bh), is
for controllers that do their own DMA, bus masters such as SCSI cards: no
trapped port shows where they put the data, so their BIOS or driver asks
where a program's memory really is. All functions of Microsoft's
specification (application note PW0519): the version, lock and unlock,
scatter/gather lists as regions and as page table entries, a buffer of 16 KB
with its copies, and a channel's translation switched off and on, counted.
The buffer is not the one of the trapped controllers, so a diskette can be
read while a driver keeps it. Tested with an Adaptec AHA-1542CF and its BIOS
on 86Box, a hard disk read into upper memory and EMS and written from there
(without VDS it comes out wrong), and side by side with `EMM386.EXE`
(VDSTEST.COM): the same answers and errors. **Different:** a buffer that was
released can't be copied to or from any more; `EMM386.EXE` lets you. A driver
that does its own DMA and does not know VDS must still stay away from upper
memory and EMS.

VCPI 1.0 is for DOS extenders, programs that bring a protected mode of
their own: DOS/4GW, so Doom, which plays under `EMM386.KMD` with sound and
mouse. Functions DE00h to DE0Ch of INT 67h, and DE03h to DE05h and DE0Ch
through the far call from protected mode. The monitor answers them itself,
before INT 67h's vector, so nothing of it lies below 1 MB. A client's pages
come from what is free of XMS, not from the EMS pool, so 256 KB of EMS are
no limit: the monitor enters them in `XMS.KMD`'s table as blocks of its own
(another XMS driver: no pages), and the last page given back frees the
block. Only the reserve stays: DOS/4GW takes all of XMS and then asks VCPI
for its page tables. Tested side by side with `EMM386.EXE RAM`
(VCPITEST.COM): the same answers. **Different:** with `NOEMS`, `EMM386.EXE`
has VCPI without a page to give, ours gives them as ever, and Doom runs. A
LionsDOS extension is INT 67h AX=DEFFh, BX = the pages given out, for
`LOADMOD /U`.

Windows for Workgroups 3.11 runs with it, with EMS, `RAM` and `NOEMS`, on
86Box and in QEMU: Program Manager, a DOS box (which gets the upper memory
and, unless `NOEMS`, EMS of Windows'), out and in again, and after it all is
as before, with VCPI and a RAM disk in EMS. It needs `DOSMGRTB.KMD`, too.
Windows in 386 enhanced mode wants the processor for itself: as it starts
(INT 2Fh AX=1605h) it gets a routine that switches the monitor off, and on
again when it ends, and through the device `EMMXXXX0` a table of what lies
where below 1 MB and of the EMS handles, so that upper memory and EMS stay
usable. Microsoft never published that table ("Global EMM Import
Specification"); it is laid out as Taku Okazaki described it in Dr. Dobb's
Journal, September 1994, and as `EMM386.EXE` 4.48 fills it.

Windows 3.0 gets an older version of the table, 1.00, and runs in 386
enhanced mode with it on 86Box. It knows nothing of upper memory, so a
virtual device driver, `UMB30.386`, teaches it: that maps the module's upper
memory into Windows and each DOS box, one memory for all, as below 640 KB.
`EMM386.KMD` names the file to Windows 3.0 alone, as it starts, and Windows
loads it; it takes no memory otherwise. **Different:** `EMM386.EXE` carries
such a driver in itself (`LoadHi`); ours is a file of its own that has to lie
next to `EMM386.KMD` (`SETUP` puts it there). Without it the module says
"EMM386: no UMB30.386" and Windows 3.0 does not start; with `NOEMS` and `RAM`
only, as there is no upper memory otherwise. It is built with NASM alone, its
linear executable (LE) laid out by hand. Standard mode of 3.0 does not start with the module
loaded, nor does it with MS-DOS 6.22's `EMM386.EXE`; real mode does.

`LOADMOD /U EMM386` goes back to real mode and gives everything back, for a
program that wants the processor for itself (`EMM386 OFF`); not while DOS
has its upper memory (`DOS=UMB`), a program its EMS or a DOS extender its
pages. On a 286 or an XT the
module says it needs a 386 and loads nothing; the same without `XMS.KMD`
before it, or in protected mode already.

The kernel's own console is CON with the fast-output bit: characters go
through INT 29h. A console module that takes INT 29h over gets them all.

## ATAPI.KMD and ATA8086.KMD

An IDE (ATAPI) CD-ROM drive as the device MSCDEX asks for, in place of a
vendor's driver such as `OAKCDROM.SYS`:

    MODULE=ATAPI.KMD [/D:name] [/P:n]
    LOADMOD CDEX                        in AUTOEXEC.BAT (or MSCDEX /D:LDCDEX)

`/D:` is the device's name, `LDCDEX` without it; CDEX's or MSCDEX's `/D:`
names the same. `/P:` picks one drive: 0 primary master, 1 primary slave, 2
secondary master, 3 secondary slave. Without it, every CD-ROM drive there
is (IDENTIFY PACKET DEVICE, which hard disks refuse), each a unit of the
device, in that order; up to four. Each unit has its own state (disc
change, lock, audio). Loaded twice, with `/P:` and another `/D:` each, it
is two devices.

The device does what the CD-ROM driver specification of Microsoft's CD-ROM
Extensions asks: IOCTL input and output (the device's address, the head's
place, the device's status, sector and volume size, disc changed, the audio
disc's and tracks' data, the Q channel, the audio status; eject, lock,
close the tray), read long in cooked sectors of 2048 bytes (raw sectors are
refused), seek and prefetch, play, stop and resume audio. The drive gets
ATAPI packets in PIO, polled, with the BIOS clock for timeouts.

`ATAPI.KMD` needs a 186 or later (it reads the drive with `REP INSW`) and
keeps 1554 bytes. `ATA8086.KMD` is the same assembled for an 8086, with
the word loop instead; it keeps 1573 bytes. On an 8086, `ATAPI.KMD` says
so and loads nothing. Neither can be unloaded: MSCDEX keeps its address.

Tested (tests/test_redir.py) in QEMU, its IDE CD-ROM on the secondary
master: MSCDEX on either module on LionsDOS prints the same as on
`OAKCDROM.SYS` on MS-DOS 5, and files copied from the CD are the CD's.
Reading 16 MB through MSCDEX in QEMU took 9.9 s with either module,
10.2 s with `OAKCDROM.SYS` on LionsDOS and 10.5 s on MS-DOS 5. (QEMU
charges by port access, so the loop costs nothing extra there; on a real
machine `REP INSW` is the faster one.) QEMU plays no
audio, so the audio calls are untested; the Q channel gives track and
index in BCD.

## CDEX.KMD

CD-ROM drives as DOS drives, in place of Microsoft's `MSCDEX.EXE`, on any
CD-ROM driver that follows the driver part of Microsoft's CD-ROM
Extensions (`ATAPI.KMD`, a vendor's):

    MODULE=ATAPI.KMD                    in CONFIG.SYS
    LOADMOD CDEX [/D:name ...] [/L:D]   in AUTOEXEC.BAT

`/D:` names a driver's device, up to four of them; without it
`ATAPI.KMD`'s, `LDCDEX`, and `IMGCD.KMD`'s, `LDIMAGE`, those that are there. Each unit of each device gets a drive letter, in
that order, from `/L:` on, or the first free ones without it (`LASTDRIVE`
must leave some). MSCDEX's other switches (`/E /K /S /V /M:`) are taken and do
nothing. Not as `MODULE=`: the drives come after `CONFIG.SYS`.

The drives are a redirector's, through the kernel's INT 2Fh AH=11h, as
MSCDEX's: the same CDS (`\\D.\A.` as the root, so `TRUENAME` says the same),
the same SFT fields programs look at, the same errors (05h, or 41h for
what would write). The disc is read as ISO 9660 or as High Sierra (the
1986 draft before it, on discs such as Microsoft Bookshelf of 1987) from
its primary volume descriptor: 8.3 names, `;1` and what is longer cut off, files read-only,
hidden ones hidden, the label from the volume name; a disc change is seen
through the driver (IOCTL input 9) and the disc read again. Programs get
MSCDEX's calls of INT 2Fh AH=15h: 00h the drives, 01h their units and
driver, 02h to 04h the files the volume descriptor names, 05h a volume
descriptor, 08h sectors, 0Bh is it a CD drive, 0Ch the version (2.23, as
the last MSCDEX), 0Dh the letters, 0Eh which volume descriptor is used, 0Fh
a file's directory record (where it starts on the disc), 10h a request to the
driver. 06h and 07h, debugging, do nothing, as in MSCDEX; 09h, writing, is
error 1, as there.

**Same** as MSCDEX 2.23, tested side by side (CDENT.COM), 0Fh as follows:
the path's first character is skipped, whatever it is; `?` matches any
character, `*` none; a version (`;1`) does not count; errors are 2 for no
such directory, 12h for no such file, 0Fh for no CD drive. With bit 0 of CH
it fills a structure that is the same for ISO 9660 and High Sierra:

| | | |
|---|---|---|
| 00h | byte | sectors of the extended attribute record |
| 01h | dword | first sector |
| 05h | word | bytes a block, 2048 |
| 07h | dword | size in bytes |
| 0Bh | 7 bytes | date and time, as on the disc |
| 12h | byte | flags |
| 13h | 2 bytes | interleaving: unit and gap |
| 15h | word | volume in the set |
| 17h | byte | the name's length |
| 18h | 32 bytes | the name, with a 0, without its version |
| 38h | word | the version, 0 if it has none |
| 3Ah | byte | length of the system use area, which follows |

**Different:** 0Eh knows the primary descriptor only; MSCDEX also takes 0201h,
Shift-JIS. 0Fh takes a long directory's name cut to 8.3 on the way, and
doubled backslashes; MSCDEX does not. Behind the name and after an error
MSCDEX leaves rubbish in the buffer, ours zeros or nothing.

Joliet's long names, for `LFN.KMD` (below): Joliet keeps a second tree
of directories with the names in Unicode, whose files are those of the
first. `CDEX.KMD` hands out the first tree's entries, the short names that
`DIR` shows with MSCDEX too, each with its name from the second. A file's
is the one with the same place and size on the disc; a directory's is the
one whose name, made short as mkisofs makes it (capitals, `_` for what
ISO 9660 does not allow, cut at 8.3), is its own; else the one that holds
its first file. (An empty file has its name the first way, as empty
files may share their place.) Up to 127 characters, `;1` left off.

Rock Ridge's names (the POSIX names Linux's tools write,
[modules/rockridge.inc](../modules/rockridge.inc)) come first where a disc
has them, Joliet's or not, as on Linux: they are in the first tree's own
records (SUSP's "NM" entries, continued elsewhere through "CE"), so they
need no pairing. Up to 255 bytes of UTF-8; what is beyond 16 bits or no
UTF-8 shows as ♦, what a name may not have (`: \ * ?` and the like) as
`_`.

It runs the redirector on a stack of its own, keeps one sector (2048
bytes) for directories and the parts of sectors that files read (whole
sectors go straight to the program), and another for Joliet's
directories. `LOADMOD` shows 10320 bytes for it, `MEM /V` 27952 for
MSCDEX 2.23. It cannot be unloaded. Reading 16 MB through it on
`ATAPI.KMD` in QEMU took 8.6 s, 9.9 s through MSCDEX.

Tested (tests/test_redir.py): on `ATAPI.KMD`, the calls of REDIR.COM and
CDAPI.COM, `DIR`, `VOL`, `TYPE`, `CD`, `COPY` print the same as with
MSCDEX on `OAKCDROM.SYS` on MS-DOS 5; what would write to the disc fails
as with MSCDEX on LionsDOS. Two drives, as two units of `ATAPI.KMD` or
as two `ATAPI.KMD`s, are D: and E: as with MSCDEX on `OAKCDROM.SYS`. A
High Sierra disc (tests/mkhsg.py makes one) and Microsoft Bookshelf
(1987, if testprograms/BOOKSHELF.img is there: raw 2352-byte sectors)
read as with MSCDEX; Joliet's and Rock Ridge's names in tests/test_lfn.py.
Missing: AH=15h's 06h, 07h, 09h,
0Eh and 0Fh, audio discs' tracks as files.

## IMGDISK.KMD and IMGCD.KMD

Disk images as drives (**an extension**, not in MS-DOS). `MOUNT` is the
command, and loads the modules when they are missing:

    MOUNT C:\GAME.ISO            IMGCD and CDEX: a CD-ROM drive
    MOUNT E: C:\DISK1.IMG /RO    IMGDISK: a disk, read-only
    MOUNT                        lists them
    MOUNT E: /D                  E: is gone

    MODULE=IMGDISK.KMD [/U:n] [/F:n]
    MODULE=IMGCD.KMD [/U:n] [/F:n]

`/U:` is the number of images at once, 1 to 4 (2; CDs 1), `/F:` into how many
pieces an image file may be split on its disk, 16 to 1000 (128). They keep
1712 and 1440 bytes, 4 of them for each piece of each unit. Both are made
from [modules/image.asm](../modules/image.asm).

`IMGCD.KMD` is a CD-ROM device as `ATAPI.KMD`'s, so `CDEX.KMD` does all the
rest: long names, the calls of INT 2Fh AH=15h. There is one data track and no
audio. Another `MOUNT` into the drive is a disc change. `IMGDISK.KMD` is a
block device; the kernel gives it its letter (BX = 8 above).

Both run inside DOS calls and cannot ask DOS for the file. So `MOUNT` reads
from the FAT where the file's pieces are, once, and the module turns a sector
of the image into one of the disk, for that disk's own driver. `MOUNT`
leaves the file open, so `FORMAT` and `FDISK` leave its disk alone.

Limits:

- The image must be on a hard disk (or another loaded driver's), not a
  diskette, which could be taken out, nor on a CD. An ISO file on a mounted
  disk image works, a disk image on another does not.
- Deleting, moving or changing the file while it is mounted damages the disk
  once the drive is written to. `SHARE` refuses it; without `SHARE` DOS does
  not, as with any open file. Defragmenters must not run.
- ISO files have sectors of 2048 bytes. Raw images (`.BIN`) are refused.
- Of a hard disk image the first FAT partition of its table counts, not those
  in an extended one. Diskettes of DOS 1, without a parameter block, are
  refused.

Tested on 86Box and QEMU with images written by mtools and xorriso, in many
pieces, and compared afterwards; and with a real CD's ISO file on a 1 GB disk.

## MOUSE.KMD

A mouse driver, INT 33h, in place of `MOUSE.COM` or CuteMouse:

    MODULE=C:\DOS\MOUSE.KMD [/n]         in CONFIG.SYS
    LOADMOD MOUSE [/n]                  or later

`SETUP` offers the first when it writes `CONFIG.SYS`.

It looks for a mouse at the PS/2 port, then at COM1 to COM4 (with `/n`
only at COMn), and loads the driver for it from its own directory:

| | | keeps | without EGA or VGA |
|---|---|---|---|
| `MSMSESER.KMD` | serial, Microsoft's protocol, two buttons | 2576 | 2368 |
| `LGMSESER.KMD` | serial, Logitech's, a third button in a fourth byte | 2624 | 2416 |
| `WHMSESER.KMD` | serial, three buttons and a wheel | 2704 | 2496 |
| `MSMSEPS2.KMD` | PS/2 port, two buttons | 2448 | 2240 |
| `LGMSEPS2.KMD` | PS/2 port, three buttons | 2464 | 2256 |
| `WHMSEPS2.KMD` | PS/2 port, three buttons and a wheel | 2624 | 2416 |

(bytes; the memory block's header is 16 more.) Next to that, CuteMouse 2.1
takes 3152. Nothing of `MOUSE.KMD` itself stays: it copies itself out of
the way, reads the driver over its own start and goes on there, so
`LOADMOD` and `MEM /V` show the driver only, and `LOADMOD /U MSMSESER`
unloads it. Each driver can be loaded by itself, too; a serial one then
looks for the port, or takes the one of `/n` even if no mouse answers.

A serial mouse says who it is when its power comes on: `M`, `M3` for a
Logitech, `MZ` with a wheel. At the PS/2 port both makers' mice speak the
same protocol, and the two drivers differ only in the number of buttons.
Three has a Logitech that says so when asked its way; a mouse with a wheel
says so after being asked for 200, 100 and 80 reports a second.

**Extension, the wheel:** the `WH` drivers have CuteMouse's calls for it (its
`wheelapi.txt` 1.0; Microsoft's DOS drivers have none). AX=0011h returns
AX=574Dh and CX=1. Turns are counted from the last call, down is positive:
in BH from 03h, in BX from 05h and 06h when asked for button -1 (CX, DX: the
pointer when it was turned), in BH for a handler of 0Ch, whose event it is
with bit 7. The wheel pressed down is the middle button. A program that
takes BH from 03h for a part of the buttons is better off without the wheel:
`MODULE=C:\DOS\LGMSEPS2.KMD` in place of `MOUSE.KMD`.

`WHMSEPS2.KMD` takes the mouse's interrupt itself, for BIOSes hand on
packets of four bytes in different ways or not at all. It sets the mouse up
through the BIOS. The others leave all of it to the BIOS.

The six are one source, assembled six times. The calls are 00h to 10h,
13h to 17h, 1Ah, 1Bh, 1Eh to 21h, 24h and 26h; it says it is version 7.05.
The pointer is drawn in text modes and in the graphics modes 4 to 6 and 0Dh
to 13h. What was under it is kept in the part of the screen's memory that
no picture uses. What only an EGA or VGA needs is not kept without one.

Not there: Mouse Systems' protocol, bus mice, a pointer on a Hercules card's graphics or in SVGA
modes, the light pen (0Dh, 0Eh), other handlers (18h, 19h), and what
Microsoft's later versions have beyond 26h. IRQs other than 4 (COM1, COM3)
and 3 (COM2, COM4) cannot be chosen.

Tested (tests/test_mouse.py): on the emulated XT the calls of MOUSETST.COM
answer as with CuteMouse, and in a comparison by hand as with Microsoft's
`MOUSE.COM` 7.04 but for the speed (Microsoft's pointer goes slower, and
its counters with it; ours count the mouse's own steps); the pointer in ten
video modes, at the edges, what was under it comes back. In QEMU the PS/2
mouse and a serial Logitech, each with several drivers, and the wheel. In
86Box (`make 86box`) a PS/2 Model 30-286 and a Pentium board with a wheel at
the PS/2 port, an XT with a serial wheel mouse, an AT with a serial Logitech;
the wheel's calls answer as with CuteMouse. Never with a real
mouse, nor a PS/2 Logitech asked for its buttons.

## LFN.KMD

Long file names on FAT drives, as Windows 95 keeps them (VFAT), and the
calls it has for DOS programs, INT 21h AH=71h:

    MODULE=LFN.KMD                      in CONFIG.SYS
    LOADMOD LFN                         or in AUTOEXEC.BAT
    LOADMOD /U LFN                      gone again

A long name is kept in entries of attribute 0Fh right before the file's
own, whose short name programs that know nothing of long names see
(`PROGRA~1`), so a disk is one that Windows 95, Linux and mtools read as
theirs, and the other way round. Short names are made as by Windows 95:
the name in capitals without blanks and dots, `~1` and on where that is not
the name itself; a name that fits 8.3 but in small letters keeps it as
its short name and gets a long one too. Names are of code page 437, in
Unicode on the disk. A character code page 437 has not shows as ♦ (04h),
as Linux and Windows show a box with a question mark; a name with it can
be given back as shown, and a new one is written with U+2666, the ♦
itself.

The calls: 7139h `MKDIR`, 713Ah `RMDIR`, 713Bh `CHDIR`, 7141h delete (with
wildcards, SI = 1), 7143h attributes and times (BL = 0 to 8), 7147h the
current directory, 714Eh, 714Fh and 71A1h searching with handles (up to 8
at a time; the oldest is taken over when a ninth begins), 7156h rename,
7160h the true name (CL = 0, 1, 2: as it is, short, long), 716Ch open and
create, 71A0h the volume's details, 71A6h a handle's file, 71A7h times
between DOS and Windows (FILETIME), 71A8h the short name of a long one.
Others answer 7100h with carry, as on a DOS without long names.

On a drive of a redirector it asks the module that serves the drive for
the names (below): `CDEX.KMD` gives a CD's Rock Ridge or Joliet names, and later
modules for other file systems will give theirs the same way. Such a drive
is read-only: what would write fails as the old calls fail there. Where
no module answers (MSCDEX, a network) the calls answer 7100h, so programs
go back to the old calls.

An **extension**: entries whose short name Windows NT marks as small
letters (as Linux and mtools write `readme.txt`) are shown in those, as
Windows NT does; Windows 95 shows them in capitals.

With it `COMMAND.COM` knows long names too, as Windows 95's: `DIR` shows
them behind the short ones and `DIR /B` and `/S /B` only them, and the
directory heading, `CD` and the prompt's `$P` show the long path. Names
with blanks are given in quotes (`CD "My Documents"`); names are kept as
typed. `CD`, `MD`, `RD`, `DEL`, `REN`, `COPY`, `TYPE` take long names,
wildcards find them, and `REN` and `COPY` merge a pattern (`*.BAK`) with
the long name. `CD My Documents` needs no quotes. `FOR` gives long names
(`FOR /S` short ones), and has Windows 2000's switches and `%~` modifiers
([COMPATIBILITY.md](COMPATIBILITY.md)); a batch file's arguments may be
quoted names with blanks. A program found by its long name is started by
its short one, so it sees no blanks in its own path. Without the module
everything is as before.

What the kernel does for it: the call above, AH=71h handed over, and
entries made where there is room for the long name's entries before
them. It costs the kernel 144 bytes; `LOADMOD` shows 9504 bytes for the
module, 3500 of them its buffers and searches.

**The file systems' call** (ours): LFN.KMD asks through INT 2Fh
AX=4C46h, ES:DI = a request (struc `FSQ` of
[utils/kmd.inc](../utils/kmd.inc)) naming the drive. The module that
serves that drive answers AX = 0, the others pass it on. 0: the file
system's name (for 71A0h); 1: a directory, by its short path, to an
identifier of the module's own; 2: the next entry of one from a place in
it, as a FAT directory entry with its short name, its long name in
Unicode, and the place to go on from. Resolving paths, wildcards, the
code page and the calls themselves stay in `LFN.KMD`, so a module needs
only to read its file system.

Tested (tests/test_lfn.py): on a diskette with long names from mtools,
the calls through LFNTEST.COM; new files and directories, renames, deletes
and a directory that grows past a cluster, read back by mtools and checked
by `fsck.fat`; `COMMAND.COM`'s commands. Without the module, 7100h, and
long names' entries are no volume label. A Joliet CD from xorriso on
`ATAPI.KMD` and `CDEX.KMD`: the names both ways, `CD`, `TYPE`, `DIR /S`,
`COPY` to a diskette with the long names, and writing denied; one with
Rock Ridge's names too, which come first. `FOR`'s switches and `%~`, with
and without the module, a program started by its long name, `CD` without
quotes. Missing: FAT32 (the kernel reads FAT12 and FAT16 only).
