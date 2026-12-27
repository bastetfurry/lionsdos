# Compatibility

What LionsDOS 0.3 can do, measured against MS-DOS 5. As of 2026-12-23.

| Mark | Meaning |
|---|---|
| **same** | compared with a real MS-DOS 5.00: same result |
| done | written, but not compared |
| partly | works with the limits named |
| missing | not there yet |

"Same" covers the cases we tried, not every possible one. Most come from
`make test`, which runs the same programs on both systems and compares logs,
files and disks. The rarer calls come from a one-time probe that is not part of
the test suite.

## What needs work

Ordered by how much it seems to matter for games and the programs we want to run.

1. **More drivers of our own.** `ANSI.SYS`, `XMS.KMD` (for `HIMEM`), `LTEMS.KMD` (EMS on
   a Lo-tech board), `DOSMGRTB.KMD` (for Windows in 386 enhanced mode) and
   `EMSDISK.SYS` (for `RAMDRIVE /A`) exist. Microsoft's `EMM386` and
   `RAMDRIVE` work, but we cannot ship them; ours for upper memory on a 386
   is missing. Also missing in the kernel: `COUNTRY=`.
2. **A driver for a high-density drive as `B:` on an XT**, whose BIOS knows no
   such drive. It is to hook INT 13h for drive 1 only, see [PLAN.md](PLAN.md).
3. **Countries and keyboards.** US only, code page 437: AH=38h and AH=65h know
   no other country, AH=66h cannot change the code page (as MS-DOS without
   `NLSFUNC`). `KEYB` has the layouts US, UK, GR and FR, for 437 and 850,
   and GRTANDY of ours.
4. **`BREAK ON` and `VERIFY ON` do nothing.** The settings are stored and shown.
   Ctrl-C is only noticed during console calls, writes are never read back.
5. **Disk calls for tools:** AH=44h AL=0Dh (parameters, format, verify),
   AH=53h. `FORMAT` and friends need them.
6. **Larger disks and more of them.** See "Disks".
7. **Internals:** INT 2Fh AH=12h (but for what SHARE calls) and 08h
   (`DRIVER.SYS`, but for AX=0803h), AH=5D0Ah, AH=4B05h, buffers in the
   List of Lists.
8. **External commands.** `MEM FDISK FORMAT SYS CHKDSK EDIT ATTRIB LABEL MORE FIND SORT TREE COMP FC`
   `XCOPY REPLACE DISKCOPY DISKCOMP SUBST JOIN ASSIGN APPEND MODE LOADFIX DOSKEY PRINT DEBUG EXE2BIN`
   `KEYB` exist, and `SETUP`, `LOADMOD`, `LESS`, `LSBLK` and `LUA`, **extensions** of ours.
   Missing: `SHARE` (MS-DOS 5's `SHARE.EXE` works, see below), a full
   `SCANDISK` (surface scan) and the rest; the order is in [PLAN.md](PLAN.md).

## INT 21h

| AH | Function | Status |
|---|---|---|
| 00, 4C, 4D | end program, get exit code | 4C, 4D **same**; 00 done |
| 01, 02, 06, 08-0B | console | **same**; in 0A F1, F3 and F6 (end of file, `^Z`) as in MS-DOS, the other editing keys missing |
| 07, 0C | read without echo, flush and read | done |
| 03-05 | serial port, printer | done. Devices `COM1`-`COM4` and `LPT1`-`LPT3` as MS-DOS 5's, through the BIOS (INT 14h, 17h). A COM port reads one byte ahead, so that a console on it (`CTTY COM1`) sees Ctrl-C; MS-DOS 5's then says "Write fault error writing device COM1". A printer's timeout bit counts only while the printer is still busy or failing (QEMU's BIOS sets it after every byte) |
| 0D, 0E, 19 | flush, choose drive | 0D, 19 **same**; 0E done, returns `LASTDRIVE`, **same** |
| 0F-17, 21-24, 27, 28 | FCB files | **same** |
| 18, 1D, 1E, 20, 6B | nothing, on MS-DOS either | 18, 1D, 20, 6B **same** |
| 1A, 2F | disk transfer area | done, used by every test |
| 1B, 1C, 1F | drive data | done |
| 32, 36 | drive parameters, free space | **same** |
| 25, 35 | interrupt vectors | done |
| 26, 50, 51, 55, 62 | program segment prefix | done |
| 29 | parse a name into an FCB | **same** |
| 2A-2D | date and time | **same**, except that the set time is not rounded down |
| 2E, 54 | VERIFY | partly: stored, no effect |
| 30 | version 5.00 | partly: with AL=0 the OEM number is 00h, MS-DOS 5.00 says FFh |
| 31 | stay resident | done, with CuteMouse and SideKick |
| 33 | BREAK, boot drive, version | partly: BREAK has no effect; AL=02h and 03h missing. AL=06h: DH bit 4 set with the kernel in the HMA, as MS-DOS 5 |
| 34 | InDOS flag | done |
| 37 | switch character | **same** |
| 38 | country | partly: United States only |
| 39-3B, 47 | directories | **same** |
| 3C-42, 5B | files | **same**. In names a blank is a character as any other, as in MS-DOS 5, and blanks at the end of the name or the extension fall away: `"DOSX.EXE "` is `DOSX.EXE` (Windows 3.11's Setup starts it so); the same in all functions that take names |
| 43 | attributes | **same**, apart from leftovers in AX; the root reads as a directory (10h) |
| 44 | device control | partly, see below |
| 45, 46, 67, 68 | duplicate, more handles, commit | **same**; 67 done |
| 48-4A | memory | **same** |
| 4B | start programs | partly: AL=00h and 03h **same**, 01h done, 05h missing |
| 4E, 4F | find files | **same**. **Different:** a search for the volume label skips the entries of long names (attribute 0Fh), which MS-DOS 5 takes for the label (as do its DIR and VOL on a disk Windows 95 wrote); FCB searches the same |
| 52 | List of Lists | partly: our sector buffers are not in it |
| 53 | parameter block for drivers | missing, changes nothing |
| 56, 57, 5A | rename, file date, temporary file | **same** |
| 58 | allocation strategy, upper memory link | **same** as MS-DOS 5, tested side by side with `HIMEM`, `EMM386` and `DOS=UMB` and without: which values are taken, the link state, where a block lands with each strategy linked and unlinked (unlinked, 40h and 80h do nothing, as in MS-DOS) |
| 59 | extended error | **same** in the cases tested |
| 5C | lock | **same** as MS-DOS: with `SHARE` (below) lock and unlock, without it invalid function |
| 5D | internals | partly: AL=06h done, 0Ah (set extended error) and the rest missing |
| 5E, 5F | network | 5E00h and 5E01h (machine name) **same** as MS-DOS 5 without a network: 5E00h answers "no name" (15 blanks) until 5E01h sets one; Windows 3.0's Setup takes an error there for a network. The rest: invalid function, as there |
| 60 | full path name | **same**. Through `ASSIGN`, `SUBST` and `JOIN`: the true name. A `\` at the end is kept (`Z\` is `B:\Z\`), which MS-DOS 5's `XCOPY.EXE` relies on. A device without a path, or as `\DEV\NUL`, is `B:/NUL`. Errors as there (2 for a name that cannot be one). **Different:** a device on a `SUBST` drive has that drive's letter (MS-DOS 5: a wrong one, `P:/NUL` for `E:`), `NUL.` loses its dot, and a network name (`\\SRV\SHARE\F`) needs a network |
| 63 | double-byte characters | **same**: AL=00h the empty lead byte table with carry clear (without it MS-DOS 5's `XCOPY.EXE` reads a table from memory it never wrote), 01h and 02h the interim console flag |
| 65, 66 | country tables, code page | **same** for the United States and code page 437: the upper case, file name, terminator, collating and DBCS tables are MS-DOS 5's, byte for byte; 6520h-6523h upper case and yes/no. Setting a code page fails, as on MS-DOS without `NLSFUNC`. MS-DOS 5's `SORT.EXE` needs them |
| 69 | serial number | done: get and set serial number, label and file system name in the boot sector, if it has them |
| 6C | extended open | partly: the critical error handler off (2000h) for the open itself, not for later reads and writes of the handle; no commit after every write |

Sharing modes of AH=3Dh are accepted and not enforced, as on MS-DOS without
`SHARE`; with one, they are (below). "Child does not inherit the handle" works with 3Dh and 6Ch and is the
**same** as on MS-DOS.

**SHARE.** DOS calls SHARE through 15 far pointers at 90h in its segment, as
MS-DOS 4-6 does, and they point to MS-DOS's defaults until a SHARE sets them:
at each open of a file (devices are not asked), close, a process's end, lock
and unlock (AH=5Ch), read and write (does a lock of another stand in the way),
a change of size or date, and before delete, rename and setting attributes (is
the file open). For SHARE, DOS's working data it reads is at MS-DOS 5's
offsets (the current file table entry, the file name, the position, the
machine number and PSP, the lock range, the value of AX), and INT 2Fh answers
1201h, 1214h, 1216h and 1220h. MS-DOS 5's `SHARE.EXE` and Windows for
Workgroups 3.11's `VSHARE.386` work that way: the **same** as MS-DOS 5 with
them, step for step (tests/progs/sharetst.asm, tests/test_share.py; in
Windows by hand, two DOS boxes). As in MS-DOS, a refusal is tried
again [1Ah] times with a pause of [1Ch] (AX=440Bh sets them), then becomes a
critical error only for compatibility mode or FCBs (read and write: AH=1Eh,
1Fh; opens, delete, rename and attributes: 1Ch; DI=0Ch), else error 5, which
AH=59h reports as 20h (sharing) or 21h (lock violation). `COMMAND` then says
"Sharing violation", as MS-DOS's. Delete of an open file: error 2, 5 after a
failed critical error. **Different:** files opened by FCB are not shown to
SHARE.

**AH=44h**

| AL | Status |
|---|---|
| 00 | **same** |
| 01, 06 | done |
| 07 | done; a device's driver is asked (output status), so a busy printer says not ready |
| 02, 03 | **same** |
| 04, 05 | an error for our own disks, **same**; loaded disk drivers: missing |
| 08 | **same**, loaded drivers are asked; like 09, it does not touch the disk, so an empty drive is no error (Norton Commander's installer asks this of A: and B:) |
| 09, 0A | answer "local", 09 with bit 15 for a `SUBST`, as MS-DOS; the other flag bits in DX differ |
| 0B | **same**: the retries for SHARE's refusals, count and pause |
| 0D | missing |
| 0E, 0F | **same**: which name a single floppy drive has now |
| 0C | **same**, e.g. the screen size from `ANSI.SYS` |
| 10 | done for devices |
| 11 | **same** for the calls tried: an error |

## Other interrupts

| INT | Status |
|---|---|
| 20, 27 | done |
| 22, 23 | done |
| 24 | **same** for disk errors, tested side by side with sectors made to fail: the areas in AH, Ignore offered for file data only (not for the boot sector, a FAT or the root directory), an Ignore that is not offered counts as Fail |
| 25, 26 | 25 **same**; 26 done |
| 28, 29 | done, SideKick uses 28 |
| 13, 19 | DOS's INT 13h goes on to the BIOS's, or to what INT 2Fh AH=13h sets; INT 19h (reboot) puts the BIOS's INT 13h back first, as MS-DOS 5 does: a boot sector then reads over DOS |
| 2E | **same** as MS-DOS 5's, tested side by side: the primary `COMMAND.COM` (`/P`) runs the line at DS:SI (count, text, CR) as if typed, for a program it started; `SET` and `CD` change its environment and directory, a batch file runs to its end; `EXIT` does nothing; all registers are lost, AX = 0. Like MS-DOS, it needs the memory where `COMMAND.COM`'s transient part lies to be free; unlike MS-DOS, which loads over whatever is there, it then refuses with AX = FFFFh. **Extension:** BX = the errorlevel of what the line ran (0 for internal commands). **Different:** the caller's DTA and INT 22h-24h come back unchanged (MS-DOS 5 loses its INT 23h always and its DTA after some commands); called from a batch file, the line runs first and the batch file goes on afterwards (MS-DOS 5 runs the rest of the batch file first); a call while one runs gets AX = FFFFh (MS-DOS 5 returns to the wrong program); Ctrl-C stops only the batch files the line started. Uses 30 bytes of the caller's stack |
| 2F | AX=4C44h: LionsDOS's own calls (below); AX=B7xxh once `APPEND` is loaded. AX=4A01h and 4A02h, free space in the HMA, as MS-DOS 5 with `DOS=HIGH`: `HIMEM` puts its own code there then. AH=11h, the network redirector, as MS-DOS 5's own answer without one: 1100h not installed, everything else invalid function with carry (Windows 3.0's Setup takes an unchanged AX for a network). AX=0803h: DS:DI = the drive data table list, as IO.SYS keeps it for `DRIVER.SYS`: one entry for each drive on a BIOS disk, the next at +0 (FFFFh ends), the BIOS drive at +4, the drive at +5; the rest of MS-DOS's entry (the BPB and more) is missing. Windows' SMARTDRV asks, and without an answer it wrote a byte into low memory. AX=1200h: AL=FFh. For SHARE: 1201h closes the current file table entry, 1214h compares DS:SI with ES:DI (ZF), 1216h gives the entry BX in ES:DI, 1220h the handle BX's byte of the current PSP's handle table. AH=13h **same**: DS:DX becomes the INT 13h handler DOS goes on to, ES:BX the one put back for a reboot (INT 19h), the old ones come back in their place; Windows calls it. AX=1605h (Windows starts): nobody answers, MS-DOS 5 names its `WINA20.386` there; Windows 3.1 does without it. AX=1607h BX=0015h, for Windows' DOS manager: only with `DOSMGRTB.KMD` ([MODULES.md](MODULES.md)), then **same** but for where DOS starts. Else nothing answers. **Same** as a bare MS-DOS 5 for SHARE, XMS, Windows, ANSI and CD-ROM; AH=12h's other DOS internals missing |
| CALL 5 | done, also with A20 on |

## Structures that programs look at

PSP, memory control blocks, List of Lists, file table, current directories, drive
parameters and swappable data area are laid out as in MS-DOS 5. As in MS-DOS, the
file table is two tables, the first in DOS's segment, the second in a segment of its
own: Windows 3.0 walks the chain in DOS's segment without looking for its end.
AH=55h makes a copy of the current PSP with the fields of a new one, as MS-DOS does;
Windows reads its tasks' environment and `PATH` through such. The FCB table
(List of Lists 1Ah) has one entry, which stays free: Windows 3.11's WIN386 loops
forever over a table of none (MS-DOS 5 has `FCBS=4`). Network
fields are empty. The byte at 4 in DOS's segment names the layout of
DOS's internal data for SHARE: 0 is DOS 3.x's, 1 DOS 4-6's. Ours is 1, as
MS-DOS 5's, and the data is laid out so (SHARE above): Windows for Workgroups
3.11's `VSHARE.386` reads it when Windows starts and puts its hooks there. The current directory structure (CDS) works as in MS-DOS:
`SUBST` (flag 1000h, the root at its offset 4Fh) and `JOIN` (flag 2000h, the count of
JOINed drives in the List of Lists at 34h) are set there, also by other programs.
**Different:** `ASSIGN` is no program in memory; the drive used instead is in the
CDS at 4Bh (+1), a byte MS-DOS leaves to networks, and INT 2Fh AX=0600h does not
answer. `\DEV\NUL` is `NUL`, whether there is a `\DEV` or not, as in MS-DOS.

A drive whose CDS has flag 8000h belongs to a network redirector, as in MS-DOS
4 to 6: Microsoft's `MSCDEX` sets one up for each CD-ROM drive. Every call on
such a drive goes to INT 2Fh AH=11h as MS-DOS 5 makes it, with the swappable
data area filled where MS-DOS has its fields (the names at 9Eh and 11Eh, the
last part of the name as in an FCB at 22Bh, search attributes and open mode at
24Dh, the current SFT and CDS at 27Eh, the search at 19Eh, AH=6Ch's action at
2D4h with its flag at 2D6h) and the errors mapped to what each call may return
as MS-DOS maps them (AH=59h tells the redirector's own). Its open files have bit
15 of the SFT's info word. A device name is one only without a path: `D:NUL` is
NUL, `D:\NUL` is the redirector's, as there (so `IF EXIST D:\DIR\NUL` does not
find directories on such a drive). **Same** as MS-DOS 5 with `MSCDEX`: the calls
and their errors one by one (tests/test_redir.py), `DIR`, `VOL`, `CD`, `TYPE`,
`COPY` from the CD, FCB searches and the volume label, programs started from
the CD (Dungeon Keeper's `DOS4GW`). **Different:** after AH=6Ch on an `MSCDEX`
drive, CX says what was done, as `MSCDEX` answers (1: opened); MS-DOS 5 gives
0. UNC names (`\\SERVER\...`, INT 2Fh AX=1123h) are not passed on yet.

## Memory

| | Status |
|---|---|
| Conventional memory, all three allocation strategies | done |
| Free for programs on a 640 KB PC | 602 KB with no `CONFIG.SYS` (MS-DOS 5: 578 KB), see [MEMORYLAYOUT.md](MEMORYLAYOUT.md) |
| XMS, EMS | with a loaded driver |
| Upper memory | `DOS=UMB` takes the upper memory blocks an XMS driver offers (`EMM386`), as soon as it is loaded, and links them in as MS-DOS 5 does: the same blocks and headers, tested side by side. `DEVICEHIGH`, `LH`, `MODULE=` and `LOADMOD` use them; `MEM` shows them. Without XMS, as on an XT with memory on a card, `UMB=` says where it is |
| `DOS=HIGH` | the kernel's code, about 19 KB: into the first upper block of `UMB=` that has room for it, so 624 KB stay free on a 640 KB XT. Else it waits at the end of memory while the drivers load, then goes into the HMA if `HIMEM` gives it, else into upper memory, else low after the drivers. With `HIMEM` alone: 622.9 KB free (MS-DOS 5: 622.7 KB), tested side by side, also with `EMM386` and `DOS=HIGH,UMB`. Our interrupt vectors point at jumps in DOS's data (55 bytes), as MS-DOS's do, so the code can move after a driver took one. In the HMA, INT 21h and 2Fh switch A20 back on through XMS (a local enable) when they are called with it off, as MS-DOS 5's do: 64 bytes below the first memory block, there whenever the code waited for the HMA |
| EXEPACKed programs below 64 KB | handled without `LOADFIX` |

## Floppy drives

With one drive, `A:` and `B:` are the same drive. Before the other name is used,
DOS writes what belongs to the diskette in the drive and asks for the other one;
INT 2Fh AX=4A00h can answer instead. The prompts come in the same order as on
MS-DOS 5, and both diskettes end up the same, for `COPY`, `TYPE`, `REN` and `DIR`.
The letter in use is kept at 0000:0504, as in MS-DOS.

A drive with a change line (INT 13h AH=15h says so: 1.2 MB and 1.44 MB drives
on an AT) is asked whether the diskette was changed, as MS-DOS does; Windows
3.0's Setup reads the drive again and again while it waits for the next
diskette, so a clock alone never notices the change. Without one, as on an
XT, a diskette is trusted for 2 seconds after the last access. Either way, a
changed or doubtful diskette is read anew when nothing is waiting to be
written to it, also a copy with the same serial number, as in MS-DOS.

## CONFIG.SYS

| | Status |
|---|---|
| `DEVICE` | **same**: what a driver is told, several drivers in one file, replacing `CON`, RAM disks |
| `FILES` (8-255) | **same**, but never fewer than 20 |
| `BUFFERS` (1-99) | **same**; the read-ahead number (0-8) is ignored. **Extension:** `BUFFERS=n,,HMA` or `BUFFERS=n,m,HMA` keeps two buffers below 640 KB and puts the others into the HMA, or without it into a block of their own, in upper memory if it fits ([MEMORYLAYOUT.md](MEMORYLAYOUT.md)) |
| `LASTDRIVE` | **same**; without it `H:`, MS-DOS says `E:`. 145 bytes per letter |
| `SHELL`, `INSTALL` | **same**; if the `SHELL` file is missing, `COMMAND.COM` is used |
| `BREAK` | partly: stored, no effect |
| `DEVICEHIGH` | **same**: into upper memory if it fits there, else low. `SIZE=` is ignored |
| `MODULE` | an **extension** of ours: `MODULE=file [arguments]` loads a kernel module among the drivers, see [MODULES.md](MODULES.md) |
| `REM`, `;` | done |
| `UMB` | an **extension** of ours: `UMB=D000-EFFF[,...]`, segments in hexadecimal, gives upper memory where no XMS driver does, such as an XT with a memory card above 640 KB. Each range is taken as far as it is RAM, tried in steps of 2 KB; `DOS=UMB` goes with it. Costs nothing resident. Tested on the emulated XT with a card at D000-EFFF, and on QEMU, whose shadow RAM a test driver opens |
| `DOS` | `UMB`, `NOUMB`, `HIGH`, `LOW` |
| `FCBS`, `STACKS`, `SWITCHES`, `MULTITRACK` | accepted, nothing happens |
| `COUNTRY`, `DRIVPARM` | missing, says so |

Loaded disks need 512-byte sectors, and beyond `H:` a higher `LASTDRIVE`; MS-DOS
raises it by itself.

Drivers of MS-DOS 5.00 tried in QEMU, with the same `CONFIG.SYS` on MS-DOS:

| Driver | Seen |
|---|---|
| `ANSI.SYS` | cursor, colours, position report, screen size; on the emulated XT, too |
| `HIMEM.SYS` | `MEM` finds XMS. With `DOS=HIGH` its code goes into the HMA, as on MS-DOS: 1168 bytes stay low. Without, it takes 10 KB more than on MS-DOS if it is the first driver: below 32 KB it keeps its code at 40 KB. **Different:** loaded just above that (MS-DOS 5's HIMEM 2.77 from segment 07F0h to 086Ch; Windows for Workgroups' 3.07 has the same code, its window lower), HIMEM moves its code over itself and then writes a word anywhere, into DOS too; MS-DOS is too big to ever load it there. LionsDOS loads it higher in its block then, past that window: the block ends where HIMEM's code does either way, so nothing is lost |
| `EMM386.EXE` | starts, `MEM` finds EMS; its upper memory with `DOS=UMB` |
| `RAMDRIVE.SYS` | conventional and extended memory, files copied |
| `SETVER.EXE`, `PRINTER.SYS`, `DISPLAY.SYS` | load; what they do was not tried |
| `SMARTDRV.SYS` | starts, but had no hard disk to work with |

Our own driver, `ANSI.SYS` (2.8 KB, Microsoft's takes 4.2): **same** screen, cursor,
keys and answers for the 83 cases in `tests/progs/ansi.asm`, also with
`/X`. `/K` and `/L` are accepted; `/L` does nothing. Not compared: screens of 43
and 50 lines, monochrome, redefining the extra keys of 101-key keyboards.

`EMSDISK.SYS`, an **extension** of ours: a RAM disk in expanded memory,
`DEVICE=EMSDISK.SYS [KB]` (16 to 32752, 64 without it, in pages of 16 KB).
It takes only those pages from the EMM; the rest of the EMS stays free for
programs. Any EMM of LIM EMS 3.2 or later. Laid out as `RAMDRIVE.SYS /A`
(one FAT, 64 root entries, clusters as large as FAT12 needs), labelled
`EMSDISK`. A program may keep its own pages in the page frame, its file
buffer there too: for each sector the mapping is saved, the disk's page
mapped where the buffer is not, and the mapping put back. Tested on LionsDOS
and MS-DOS 5 with `EMM386.EXE`, against `RAMDRIVE /A`: a program's pages
and data in the frame stay as they were, files, CHKDSK (also MS-DOS's, at
8 MB), the messages. On 86Box with the Lo-tech EMS board and its
`LTEMM.EXE` (EMS 4.0, frame at E000h): all of `tools/mkemstest.py`'s tests
(`make emstest-disk`). 483 bytes in memory (RAMDRIVE: 1.2 KB).

`LTEMS.KMD`, an **extension** of ours: expanded memory (LIM EMS 4.0) on a
Lo-tech 2 MB EMS board, in place of the board's `LTEMM.EXE`, as a kernel
module: `MODULE=LTEMS.KMD [/P:segment] [/I:port] [/H:handles]` (page frame
E000, port 260, 64 handles; the same switches as LTEMM's, which also
takes `/N /X /D /F /3 /Q`: ours does not). It finds the board's size by
itself (up to 254 pages, 4 MB). 3.5 KB in memory with 2 MB and 64 handles,
13 bytes less for each handle fewer (LTEMM: 6.2 KB). All functions of EMS
4.0; for `5Bh` the board has no alternate map register sets, so it keeps a
pointer to a context save area, as the specification allows.
`tests/progs/emschk.asm` calls each function, wrong ways too: on the
emulated XT (MartyPC's emulation of the board) everything is **same** as
with LTEMM r01 but for these, where ours follows the specification:

| | LTEMM | ours |
|---|---|---|
| a subfunction that is not there (`4E04h` and others) | 84h | 8Fh |
| `44h` with logical page 256 or above | maps some page | 8Ah |
| `4E01h` with a page the board does not have | sets it | A3h |
| `57h` with memory type 2 | 8Ah | 98h |
| `57h` over the page frame | moves | 94h |
| `57h` across a page's end | starts over at the source's start | goes on |
| `59h` while the system disabled it with `5Dh` | answers | A4h |

`LOADMOD /U LTEMS` unloads it while no program has pages ("EMS is in
use" otherwise). `tools/mkemstest.py --emm LTEMS.KMD` makes the test
diskette with it (it is on that diskette anyway).

## External commands

| | Status |
|---|---|
| `MEM` | own output: totals, XMS, EMS; `/V` lists everything in memory and what each setting of `CONFIG.SYS` costs. Upper memory after the rest, the same way. Not `/C`, `/P`, `/D`. Runs on MS-DOS, too, and agrees with its `MEM` |
| `FDISK` | a prompt in the manner of Linux's fdisk (`p n d t a o w q`), not MS-DOS's menus. `FDISK /ALL` (an **extension** of ours, for `SETUP`): one active partition of all of an empty disk, without questions, the same table as `n`, Enter three times, `a 1 w`; errorlevel 1 on a disk with partitions. Primary, extended and logical partitions: **same** tables, byte for byte, as MS-DOS 5's FDISK writes. FAT partitions end at 2 GB. The new drive letters are there at once, no restart. Writing a table for the first disk with a DOS partition but none active asks first: it would not start |
| `FORMAT` | `/S /Q /V /F /U`. Hard disk partitions: **same** parameters, FATs and root directory as MS-DOS 5's FORMAT, from 1 MB to 256 MB; 2 GB with 32 KB clusters works. Diskettes: 1.44 MB **same**; 160 KB to 1.2 MB by the usual tables. Marks bad clusters. Needs LionsDOS |
| `SYS` | `SYS [source] d:` as MS-DOS 5's: the two files (from source, else the drive DOS started from and COMSPEC) and our boot sector, keeping the disk's parameters; a file that is already where it goes stays |
| `SETUP` | onto the first hard disk from the diskette it is on, in text, not MS-DOS 5's screens: an empty disk becomes one partition (`FDISK /ALL`, if you say yes); C: not formatted: `FORMAT`; formatted: install over what is there (its files stay) or format first. Then `SYS C:`, the files into `C:\DOS`, the shell asked for (`CMDLITE.COM` as `C:\COMMAND.COM` if you choose it; suggested on an 8088 or 8086), and `CONFIG.SYS` and `AUTOEXEC.BAT` where there are none (`XMS.KMD` and `DOS=HIGH` on a 286 or later with extended memory, on a 386 `DOSMGRTB.KMD`; `MOUSE.KMD` if you say yes to it, and on a 386 with 1 MB of extended memory or more `EMM386.KMD`, with `NOEMS` or `RAM` and `DOS=UMB`; Enter means no, as a few programs do not run in V86 mode). A disk with partitions but none for DOS is left alone. Not from C: itself. **Extension:** `SETUP /U` updates the LionsDOS on C: from a diskette, a directory or a mounted image, without questions: `SYS source C:`, the files into `C:\DOS`, `CMDLITE.COM` again as the shell if it was; with `TCPIP.KMD` in `C:\DOS` the files of the folder `NET` too (but its `README.TXT`); `CONFIG.SYS` and `AUTOEXEC.BAT` stay. `LDUPDATE` ([NETWORK.md](NETWORK.md)) does it from the Internet |
| `EDIT` | our own, not MS-DOS's (which needs QBasic): used like nano. `^O` write, `^X` leave (asks), `^W` search (Enter alone: again), `^K`/`^U` cut and paste lines, `^C` where, `^G` help, arrows, Home/End, PgUp/PgDn, Ctrl+Home/End, nano's `^P ^N ^B ^F ^A ^E ^Y ^V ^D`. Files up to 64 KB; reads CR LF or LF, stops at ^Z, writes CR LF and ends the last line. Draws only what changed: on a 4.77 MHz 8088 with CGA a key in a line takes 6 ms, Enter 12 ms, a whole page 97 ms. Text modes of 40 to 132 columns and 25 to 60 rows; the screen comes back on leaving. Writes to video memory without waiting for retrace, so an original IBM CGA shows snow |
| `ATTRIB` | `[+R -R +A -A +S -S +H -H] [d:][path][name] [/S]`. **Same** as MS-DOS 5's ATTRIB, tested side by side: listing, `/S` order, changing directories by name, skipping hidden and system files that the command does not also change, its messages. One difference: when ATTRIB changes the file its output is redirected into, MS-DOS puts the old attribute back as COMMAND closes the file; LionsDOS keeps the change |
| `LABEL` | `[d:][label]`. **Same** as MS-DOS 5's LABEL, tested side by side: questions, messages, which characters are allowed, the label in the root directory and in the boot sector. One difference: an answer that begins with blanks. MS-DOS deletes the old label, fails to make the new one and leaves none; LionsDOS leaves the blanks out |
| `MORE` | **same** as MS-DOS 5's MORE, tested side by side screen by screen: rows counted as the BIOS fills them (long lines, lines of exactly the width), `-- More --` after all rows but two, any key goes on, ^C stops, tabs, ^Z |
| `LSBLK` | an **extension** of ours, not in MS-DOS (after Linux's lsblk): the diskette drives, hard disks with their partitions (primary, extended, logical) and CD drives, numbered `#0`, `#1`, ... for `DISKCOPY`, with their sizes and drive letters (hard disks' through INT 2Fh AX=4C44h, so on LionsDOS only). On the XT's BIOS a diskette drive's size is not known |
| `LOADMOD` | an **extension** of ours, not in MS-DOS: loads, lists and unloads kernel modules (`.KMD`), see [MODULES.md](MODULES.md) |
| `MOUNT` | an **extension** of ours, not in MS-DOS: a disk image or an ISO file on a hard disk as a drive, with `IMGDISK.KMD` or `IMGCD.KMD` and `CDEX.KMD`, see [MODULES.md](MODULES.md) |
| `XMS.KMD` | our `HIMEM.SYS`, a kernel module: `MODULE=XMS.KMD`. XMS 2.0 as MS-DOS 5's HIMEM 2.77, tested side by side function by function, errors too, with and without `DOS=HIGH`: the HMA, A20 global and local (off once loaded; HIMEM's count, which goes below 0, as well), blocks, moves, locks, sizes, 32 handles; no upper memory blocks (10h-12h, as HIMEM without EMM386). `DOS=HIGH` gets the HMA from it, and then its functions go into the HMA behind DOS, as HIMEM's do; DOS holds a local enable of A20 then, as MS-DOS 5 does, so one local disable switches it off (Windows' WIN386 counts on that); a call while it is off switches it on for the functions in the HMA and off again after. INT 15h AH=88h says 0 KB afterwards; after a BIOS move (AH=87h) A20 is as it was before. Moves through the BIOS; A20 through the BIOS, the keyboard controller or port 92h, whichever works. On a 286 or later; on an XT it says so. Below 640 KB: 592 bytes with `DOS=HIGH` (HIMEM: 1168), else 2 KB. **Different:** a move upwards onto itself works, as the specification wants (HIMEM's does not); the driver's revision (BX of function 00h) is 3.10, HIMEM 2.77's lower: Windows 3.1's Setup wants 3.00 or later. It can be unloaded while nothing uses it |
| `EMM386.KMD` | our `EMM386.EXE`, a kernel module: `MODULE=EMM386.KMD [KB] [RAM|NOEMS] [FRAME=seg] [I=from-to] [X=from-to] [H=handles]` after `XMS.KMD`, see [MODULES.md](MODULES.md). Upper memory as MS-DOS 5's EMM386.EXE finds and hands it out, tested side by side with `NOEMS` and `RAM`: the same blocks, linked in the same way, `LH` the same, every XMS function with each option the same (upper memory blocks too). EMS 4.0 with `LTEMS.KMD`'s core: all of EMSCHK's checks, `EMSDISK.SYS` on it. DMA into upper memory and the page frame, across two EMS windows too, through a 16 KB buffer where needed: a diskette read and written there as under EMM386.EXE. VDS 1.0 (INT 4Bh) for controllers that do their own DMA, and VCPI 1.0 for DOS extenders, the same answers as EMM386.EXE's. Windows for Workgroups 3.11 runs with it loaded. Privileged instructions stop the machine with a message, Enter restarts it; Ctrl+Alt+Del works. `LOADMOD /U EMM386` goes back to real mode and frees all, not while upper memory or EMS is in use. **Different:** EMS 4080 KB at most; VCPI's pages come from XMS, with `NOEMS` too; no `EMM386` command (`ON`, `OFF`, `AUTO`), no `W=`, `L=`, `A=`, `B=`, `D=`, `Mx`, `Pn=`, `/Pmmmm`; the BIOS's data at the top of low memory stays there. On a 286 or XT it says it needs a 386 |
| `LESS` | an **extension** of ours, not in MS-DOS: `LESS file` or `command \| LESS`. Up and down by row, screen, half screen, to start and end (arrows, PgUp/PgDn, Home/End and less's `j k space b d u g G`), `/` and `?` search either way without regard to capitals, `n` `N` again, found text highlighted, `h` help, `q` brings the screen back. The whole text in memory, as much as fits (tested with 105 KB); long lines wrap. On a 4.77 MHz 8088 a row down or up takes 20 ms, a screen 190 ms |
| `MAN` | an **extension** of ours, not in MS-DOS (after Unix's man): `MAN COPY`, `MAN CONFIG.SYS`, `MAN` alone for the list; shown as by `LESS`, or as plain text when the output goes to a file, a pipe or a printer. The pages are in `MAN.DAT` next to `MAN.COM`, in our own words. Errorlevel 1 without such a page |
| `FIND` | **same** as MS-DOS 5's FIND, tested side by side, screens and what it writes byte for byte: `/V /C /N /I` anywhere and together (`/C/N`), the string in quotes with `""` for a quote, files apart by blanks, `,` or `;`, standard input without files. Lines go out as they are (CR LF added where the text has none), a line longer than 4096 characters counts as several, ^Z ends a text, `/I` follows the country's case map (`ü` finds `Ü`). Errors to standard error; errorlevel 1 for wrong parameters, else 0. No wildcards, as in MS-DOS 5 |
| `SORT` | **same** as MS-DOS 5's SORT, tested side by side, screens and what it writes byte for byte: `/R`, `/+n`, the country's collating table (AH=6506h), alike lines in the order they came, ^Z, errors and errorlevels. It sorts as much as fits in memory (MS-DOS's stops at about 63 KB: an **extension**). A last line without CR LF ends like the others (MS-DOS adds a LF to it, or after a lone LF sorts a line that was never in the text) |
| `TREE` | **same** as MS-DOS 5's TREE, tested side by side, screens and what it writes byte for byte: `/F`, `/A`, label and serial number (or not), directory order, hidden and system entries left out, deep trees, invalid paths and drives, errors and errorlevels |
| `COMP` | **same** as MS-DOS 5's COMP, tested side by side, screens and what it writes byte for byte: `/D /A /L /N=n /C`, wildcards in the first name, a directory or a pattern like `*.BAK` as the second, the questions for missing names and options, `Compare more files (Y/N)?` (a key and Enter), at most 10 differences, sizes that differ, errors and errorlevels |
| `FC` | **same** as MS-DOS 5's FC, tested side by side, screens and what it writes byte for byte: text and binary (`/B`, or by the extensions `.EXE .COM .SYS .OBJ .LIB .BIN`), `/A /C /L /LBn /N /T /W /nnnn`, how it finds where the files match again, `Resync failed`, lines cut at 127 characters, wildcards in the first name and a pattern as the second, errors and errorlevels. Not copied: MS-DOS 5's FC leaves files open when comparing many and fails with too many open files |
| `XCOPY` | **same** as MS-DOS 5's XCOPY, tested side by side, screens, files, attributes and dates: `/A /M /D:date /P /S /E /V /W`, switches written onto names, the question file or directory, directories made as needed, hidden and system files left out, copies with the archive bit and the source's date and time, names read ahead per directory (a file it makes is not copied again), `Cannot perform a cyclic copy`, `File cannot be copied onto itself`, `Access denied` stopping, `File not found - ????????.TXT`, the errorlevels |
| `DISKCOPY` | **same** as MS-DOS 5's DISKCOPY, tested side by side with diskettes swapped, screens, errorlevels and the copies: one drive or two, `/1 /V`, the prompts, a target formatted while copying when it has no format DOS knows or other sectors per track or tracks (other sides do not count, as in MS-DOS), a new serial number, write protection, an empty drive, `Target diskette may be unusable`, copying another. Reads as much as memory holds at once (360 KB: one swap). Drives through the BIOS (INT 13h), not AH=44h AL=0Dh; also tried on the IBM XT's BIOS (formatting while copying, then `DISKCOMP`). Bad sectors: 5 tries a track, as MS-DOS; then `Unrecoverable read error`, `Target diskette may be unusable`, errorlevel 3; tested side by side and on the XT with a CRC error. **Extension:** a track that cannot be read is read again a sector at a time, so only its bad sectors are lost (MS-DOS 5 loses the rest of the track). **Extension:** either side can be a disk image file (`DISKCOPY A: GAME.IMG`, `DISKCOPY GAME.IMG A:`), copied exactly, without a new serial number; not on the diskette drive itself. **Extension:** a whole hard disk, a partition or a CD to an image file and back (`DISKCOPY #2:1 D:\P1.IMG`, `DISKCOPY E: CD.ISO`, `DISKCOPY D:\P1.IMG C:`): `#n` and `#n:p` as `LSBLK` numbers them, or a hard disk's or CD drive's letter; through INT 13h (its extensions where the BIOS has them, else CHS, tested both ways) and INT 2Fh AX=1508h (MSCDEX or `CDEX.KMD`), 32 KB at a time. Writing asks first, refuses a CD, the disk DOS started from, a disk with open files or with the image file on it, and an image larger than the disk; DOS forgets the drives written to, and reads a whole disk's partitions anew. A file holds 4 GB at most |
| `DISKCOMP` | **same** as MS-DOS 5's DISKCOMP, tested side by side: `/1 /8`, one drive or two, `Compare error on side 0, track 7`, the serial number not compared, `Drive types or diskette types not compatible`, the errorlevels, read errors (errorlevel 3, `side` in lower case as in MS-DOS). **Extension:** disk image files, as `DISKCOPY` |
| `REPLACE` | **same** as MS-DOS 5's REPLACE, tested side by side, screens, files, attributes and dates: `/A /P /R /S /U /W`, `/S` deepest directories first, hidden targets left alone, read-only ones only with `/R` (and read-only after), what goes to standard output and what to standard error, the messages and errorlevels 2, 3, 5 and 11 |
| `SUBST` | **same** as MS-DOS 5's SUBST, tested side by side: the list, `/D`, `DIR CD TYPE COPY VOL` on the drive, `CD ..` not above its root, the path checked before the drive, `Drive already SUBSTed`, `Path not found`, `Invalid parameter`, `Incorrect number of parameters`, errorlevel 1. Not in memory (as MS-DOS's) |
| `JOIN` | **same** as MS-DOS 5's JOIN, tested side by side: the list, `/D`, the directory made if missing, `Directory not empty`, not the current drive nor a root, the drive gone while JOINed, `CD` into it and out, errorlevel 1. Not in memory |
| `ASSIGN` | **same** as MS-DOS 5's ASSIGN, tested side by side: `x=y`, `x: = y:`, several at once or none if one is wrong, `x=x`, `/S[TATUS]`, the current drive and its directory shared, the messages. **Different:** not in memory (MS-DOS's: 1.5 KB), the kernel reads the drive table; errorlevel 0 or 1 (MS-DOS's: any) |
| `APPEND` | **same** as MS-DOS 5's APPEND, tested side by side: opening by handle and FCB, `/X` for finding and running, `/PATH:ON/OFF`, `/E` and the variable `APPEND`, `;`, the messages; only file not found is looked for again, not path not found. In memory under 1 KB (MS-DOS's: 9 KB). INT 2Fh AX=B700h, B704h, B706h, B707h as MS-DOS's; B702h, B711h missing. **Extension:** an FCB is also found in a directory written with `\` at the end |
| `MODE` | **same** as MS-DOS 5's MODE, tested side by side: serial ports (both forms, the defaults, retry), printers (columns and lines as Epson codes, retry, `LPTn=COMm`), the screen modes, `CON COLS= LINES=` through ANSI.SYS, `RATE= DELAY=`, the status and the messages; the bytes on the printers and serial lines too. Errorlevel 1 on every error, 0 after a status (MS-DOS's: 0 after "Unable to shift screen" and after an unknown COM port when rerouting, 1 after a status). Errors go to standard error. Retry and rerouting keep 256 bytes in memory, once. No code pages. **Extensions:** the serial port is set on the chip itself, so 19200, 38400, 57600 and 115200 baud and mark and space parity work (MS-DOS's: "Function not supported", or no parity); the status of a serial port shows its settings; `/?` |
| `LOADFIX` | **same** as MS-DOS 5's LOADFIX, tested side by side: it keeps the memory below 64 KB and runs the rest of the line with `COMSPEC /C`, so batch files and internal commands work too; the messages. Tested: the program lands above 64 KB, and the memory is free again afterwards. The errorlevel is the program's (MS-DOS 5's `COMMAND /C` gives 0). 551 bytes |
| `DOSKEY` | **same** as MS-DOS 5's DOSKEY, tested side by side, screen by screen: the keys (Left, Right, Ctrl+Left/Right, Home, End, Ins, Del, Backspace, Esc, Ctrl+Home/End, Up, Down, PgUp, PgDn, F7, Alt+F7, F8, F9, Alt+F10), the history and its size, macros with `$1`-`$9 $* $T $G $L $B $$` (unknown codes dropped), `/REINSTALL /BUFSIZE= /MACROS /HISTORY /INSERT /OVERSTRIKE`, the messages. INT 2Fh AX=4800h and 4810h as MS-DOS's; COMMAND.COM reads its lines through it. In memory 3.2 KB with the 512 byte buffer (MS-DOS's: 4 KB). **Extension:** Tab completes the file or directory name before the cursor, again for the next one that fits, in small letters if typed so |
| `PRINT` | **same** as MS-DOS 5's PRINT, tested side by side, screens and the bytes on the printer: the queue (`/Q`), adding with wildcards, `/C` and `/P` (also for the name before them), `/T`, the notes on the paper when a file is canceled while printing, tabs to every 8th column, the end at ^Z, a form feed after each file, the device asked for or `/D`, the ranges of `/B /U /M /S /Q`, a switch twice, the messages and where they go. INT 2Fh AX=0100h-0105h as MS-DOS's, for other programs. Prints on the timer (a turn every `/S` ticks, at most `/M` long) when DOS and the disk BIOS are free, and while DOS waits for a key; a byte goes out only when the device is ready, so a busy printer never holds up the program in front; tried on the IBM XT. Plain text for now; drivers for printers later. In memory 3.2 KB with the 512 byte buffer and 10 files (MS-DOS's: 5.6 KB). **Different:** errorlevel 1 when it stops on an error (MS-DOS 5's: always 0); `/U` is taken and not used; "Errors on list device" after 10 seconds without the printer taking a byte |
| `DEBUG` | **same** as MS-DOS 5's DEBUG, tested side by side with scripts fed through `<`: every command (`A C D E F G H I L M N O P Q R S T U W X ?`), the error marks and their columns, `R` with the next instruction and the memory it uses, `R F` and its errors, `E` byte by byte from the keyboard, `N` with the PSP's command tail, FCBs and AX, `L`/`W` of files and sectors, `.COM` and `.EXE` programs run with `G`, `T` and `P` (over calls, interrupts, loops and string instructions), "Program terminated normally". The disassembler gives the same text as MS-DOS 5's for all of LIONSDOS.SYS (code and data, 8086 and 8087), and the assembler the same bytes for all of its instructions, written out with the labels as numbers (both tests run on every `make test`): the shortest form, MS-DOS's choices between equal ones, its errors. No EMS (`XA XD XM XS`: "EMS not installed"). 11.9 KB (MS-DOS's: 20.6 KB). **Different:** `?` and `/?` in our own words |
| `EXE2BIN` | **same** as MS-DOS 5's EXE2BIN, tested side by side, screens and the files byte for byte: a start at 0000:0100 without relocations gives a .COM image, one at 0000:0000 a binary image with its relocations made for the segment asked for (1 to 4 hex digits, asked again otherwise; a relocation past the image changes nothing, one on its last byte only that byte), "File cannot be converted" for any other start, a stack segment or no `MZ`; `.EXE` added to the input, `.BIN` to the output, a directory as the output, the output in the current directory, input and output one file, "Insufficient disk space" (and no file left), the messages and where they go. 1.8 KB (MS-DOS's: 8.2 KB). **Different:** MS-DOS 5's reads the image as if the header filled whole 512 byte pages (as LINK writes it) and writes memory garbage for other headers, for a file shorter than its header says and for a .COM image smaller than 100h: ours reads any header right and says "File cannot be converted" for the others; images up to 64 KB - 1 (MS-DOS's: "Insufficient memory" from about 60 KB on); errorlevel 1 after an error (MS-DOS's: always 0); input that ends while the segment is asked for ends it; `/?` in our own words |
| `KEYB` | **same** as MS-DOS 5's KEYB for the layouts US, UK, GR and FR, code pages 437 and 850, tested side by side through INT 16h: every key of the typewriter part plain, with Shift, Ctrl, Alt, Ctrl+Alt, AltGr, Shift+AltGr, Shift+Ctrl and Caps Lock (Shift Lock for GR and FR), scan codes included; the dead keys followed by every key (the accented letter, the accent alone after Space, the accent and then the key otherwise); Ctrl+Alt+F1 (US) and Ctrl+Alt+F2 (back); KEYB alone telling the layout, a second KEYB changing it, the messages and errorlevels; KEYBOARD.SYS found next to KEYB.COM. The layouts are in our own KEYBOARD.SYS, made by `tools/keyboard.py`; only the one chosen stays in memory. On an XT keyboard, without AltGr, Ctrl+Alt is AltGr (tested on the emulated XT). 1 KB in memory (MS-DOS's: 6.1 KB). **Different:** `/?` in our own words; `/E` and `/ID:` are taken and do nothing; other layouts and code pages are not there yet. **Extension:** `GRTANDY`, the German keyboard of the Tandy 1000: its Up, Left and keypad . send the scan codes of a PC's ^, # and < keys, so these are left to the BIOS, and ^ # < > \| are on AltGr+6, 3, comma, dot and - (Tandy's `KEYBTGR.COM` has them on Ctrl+Shift); codes of up to 8 letters in KEYBOARD.SYS for that. On a Tandy 1000 (21h at F000:C000, model byte FFh) these three keys stay the BIOS's in every layout, decided when KEYB loads (tested on 86Box's Tandy 1000 SX) |
| `CHKDSK` | `[d:] [/F] [/V]`. Reports **same** as MS-DOS 5's CHKDSK, line for line, for what both find (lost chains, sizes, invalid clusters, cross-links, `..`; FAT12 and FAT16), on LionsDOS and on MS-DOS. Finds more: a directory with a size, copies of the FAT that differ, chains that go round. `/F` repairs so that `fsck.fat` finds nothing, which MS-DOS 5's `/F` does not always: a file that shares clusters with another gets its own copy of them, a chain that runs into another file after its size is cut there, a file whose chain breaks gets the size of what is left. Not: `CHKDSK *.*` (fragmented files) |

To install on a hard disk: start from the LionsDOS diskette and type `SETUP`.
By hand: `FDISK` (`n`, Enter three times, `a`, `1`, `w`), `FORMAT C: /S`,
copy what else is wanted. No restart in between; the next start can be from
the hard disk.

LionsDOS's own calls, INT 2Fh AX=4C44h ('LD'), BX = function:

| BX | |
|---|---|
| 0 | installed? AX = 0, BX = version |
| 1 | new drive letters for hard disk partitions: ES:DI = list, CX = count (10 bytes each: BIOS disk, pad, first sector, sectors). Carry and AX = 5 if a file is open on a letter that would change; then nothing changes |
| 2 | DL = drive: forget what is known of its disk (after formatting) |
| 3 | DL = drive: AL = BIOS disk (FF none, FE a loaded driver's), DX:CX = first sector, SI:DI = sectors |
| 4 | DS:SI = a path: ES:DI = it complete as the program sees it, drive as named, `SUBST` and `JOIN` not resolved (AH=60h resolves them). `DIR` shows it, as MS-DOS 5's |
| 5 | ES:DI = the kernel's pointer to the first kernel module (0:0 = none), see [MODULES.md](MODULES.md) |
| 6 | ES:DI = the table for Windows 3.0's DOS manager, DX:CX = the kernel's variables each virtual machine has its own copy of (offset in ES, bytes; 0 ends it); `DOSMGRTB.KMD` passes both on ([MODULES.md](MODULES.md)) |

## Disks

| | Status |
|---|---|
| FAT12, FAT16 | done; tested from 160 KB floppies to a 2 GB partition |
| Floppies of DOS 1 without parameter block | done |
| Partitions: types 1, 4, 6 and in an extended one (5) | done |
| Partition types 0Eh, 0Fh, FAT32 | missing |
| Drives | two floppies, up to four hard disks (tried: one), up to `LASTDRIVE`. Partitions change without a restart (`FDISK`) |
| Sectors | 512 bytes only |
| BIOS calls | CHS only, no LBA |
| Long file names | none in the kernel, as in MS-DOS 5. **Extension:** with `LFN.KMD`, as Windows 95 keeps them, its calls of INT 21h AH=71h, and `COMMAND.COM` shows and takes them; on a CD its Rock Ridge or Joliet names, with `CDEX.KMD` ([MODULES.md](MODULES.md)) |
| Booting | `LIONSDOS.SYS` anywhere in the root directory, on floppy or hard disk |
| Bad sectors | **same**: 5 tries, then INT 24h; Retry tries 5 times more. A sector of the first FAT that cannot be read is read from the second, without asking. Tested side by side with sectors that fail for good or a few times, and on the XT with a diskette image whose sector has a CRC error. **Extension:** a read of several sectors that fails is done again a sector at a time, so a sector that needs 6 to 9 tries is still read without asking, and Ignore loses only the bad sector (MS-DOS 5: the rest of that read, too) |

A write that does not fit stores as much as does; MS-DOS 5 drops that
whole piece. The count returned is too small on both.

**Different:** a write that fails, as on a write-protected disk, is kept
when the critical error is failed or aborted, and written when the disk
takes it, so a commit or close tried again succeeds and the file system
stays whole. MS-DOS 5 forgets it. Until then DOS shows the disk as changed
(a file being created is there), and each later write of the disk's
buffers asks again. Only on a write-protected drive of a loaded driver, such
as an image `MOUNT /RO` made a drive, it is forgotten, as in MS-DOS 5. A
write-protected disk, or a ROM disk the BIOS shows as
a drive, can be started from and used (tested in QEMU): nothing on it is
written, only a pipe needs `TEMP` on a drive that can be written, as in
MS-DOS.

## COMMAND.COM

`CMDLITE.COM`, built from the same files, is the same but for what the table
marks as Windows 2000's (`FOR /D /R /L /F`, `%~`) and the long names, which
it does without as MS-DOS 5's does: with `LFN.KMD` loaded it sees the short
names. It keeps our other extensions. 13318 bytes, against 18396; it starts
in 1000 paragraphs (16 KB) where `COMMAND.COM` needs 1600. Its tests are
`COMMAND.COM`'s side by side with MS-DOS 5 (`test_command`, the batch files).

| | Status |
|---|---|
| `CD COPY DEL ERASE MD RD REN` and their long names | **same** files on disk in the tests |
| `CALL ECHO FOR GOTO IF REM SHIFT`, `%0`-`%9`, `%NAME%` | **same**; with echo on, the prompt after a batch file's last line too, as MS-DOS 5's shows it. **Extension:** `FOR` inside `FOR`, with another letter (MS-DOS 5: `FOR cannot be nested`) |
| `FOR /D /R /L /F`, `%~` | an **extension** of ours, as Windows 2000's `FOR`: `/D` directories, `/R [path]` the tree below it (by name, not into hidden directories, as `DIR /S`), `/L (start,step,end)` signed 32-bit numbers, `/F ["options"]` the lines of files, of a `"string"` or of a `'command'`'s output, split by `eol= skip= delims= tokens= usebackq`. `%~` on FOR's variables and on `%0`-`%9`: `f d p n x s a t z` and `$NAME:`. `%~t` is `MM-DD-YYYY HH:MM`. **Different:** a FOR /F token a line lacks is empty; a line with none of its tokens is skipped. **Ours alone:** `/S` gives the short names where `LFN.KMD` gives long ones. Missing: `( )` blocks over several lines, `ELSE`. What FOR goes through is gathered first, up to 64 KB of it |
| `SET PATH PROMPT`, `<`, `>`, `>>`, pipes | **same**; the first environment has an empty `PATH=` before `COMSPEC=`, which `PATH` shows as `No Path`, `PATH ;` leaves and `SET PATH=` removes, as in MS-DOS 5 (DR-DOS 6.0 and 7.03 have none, FreeDOS 1.4 starts with `PATH=.`) |
| `TYPE` | **same** |
| `CLS CTTY DATE EXIT PAUSE TIME VER VOL` | done; `VOL` and `DIR` show the serial number, as MS-DOS 5 does. `MODE COM1:9600,N,8,1` and `CTTY COM1`: the console is a terminal on the serial line (tested), `CTTY CON` there brings it back |
| `BREAK`, `VERIFY` | partly: shown and stored, no effect |
| `DIR` | partly: `/W /P /B /A /S`, `/A:` with attributes. `/S` **same** as MS-DOS 5: subdirectories by name, not hidden ones, a directory only where something is listed, full names with `/B`. `Directory of` as MS-DOS 5 with `SUBST`, `JOIN` and `ASSIGN`; not found through `APPEND /X`, as there. Missing: `/O /L`, `DIRCMD` |
| `COPY` | `/A /B /V`, `a+b`; `/V` is ignored. A single source is looked for first, as by MS-DOS 5 (a hidden one is not found; `APPEND` finds it only with `/X`) |
| `DEL /P` | **same**. **Extension:** `/P` before the name works too (MS-DOS 5: "File not found") |
| `LH`, `LOADHIGH` | **same** as MS-DOS 5's, tested side by side: the program runs with upper memory linked in and strategy 80h, so it and its environment go up there if they fit; both set back afterwards |
| `EXECUTEWITH` | an **extension** of ours: `SET EXECUTEWITH=LUA,C:\DOS\LUA.EXE;BAS,C:\QBASIC\QBASIC.EXE /RUN` runs `NAME` or `NAME.LUA` as `C:\DOS\LUA.EXE A:\FULL\PATH\NAME.LUA` and its arguments. The extensions are looked for after `.COM .EXE .BAT`, in each directory of `PATH` too, in any case; empty entries are skipped. A program found so is not itself run that way, so no entry can loop. A name with another extension, such as `X.BAS` without an entry, is no command, as in MS-DOS 5 (tested side by side) |
| `COMMAND /C`, `/P`, `/E:` | done; `/MSG` and others missing. `/C` passes the program's errorlevel on (MS-DOS 5's gives 0). The two FCBs of a started program are filled as by MS-DOS 5's (tested): `,` `;` `=` separate, `/x` gives `X`. Lines are read through `DOSKEY` when it is there. **Different:** in `a | b`, when a's redirection fails, b and the deletion of the pipe file still run (two `File not found` more) |
| `/?` | on every command and tool, as MS-DOS 5; the words are our own. The page comes from `HELP.DAT` (17 KB, an **extension**): for the shell's commands in the current directory or along `PATH`, for a tool next to it. Without it one line of what the command takes (`CMDLITE.COM`: that the file is missing). Where `/?` counts, tested side by side: anywhere on the line, for `ECHO FOR IF PATH PROMPT REM SET` only as the first word; for tools not between quotes, for `DEBUG DOSKEY LOADFIX` only as the first word. **Different:** a tool gives help even after a wrong argument, where MS-DOS 5's often stops at that first; `TREE /?` gives errorlevel 0 (MS-DOS 5: 1) |
| `TRUENAME` | **same** as MS-DOS 5's, which has it without telling: the name as INT 21h AH=60h gives it, so behind `SUBST`, `JOIN` and `ASSIGN`; its errors too. A device is `B:/NUL`. **Different:** a network name (`\\SRV\SHARE\F`) without a network: "Path not found", from AH=60h |
| `CHCP` | missing |
| `IF DIREXIST` | extra, as in DR-DOS 7.03. **Extension** of ours: false for a drive without a readable disk (none in it, unformatted, broken), and never "Abort, Retry, Fail", so a batch file can try a drive first; `IF EXIST` asks, as in MS-DOS |
| A drive that does not exist | **same**: `Invalid drive specification` before `DIR TYPE DEL COPY REN MD RD CD VOL` try anything |
| Critical errors | **same** answers: `Abort, Retry, Ignore, Fail?`, Ignore only when DOS allows it. Worded more shortly: `Write protected`, `Not ready`, else `Disk error, drive B` (MS-DOS: `Data error reading drive B` and the like) |

The texts of messages and listings are our own, so a program that reads the output of `DIR` may trip.

A quirk: an output redirection in front of a pipe. With
`ECHO x > A.TXT | ECHO piped` the DOSes we tried do three different things
(`tests/test_others.py` checks the table):

| | screen | `A.TXT` afterwards |
|---|---|---|
| MS-DOS 5, FreeDOS 1.4 | nothing | `piped`: the `>` goes to the last command of the pipe |
| DR-DOS 6.0 and 7.03 | `piped` | as before: the `>` is ignored, no file is made |
| LionsDOS | `piped` | empty: the `>` goes to the command it stands behind, whose output then goes into the pipe |

A batch file that relies on MS-DOS's way (which FreeDOS shares) does not do
the same here (nor on DR-DOS). Write the redirection at the end, `ECHO x | ECHO piped > A.TXT`,
which works the same on all of them.

How COMMAND finds what a line names, as MS-DOS 5 does, plus `EXECUTEWITH`:

1. `A:` alone changes the drive.
2. An internal command, also with `\` or `.` right after it (`CD\DOS`,
   `CD..`, `ECHO.`); with a drive or an extension (`C:DIR`, `\DIR`,
   `DIR.COM`) it is a file.
3. A name with `*` or `?` is no command.
4. A name with a drive or `\` is looked for only there. Otherwise in the
   current directory first, then in each directory of `PATH`, in order.
5. In each directory, a name typed with its extension is that file:
   `.COM`, `.EXE`, `.BAT`, or one of `EXECUTEWITH`; other extensions are no
   command. Without one: `NAME.COM`, `NAME.EXE`, `NAME.BAT`, then `NAME.EXT`
   for each entry of `EXECUTEWITH` in the order listed. The first that
   exists runs, so `X.COM` in `PATH`'s last directory still loses to `X.LUA`
   in the current one.
6. Nothing found: `Bad command or file name`.

## Programs

Nothing here has been played or used for long.

| Program | Seen |
|---|---|
| Commander Keen 1 | world map of a new game |
| Catacomb 3-D | first level |
| Catacomb Abyss | starts |
| Loom | up to the copy protection question; original installer works |
| Monkey Island 1 | first screens; original installer works |
| Paku Paku 1.6 | plays |
| Doom 1.9 shareware | installs from its own `INSTALL.BAT` (DE-ICE, the self-extracting archive, SETUP) onto C:; its DOS/4GW runs the demos in QEMU (486, 16 MB) with and without `XMS.KMD` and `DOS=HIGH`. Quitting through the menu, twice, gives back all conventional and extended memory. Under `EMM386.KMD`, too, with `RAM` and `NOEMS`, a Sound Blaster 16 and `MOUSE.KMD`: in QEMU and on 86Box (Pentium 100) |
| Norton Commander 4 | short sessions; its terminal opens, the serial line was not tried |
| Norton Commander 3.0 (German) | installs onto C:; at the end it says C: cannot be started from, see below |
| QBasic | short sessions |
| Turbo Pascal 5.5 | compiles and runs a program |
| WordStar 3.30, dBASE II 2.4 | run from their 160 KB disks and save files |
| Norton Utilities 4.5 | starts |
| SideKick 1.56 | pops up and calculates on the emulated XT. Not in QEMU, with MS-DOS 5 neither |
| CuteMouse (8088 version) | loads, finds itself, unloads. Ours: `MOUSE.KMD` ([MODULES.md](MODULES.md)) |
| Microsoft Mouse 7.04 (`MOUSE.COM`) | loads and works on the emulated XT |
| DESQview 2.25 | runs two programs with expanded memory (LTEMS) side by side on the emulated XT |
| Windows 3.0 (German) | Setup from a directory with all diskettes' files, as under MS-DOS 5 (the same screens and files). `WIN /R`, `WIN /S` and `WIN /3` start, with DOS boxes, in QEMU; `WIN /3` (386 enhanced mode) needs `DOSMGRTB.KMD`, see [MODULES.md](MODULES.md). With `EMM386.KMD` loaded `/R` and `/3`, with `DOS=UMB` too (`UMB30.386`); `/S` is refused as with MS-DOS 6.22's `EMM386.EXE`. 3.0a installed anew starts `/3` on 86Box, but in QEMU it returns to the prompt (MS-DOS 6.22 starts it there): open. Setup asks for `HIMEM.SYS` and `EGA.SYS` on disk 5, where they are as `HIMEM.SY$` and `EGA.SY$` (in the English 360 KB set on disk 10): copies under the asked names help, under MS-DOS 5 too. Its icon for a DOS box starts the first `COMMAND.COM` in `PATH`: in a directory left over from an MS-DOS that is Microsoft's, which wants its own DOS version, and no box opens |
| Windows for Workgroups 3.11 (German) | Setup from a directory with all diskettes' files, Express, as under MS-DOS 5 (the same screens). `WIN` starts in 386 enhanced mode, its only one, with and without `DOS=HIGH`, in QEMU: Program Manager, a DOS box (`MEM` there: 570 KB free), back, and out to the prompt. Needs `DOSMGRTB.KMD`. `VSHARE.386`, SHARE within Windows, loads: a file one DOS box keeps open with "deny all" cannot be read in another ("Sharing violation"), as on MS-DOS 5; no `SHARE` in `CONFIG.SYS` or `AUTOEXEC.BAT` needed. Setup puts `DEVICE=C:\WINDOWS\HIMEM.SYS` into `CONFIG.SYS`; next to `XMS.KMD` it says it is not needed and stays out, so the line can go. With `EMM386.KMD` (EMS, `RAM`, `NOEMS`), too, in QEMU and on 86Box: a DOS box full screen and in a window, a second start, `MEM` the same after it. Networking not tried |
| DESQview 1.03 | starts on the emulated XT. It needs a `PATH` variable, even an empty one: without one it overwrites its own code and shows nothing. The same under DR-DOS 6.0, which has none at the start; MS-DOS 5 and LionsDOS have one |

Tried on QEMU and on MartyPC's XT, never on a real PC. Sound has been measured,
but not listened to.

### Programs that look for MS-DOS's files

Some installers decide whether a drive can be started from by looking for
the system files of MS-DOS, PC DOS or Tandy DOS in its root directory:
`IO.SYS`, `MSDOS.SYS`, `IBMBIO.COM`, `IBMDOS.COM`, `TBIOS.SYS` or
`TDOS.SYS`. LionsDOS has `LIONSDOS.SYS` instead, so they think it cannot.
Norton Commander 3.0's installer does so (any one of the six will do for it,
found with hidden and system files) and then asks to copy the new
`AUTOEXEC.BAT` to the drive that starts; the installation itself is done.

It is harmless. To keep such a program quiet, make an empty `IO.SYS` in the
root before installing, and delete it afterwards if you like:

    TYPE NUL > C:\IO.SYS

LionsDOS itself does not look at it. A tool that wants to replace the
system files, such as MS-DOS's `SYS`, may take it for MS-DOS's, so better
not leave it there for good.

## Not planned

DR-DOS's private calls, and anything that came after MS-DOS 5.
