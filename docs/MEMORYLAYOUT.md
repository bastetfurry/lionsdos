# Memory layout

Where LionsDOS puts itself in memory, and how much it leaves for
programs, with and without `DOS=HIGH`. Measured with our `MEM` and `MEM /V`
on 2026-12-25 (after 0.4.2), on QEMU (639 KB, 3 MB extended memory) and on MartyPC as an
IBM XT (640 KB, 8088). MS-DOS 5 and DR DOS 6.0 were measured on the same
QEMU machine for comparison: MS-DOS 5 with our `MEM`, DR DOS with its own
(ours misreads DR DOS's upper memory); both agree on conventional memory.
Our `CONFIG.SYS` defaults: `FILES=20`, `BUFFERS=10`, `LASTDRIVE=H`. Each
system keeps its own defaults (DR DOS has 15 buffers).

## Conventional memory, from the bottom

| Bytes | What | Notes |
|---:|---|---|
| 1536 | interrupt vectors, BIOS data, DOS communication area | 0000:0000 up to 0060:0000 |
| 25532 | `LIONSDOS.SYS`: data 3820, code 21712 | with `DOS=HIGH` only the 3820 bytes of data stay here. The data is laid out as MS-DOS 5's where SHARE and Windows look, which costs about 100 bytes |
| 1180 | `FILES=20`, 59 each | |
| 5200 | `BUFFERS=10`, 520 each | 512 bytes of data and 8 for the table; `BUFFERS=10,,HMA` keeps the data of two here |
| 1160 | `LASTDRIVE=H`, 145 each | |
| 944 | other DOS tables | what `MEM` shows as "system" |
| | drivers and modules | `DEVICE=` and `MODULE=`, such as `XMS.KMD`: 2096 bytes, 608 with `DOS=HIGH` |
| 64 | a small free hole | |
| 1152 | COMMAND, resident part | 1136 bytes and its memory control block |
| 528 | COMMAND's environment | 512 bytes, `/E:` changes it |
| 336 | COMMAND's batch data | only while a batch file runs, such as `AUTOEXEC.BAT` |
| the rest | free for programs | |
| 23824 | COMMAND, transient part | at the very top, not owned: a program may use this memory. A checksum notices that, and COMMAND loads it again from `COMSPEC` |

## How much a program gets

QEMU, 639 KB (its BIOS keeps 1 KB at the top):

| `CONFIG.SYS` | LionsDOS | MS-DOS 5 | DR DOS 6.0 |
|---|---:|---:|---:|
| nothing | 617024 bytes, 602 KB | 592384, 578 KB | 586896, 573 KB |
| an XMS driver | 614928, 600 KB | 589216, 575 KB | 585216, 571 KB |
| the same and DOS in the HMA | 638128, 623 KB | 637632, 622 KB | 627360, 612 KB |
| the same and `BUFFERS=10,,HMA` (ours) | 642224, 627 KB | | |
| the same, upper memory and DOS in it | 638112, 623 KB, and 79 KB upper memory free | 629200, 614 KB, and 79 KB upper memory free (`EMM386.EXE` stays low) | 641472, 626 KB, and 44 KB of 100 KB upper memory free |
| `DOS=HIGH` without an XMS driver | 616944, 602 KB: the kernel's code stays low | | |

The drivers:

- **XMS:** `MODULE=XMS.KMD` for LionsDOS, `HIMEM.SYS` for MS-DOS 5, and
  `EMM386.SYS /FRAME=NONE` for DR DOS. DR DOS has no XMS driver without
  upper memory on a 386.
- **DOS in the HMA:** `DOS=HIGH` for LionsDOS and MS-DOS 5. For DR DOS,
  `HIDOS.SYS` and `HIDOS=ON`, its way on a 286.
- **Upper memory:** `PAM.SYS`, `UMB=CC00-DFFF` and `DOS=HIGH,UMB` for
  LionsDOS. `EMM386.EXE NOEMS` and `DOS=HIGH,UMB` for MS-DOS 5. For DR
  DOS, `EMM386.SYS /FRAME=NONE` and `HIDOS=ON`: it moves parts of itself
  into upper memory by itself, so less of that is left.

IBM XT with 640 KB:

| `CONFIG.SYS` | LionsDOS |
|---|---:|
| nothing | 618048 bytes, 603 KB |
| `DOS=HIGH` (no upper memory, no HMA on an 8088) | 617968, 603 KB: the code stays low, in a block of its own |
| `UMB=D000-EFFF`, a memory card there | 618032, 603 KB, and 127 KB upper memory free |
| `DOS=HIGH` and `UMB=D000-EFFF` | 639808, 624 KB: the kernel's code (21808 bytes with its header) in upper memory, 106 KB of it left |
| the same and `BUFFERS=10,,HMA` | 643904, 628 KB: 8 buffers (4128 bytes) up there too, 102 KB left |

## DOS=HIGH: where the kernel's code goes

The kernel's code is never written to once it is set up, so it can move.
Only its data, 3820 bytes, has to stay low. With `DOS=HIGH` the kernel
tries these places in order:

1. The first upper block of `UMB=` that has room for it, when that block is
   RAM from the start. On an XT with a memory card this is how `DOS=HIGH`
   works.
2. The HMA, if an XMS driver (`XMS.KMD`, or `HIMEM.SYS`) gives it all of it.
   Until the drivers are loaded the code waits at the end of memory.
3. Upper memory that a driver made usable, such as `UMB=` behind `PAM.SYS`.
4. Low memory, in a block of its own behind the drivers.

## BUFFERS=n,,HMA

An **extension** of ours. `BUFFERS=n[,m][,HMA]`: n from 1 to 99, m the
read-ahead of MS-DOS (0 to 8, accepted and ignored), `HMA` at the end. For
the default read-ahead write `BUFFERS=20,,HMA`.

With `HMA`, two buffers keep their data low and the others go into the HMA
behind DOS, as many as fit. Their table entries, 8 bytes each, stay low. The
kernel reads and writes a sector only through a low buffer, so the ones in
the HMA are a second level: one that is needed is swapped with a low one,
512 bytes copied, which is still much faster than the disk.

Without the HMA (no `DOS=HIGH`, no XMS driver, an XT) they go into a
block of their own: in upper memory if there is room, below 640 KB
otherwise. `MEM /V` shows such a block as `BUFFERS=`. If there is no room
at all, only the two low ones are kept.

`MEM /V` shows the split, for example
`1104  BUFFERS=10, 8 of them in the HMA`.

## The HMA with DOS=HIGH

| Address | What |
|---|---|
| FFFF:0010 | start of the HMA (1 MB) |
| FFFF:00D0 | the jump used by CALL 5 programs |
| FFFF:00E0 | the kernel's code, 21712 bytes |
| FFFF:55B0 | `XMS.KMD`'s functions, 1552 bytes; 608 bytes of it stay low |
| FFFF:5BC0 | free: 42048 bytes, 41 KB |

With `BUFFERS=10,,HMA` eight buffers follow at FFFF:5BC0, and 37952 bytes
are left from FFFF:6BC0.

Other programs ask for the free part with INT 2Fh AX=4A01h and take it with
AX=4A02h, as on MS-DOS 5. With `HIMEM.SYS` and `DOS=HIGH`, MS-DOS 5 leaves
15568 bytes of the HMA free, because its `BUFFERS` live there: with
`BUFFERS=40` only 2272 bytes are left.
