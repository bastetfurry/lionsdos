; SPDX-License-Identifier: GPL-3.0-only
; Shared constants and structure offsets (MS-DOS 5 layouts).

DOSSEG  equ 0x0060              ; DOS data segment, right above the BIOS data
NBUFS   equ 10                  ; sector buffers without BUFFERS=
NFILES  equ 20                  ; system file table entries without FILES=
NDRIVES equ 8                   ; drive letters without LASTDRIVE=

; caller's registers as copied to the DOS stack, addressed through BP
struc R
.ax:    resw 1
.bx:    resw 1
.cx:    resw 1
.dx:    resw 1
.si:    resw 1
.di:    resw 1
.bp:    resw 1
.ds:    resw 1
.es:    resw 1
.ip:    resw 1
.cs:    resw 1
.fl:    resw 1
endstruc

struc DPB
.drive:     resb 1
.unit:      resb 1
.bps:       resw 1
.spcmask:   resb 1              ; sectors per cluster - 1
.shift:     resb 1              ; log2 of sectors per cluster
.reserved:  resw 1
.fats:      resb 1
.rootents:  resw 1
.data:      resw 1              ; first data sector
.maxclus:   resw 1              ; highest valid cluster number
.spf:       resw 1
.root:      resw 1              ; first root directory sector
.dev:       resd 1
.media:     resb 1
.stale:     resb 1              ; FF = BPB must be read before use
.next:      resd 1
.hint:      resw 1
.free:      resw 1
endstruc

struc CDS
.path:      resb 67
.attr:      resw 1
.dpb:       resd 1
.clus:      resw 1
.assign:    resb 1              ; ASSIGNed: the drive used instead + 1
.unused:    resb 3
.rootofs:   resw 1
.ifs:       resb 7
endstruc

struc SFT
.refs:      resw 1
.mode:      resw 1
.attr:      resb 1
.info:      resw 1
.dev:       resd 1              ; DPB or device header
.start:     resw 1
.time:      resw 1
.date:      resw 1
.size:      resd 1
.pos:       resd 1
.relclus:   resw 1              ; last cluster used, relative to the start
.dirsec:    resd 1
.diridx:    resb 1
.name:      resb 11
.share:     resd 1
.machine:   resw 1
.psp:       resw 1
.shareofs:  resw 1
.absclus:   resw 1              ; last cluster used, absolute
.ifs:       resd 1
endstruc

struc PSP
.int20:     resw 1
.top:       resw 1
            resb 1
.cpm:       resb 5
.int22:     resd 1
.int23:     resd 1
.int24:     resd 1
.parent:    resw 1
.jft:       resb 20
.env:       resw 1
.stack:     resd 1
.jftsize:   resw 1
.jftptr:    resd 1
.prev:      resd 1
            resb 4
.version:   resw 1
            resb 14
.int21:     resb 3
            resb 9
.fcb1:      resb 16
.fcb2:      resb 20
.tail:      resb 128
endstruc

struc DTA                       ; FindFirst state kept in the caller's DTA
.drive:     resb 1
.name:      resb 11
.attr:      resb 1
.index:     resw 1
.dir:       resw 1
            resb 4
.fattr:     resb 1
.ftime:     resw 1
.fdate:     resw 1
.fsize:     resd 1
.fname:     resb 13
endstruc

struc UNIT                      ; block driver: one per drive
.next:      resd 1              ; the first 6 bytes as the drive data table
                                ; of MS-DOS's IO.SYS (INT 2Fh AX=0803h)
.bios:      resb 1              ; BIOS drive number, FF = no such drive
                                ; FOREIGN = belongs to a loaded driver
.drive:     resb 1              ; 0 = A:, for that table
.ticks:     resw 1              ; time of last access, floppies only
.spt:       resw 1
.heads:     resw 1
.hidden:    resd 1
.size:      resd 1              ; sectors in the partition, 0 = not known
.serial:    resd 1
endstruc

FOREIGN equ 0xFE

; A hard disk partition, as start-up and FDISK give them to the kernel
PENT_bios       equ 0           ; BIOS disk
PENT_hidden     equ 2           ; first sector
PENT_size       equ 6           ; sectors
PENT            equ 10

; LionsDOS's version, only here: the banner, INT 2Fh AX=4C44h BX=0 (BH.BL),
; the disks' names (tools/mkdist.py) and LDUPDATE's question for a newer one
%assign VER_MAJOR 0
%assign VER_MINOR 5
VERSION         equ VER_MAJOR * 256 + VER_MINOR
%defstr VERTEXT %[VER_MAJOR].%[VER_MINOR]

struc REQ                       ; device driver request
.len:       resb 1
.unit:      resb 1
.cmd:       resb 1
.status:    resw 1
            resb 8
.media:     resb 1
.buf:       resd 1
.count:     resw 1
.sector:    resw 1
.volid:     resd 1
.bigsec:    resd 1
endstruc
REQ_CHAR    equ REQ.media       ; non-destructive read returns its byte here

; error codes
E_FUNC      equ 1
E_NOFILE    equ 2
E_NOPATH    equ 3
E_HANDLES   equ 4
E_ACCESS    equ 5
E_HANDLE    equ 6
E_MCB       equ 7
E_MEMORY    equ 8
E_BLOCK     equ 9
E_FORMAT    equ 11
E_MODE      equ 12
E_DRIVE     equ 15
E_CURDIR    equ 16
E_DEVICE    equ 17
E_NOMORE    equ 18
E_SHARE     equ 0x20                ; sharing violation (SHARE)
E_LOCK      equ 0x21                ; lock violation (SHARE)
E_FULL      equ 39
E_EXISTS    equ 80
E_FAIL24    equ 83
E_NET       equ 0xFFFF              ; ours: a redirector's drive (lookup)
