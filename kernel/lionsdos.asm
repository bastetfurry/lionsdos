; SPDX-License-Identifier: GPL-3.0-only
; LIONSDOS.SYS, the LionsDOS kernel.
;
; The boot sector loads this file to 0800:0000. Start-up code (init.asm) then
; lays memory out like this and is discarded:
;
;   0060:0000   DATA + BSS      DOS data segment
;   after it    CODE            never written to once set up; DOS=HIGH moves
;                               it into the HMA or upper memory
;   after it    sector buffers
;   after it    first memory control block
;
; Conventions inside INT 21h handlers:
;   on entry  AX BX CX DX SI DI as passed by the caller, ES = caller's DS,
;             DS = SS = DOS data, BP = the caller's registers (struc R)
;   on exit   "ret" leaves the caller's flags alone, "jmp ok" clears carry,
;             "jmp ok_ax" also returns AX, "jmp fail" returns error AX
; Handlers may destroy every register but BP, DS and SS.

        cpu     8086
        %include "defs.inc"
        %include "kmd.inc"               ; kernel modules (docs/MODULES.md)
CODE_ORG        equ 0xE0

        section HEAD start=0 vstart=0 align=16
image_begin:
        mov     ax, cs
        mov     bx, section.INIT.start
        mov     cl, 4
        shr     bx, cl
        add     bx, ax
        push    bx
        mov     bx, init
        push    bx
        retf                            ; AX = segment of this image

        ; CODE starts at offset E0h of its segment, so that it fits into the
        ; HMA at FFFF:00E0 (DOS=HIGH) behind CALL 5's jump at FFFF:00D0
        section CODE vstart=CODE_ORG align=16 follows=HEAD
code_begin:
dosds:  dw      DOSSEG                  ; the only way to find our data
        %include "int21.asm"
        %include "char.asm"
        %include "driver.asm"
        %include "disk.asm"
        %include "parts.asm"
        %include "fat.asm"
        %include "file.asm"
        %include "write.asm"
        %include "fcb.asm"
        %include "mem.asm"
        %include "exec.asm"
        %include "misc.asm"
        %include "net.asm"
code_end:
        %include "data.asm"
        %include "init.asm"
