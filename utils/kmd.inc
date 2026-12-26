; SPDX-License-Identifier: GPL-3.0-only
; The header of a kernel module (.KMD), a LionsDOS extension (docs/MODULES.md).
; A module is assembled at offset 0 of its own segment, header first:
;
;       %include "kmd.inc"
;       kmd     'NAME', init, exit, dev ; exit 0: it cannot be unloaded
;                                       ; dev: a character device header
;                                       ; in it, 0 for none
;
; LOADMOD loads the file to offset 0 of a block of KMD.paras paragraphs and
; calls init far, with CS = DS = the module's segment and ES:SI = the
; arguments, ES:DI = the path it was loaded from (both end with 0). Carry: it is not loaded, DX = a message in its
; segment (ends with 0; DX = 0: none). Otherwise AX = the bytes it keeps
; from offset 0 (0: all of the block). Then the loader links its device in.
; /U takes the device out (not while a handle is open on it) and calls exit
; far the same way; carry and DX: it stays. Exit must undo what init did,
; such as hooked interrupts, or refuse when it cannot (another program
; hooked the same interrupt after it).

KMD_VERSION     equ     1

struc KMD
.sig:   resb 3                          ; 'KMD'
.ver:   resb 1                          ; KMD_VERSION
.paras: resw 1                          ; memory needed, paragraphs
.init:  resw 1
.exit:  resw 1
.dev:   resw 1                          ; a character device in it, or 0
.name:  resb 8                          ; upper case, blanks after it
.next:  resd 1                          ; the next module (LOADMOD links)
.keep:  resw 1                          ; paragraphs it keeps (LOADMOD)
endstruc

%macro kmd 4                            ; name, init, exit, device
        db      'KMD', KMD_VERSION
        dw      (kmd_end - $$ + 15) / 16
        dw      %2, %3, %4
%%name: db      %1
        times   8 - ($ - %%name) db ' '
        dd      0
        dw      0
%endmacro
; (the module puts "kmd_end:" after its last byte, its BSS too)

; INT 2Fh AX=4C44h, BX = this: ES:DI = the kernel's pointer to the first
; module (kernel/parts.asm)
KM_LIST         equ     5
; and this: ES:DI = the table for Windows 3.0's DOS manager (DOSMGRTB.KMD)
KM_DOSMGR       equ     6
; and this: CX:DX = LFN.KMD's handler of INT 21h AH=71h, 0:0 to take it
; away; the kernel's table below to ES:DI, AX = its code's segment. The
; kernel calls the handler far, inside INT 21h as it calls its own (DS = SS
; = its data, BP = the caller's registers, struc R in kernel/defs.inc); it
; returns far. It may call the kernel's near routines below: push a far
; return to itself, then LX.retf, then jump far to the routine
KM_LFN          equ     7

; and this: DL = a drive, ES:SI = struc ATT: a block driver in a module gets
; the drive, or loses it (kernel/parts.asm)
KM_ATTACH       equ     8
ATT_DRIVER      equ     0xFE
ATT_NONE        equ     0xFF
struc ATT
.what:          resb 1                  ; ATT_DRIVER or ATT_NONE
                resb 9                  ; 0
.dev:           resd 1                  ; the block device's header
.unit:          resb 1                  ; and which of its units
endstruc

; IMGDISK.KMD and IMGCD.KMD (modules/image.asm), right behind the header:
; where their images are. MOUNT fills this in.
struc IMG
.units:         resb 1                  ; units
.dev:           resw 1                  ; the device header
.usize:         resw 1                  ; bytes a unit has below
.frags:         resw 1                  ; pieces a file may be in
.tab:           resw 1                  ; the units
endstruc
struc U
.sft:           resd 1                  ; the image's open file, 0 = no image
.dev:           resd 1                  ; the driver of the disk it is on
.hunit:         resb 1                  ; and its unit, media byte
.media:         resb 1
.shift:         resb 1                  ; that disk's log2 (sectors a cluster)
.flags:         resb 1                  ; 1 read-only, 2 changed
.data:          resw 1                  ; its cluster 2's sector
.base:          resd 1                  ; where in the file the disk begins,
.size:          resd 1                  ; and its size, in sectors of 512
.drive:         resb 1                  ; IMGDISK: the letter, 0 = A:
                resb 1
.map:                                   ; each piece: its first cluster in the
endstruc                                ; file, on the disk; at the end FFFFh

struc LX                                ; the table, kernel/parts.asm
.ver:           resw 1                  ; 1
.retf:          resw 1                  ; code: a far return
.canon:         resw 1
.walk:          resw 1
.select:        resw 1
.dir_open:      resw 1
.dir_next:      resw 1
.freeentry:     resw 1
.dirty:         resw 1
.flushall:      resw 1
.fail:          resw 1
.lookup:        resw 1
.editentry:     resw 1
.functions:     resw 1                  ; INT 21h's table of handlers
.cdsptr:        resw 1
.upcase:        resw 1                  ; a far routine
.lfnslots:      resw 1                  ; data
.pathbuf:       resw 1
.name11:        resw 1
.dentry:        resw 1
.dentsec:       resw 1
.dentidx:       resw 1
.dircount:      resw 1
.dirclus:       resw 1
.netdrv:        resw 1
.isroot:        resw 1
.dpb:           resw 1
.srchattr:      resw 1
.curdrive:      resw 1
.found_dev:     resw 1
endstruc

; Long names on a redirector's drive (ours): LFN.KMD asks the module that
; serves the drive (CDEX.KMD; later others, FAT32 or ext) through INT 2Fh
; AX=KM_FS, ES:DI = a request (struc FSQ). A module serving that drive
; answers AX = 0 and the request's .err; any other passes it on, and AX
; stays KM_FS when none did. Names are as the drive's redirector has them:
; the short path, an entry as a FAT directory has it.
KM_FS           equ     0x4C46
FS_PROBE        equ     0                ; .ent = the file system's name
FS_OPEN         equ     1                ; .path's directory: .dir
FS_NEXT         equ     2                ; .dir's entry from .cur: .ent,
                                         ; .name, .cur for the next one
struc FSQ
.func:          resb 1
.drive:         resb 1                  ; 0 = A:
.err:           resw 1                  ; 0, or DOS's error (12h: no more)
.dir:           resb 8                  ; the module's, for the directory
.cur:           resb 8                  ; and where in it: 0 the start
.path:          resd 1                  ; far: "D:\DIR\SUB", short
.ent:           resb 32                 ; name, attributes, time, date, size
.name:          resw 256                ; the long name in Unicode, 0 at the
endstruc                                ; end; 0: none
