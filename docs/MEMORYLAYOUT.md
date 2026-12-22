# Memory layout

Where LionsDOS 0.2 puts itself in memory, and how much it leaves for
programs, with and without `DOS=HIGH`. Measured with our `MEM` and `MEM /V`
on 2026-12-22, on QEMU (639 KB, 3 MB extended memory) and on MartyPC as an
IBM XT (640 KB, 8088). MS-DOS 5 was measured on the same QEMU machine for
comparison, with the same `MEM`. `CONFIG.SYS` defaults: `FILES=20`,
`BUFFERS=10`, `LASTDRIVE=H`.

## Conventional memory, from the bottom

| Bytes | What | Notes |
|---:|---|---|
| 1536 | interrupt vectors, BIOS data, DOS communication area | 0000:0000 up to 0060:0000 |
| 22068 | `LIONSDOS.SYS`: data 3428, code 18640 | with `DOS=HIGH` only the 3428 bytes of data stay here |
| 1180 | `FILES=20`, 59 each | |
| 5200 | `BUFFERS=10`, 520 each | low even with `DOS=HIGH` (MS-DOS 5 puts its buffers in the HMA) |
| 1120 | `LASTDRIVE=H`, 140 each | |
| 944 | other DOS tables | what `MEM` shows as "system" |
| | drivers and modules | `DEVICE=` and `MODULE=`, such as `XMS.KMD`: 2032 bytes, 528 with `DOS=HIGH` |
| 64 | a small free hole | |
| 1152 | COMMAND, resident part | 1136 bytes and its memory control block |
| 528 | COMMAND's environment | 512 bytes, `/E:` changes it |
| 336 | COMMAND's batch data | only while a batch file runs, such as `AUTOEXEC.BAT` |
| the rest | free for programs | |
| 13072 | COMMAND, transient part | at the very top, not owned: a program may use this memory. A checksum notices that, and COMMAND loads it again from `COMSPEC` |

## How much a program gets

QEMU, 639 KB (its BIOS keeps 1 KB at the top):

| `CONFIG.SYS` | LionsDOS | MS-DOS 5 |
|---|---:|---:|
| nothing | 620528 bytes, 605 KB | 592384, 578 KB |
| an XMS driver (`MODULE=XMS.KMD`; `HIMEM.SYS` for MS-DOS) | 618496, 604 KB | 589216, 575 KB |
| the same and `DOS=HIGH` | 638640, 623 KB | 637632, 622 KB |
| the same, upper memory and `DOS=HIGH,UMB` | 638624, 623 KB, and 79 KB upper memory free | 629200, 614 KB, and 79 KB upper memory free (`EMM386.EXE` stays low) |
| `DOS=HIGH` without an XMS driver | 620512, 605 KB: the kernel's code stays low | |

Upper memory came from `PAM.SYS` and `UMB=CC00-DFFF` for LionsDOS, and
from `EMM386.EXE NOEMS` for MS-DOS 5.

IBM XT with 640 KB:

| `CONFIG.SYS` | LionsDOS |
|---|---:|
| nothing | 621216 bytes, 606 KB |
| `DOS=HIGH` (no upper memory, no HMA on an 8088) | 621200, 606 KB: the code stays low, in a block of its own |
| `UMB=D000-EFFF`, a memory card there | 621200, 606 KB, and 127 KB upper memory free |
| `DOS=HIGH` and `UMB=D000-EFFF` | 639840, 624 KB: the kernel's code (18656 bytes) in upper memory, 109 KB of it left |

## DOS=HIGH: where the kernel's code goes

The kernel's code is never written to once it is set up, so it can move.
Only its data, 3428 bytes, has to stay low. With `DOS=HIGH` the kernel
tries these places in order:

1. The first upper block of `UMB=` that has room for it, when that block is
   RAM from the start. On an XT with a memory card this is how `DOS=HIGH`
   works.
2. The HMA, if an XMS driver (`XMS.KMD`, or `HIMEM.SYS`) gives it all of it.
   Until the drivers are loaded the code waits at the end of memory.
3. Upper memory that a driver made usable, such as `UMB=` behind `PAM.SYS`.
4. Low memory, in a block of its own behind the drivers.

## The HMA with DOS=HIGH

| Address | What |
|---|---|
| FFFF:0010 | start of the HMA (1 MB) |
| FFFF:00D0 | the jump used by CALL 5 programs |
| FFFF:00E0 | the kernel's code, 18640 bytes |
| behind it | `XMS.KMD`'s functions, 1760 bytes; 512 bytes of it stay low |
| FFFF:4F90 | free: 45168 bytes, 44 KB |

Other programs ask for the free part with INT 2Fh AX=4A01h and take it with
AX=4A02h, as on MS-DOS 5. With `HIMEM.SYS` and `DOS=HIGH`, MS-DOS 5 leaves
15568 bytes of the HMA free, because its `BUFFERS` live there: with
`BUFFERS=40` only 2272 bytes are left.

Not yet: our `BUFFERS` could also go into the HMA. That would free another
5 KB below 640 KB with the defaults.
