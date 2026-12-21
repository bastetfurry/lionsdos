# Kernel modules

An **extension** of ours, not in MS-DOS: parts of the system that only some
want are loaded when wanted, with `LOADMOD`, instead of making the kernel
bigger for everyone. Planned: a console on a VESA screen (`SVGA.KMD`), a
CD-ROM drive without a driver and MSCDEX (`CDROM.KMD`), long file names.

    LOADMOD file[.KMD] [arguments]      load a module
    LOADMOD                             list the modules loaded
    LOADMOD /U name                     unload one

What it costs: 304 bytes of kernel, the three calls below. A module costs what
it keeps of itself, rounded up to paragraphs, and its memory block's 16-byte
header.

## Memory

A module goes as low in memory as it can, not to the top: `COMMAND.COM` keeps
its transient part there (as MS-DOS's does) and would load it over the module.
`LOADMOD` first frees its environment and moves itself to the top, so the
module takes the environment's place if it fits, or the place right behind
`LOADMOD`'s PSP. What stays free below it is only that: 352 bytes with an
environment of 64 bytes. The block belongs to the module itself (its owner is
its own segment) and carries its name, so `MEM /V` shows it by name.

## The file

A module is a flat binary assembled at offset 0 of its own segment, so it
needs no relocations. It starts with a header of 24 bytes
([utils/kmd.inc](utils/kmd.inc) makes it):

| offset | | |
|---|---|---|
| 0 | 4 bytes | `KMD` and the version of this format, 1 |
| 4 | word | paragraphs it needs to start, its BSS too |
| 6 | word | offset of init |
| 8 | word | offset of exit, 0 if it cannot be unloaded |
| 10 | 8 bytes | its name, in capitals, blanks after it |
| 18 | dword | the next module; set by `LOADMOD` |
| 22 | word | paragraphs it keeps; set by `LOADMOD` |

`LOADMOD` calls init far, with CS = DS = the module's segment and ES:SI = the
arguments (they end with 0). With carry the module is not loaded, and DX is a
message in its segment (ends with 0, DX = 0 for none). Otherwise AX is how
many bytes it keeps from offset 0 (0: all), so start-up code goes at the end
and is dropped. `LOADMOD /U` calls exit the same way; with carry the module
stays.

## Kernel calls

INT 2Fh AX=4C44h, with BX:

| BX | |
|---|---|
| 5 | ES:DI = a character device header: into the chain right behind `NUL`, so it is found before one of the same name. With the console bits (0 and 1) it is the console from now on: handles open on the old one go over to it. Carry and AX = 1 for a block device |
| 6 | ES:DI = such a header: out of the chain again. If it is the console, the next console in the chain takes over, open handles too. Carry and AX = 5 if a handle is open on it otherwise, AX = 1 if it is not in the chain |
| 7 | ES:DI = the list of modules: a far pointer to the first one's header (0:0 = none); each header leads to the next |

The kernel's own console is CON with the fast-output bit: characters go
through INT 29h. A console module that takes INT 29h over gets them all.

## Next

- Block devices (a drive letter), for `CDROM.KMD`.
- Calls into the file system for a module that brings its own: the buffer
  cache, a directory search, and the redirector interface of INT 2Fh AH=11h,
  which MSCDEX uses.
