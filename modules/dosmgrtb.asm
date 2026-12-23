; SPDX-License-Identifier: GPL-3.0-only
; DOSMGRTB.KMD: what a DOS 5 tells the DOS manager of a 32-bit protected
; mode system such as Windows 3.0 in 386 enhanced mode (WIN386's DOSMGR).
;
;   MODULE=DOSMGRTB.KMD
;
; DOSMGR looks after DOS for all its virtual machines. For a DOS it knows
; it patches the DOS code itself; a DOS 5, which came after Windows 3.0,
; tells it where its data is and that the patches are in place instead:
; INT 2Fh AX=1607h BX=0015h, as MS-DOS 5 answers it. Without such an
; answer DOSMGR searches the DOS code for MS-DOS's own instructions, finds
; none in LionsDOS and stops: "unsupported DOS version".
;
; INT 2Fh AX=1607h BX=0015h, CX =
;   0  CX = 1 (DOS does it), DX = where DOS and its drivers start in memory
;      (MS-DOS 5 says 0 for 70h; ours is lower: with 0 the DOS boxes stay
;      black), ES:BX = the table (the kernel's, kernel/data.asm)
;   1  DX = the patches wanted: BX = those in place, all of them, AX = B97Ch,
;      DX = A2ABh
;   3  DX = 1: CX = the size of a current directory entry, AX = B97Ch,
;      DX = A2ABh
;   5  AX = 0: no driver's size is known
; As in MS-DOS 5, which counts CX down to find the function: CX = 0 after
; the others up to 5, CX - 5 beyond.

        cpu     8086
        %include "kmd.inc"

        kmd     'DOSMGRTB', init, exit, 0

old2f:  dd      0
table:  dd      0                       ; the kernel's table

int2f:  cmp     ax, 0x1607
        jne     .on
        cmp     bx, 0x0015              ; DOSMGR's device number
        je      .ours
.on:    jmp     far [cs:old2f]
.ours:  jcxz    .query
        dec     cx
        jz      .patch
        dec     cx
        jz      .iret                   ; 2: take the patches out, ignored
        dec     cx
        jz      .size
        dec     cx
        jz      .iret
        dec     cx
        jnz     .iret
        xor     ax, ax                  ; 5: no driver's size is known
.iret:  iret
.query: inc     cx
        mov     dx, [cs:table + 2]      ; the kernel's data segment
        les     bx, [cs:table]
        iret
.patch: mov     bx, dx
.yes:   mov     ax, 0xB97C
        mov     dx, 0xA2AB
        iret
.size:  cmp     dx, 1
        jne     .iret
        mov     cl, 0x58                ; CX was 0
        jmp     short .yes

exit:   mov     ax, 0x352F
        int     0x21
        mov     dx, m_hooked
        cmp     bx, int2f
        jne     .no
        mov     ax, es
        mov     bx, cs
        cmp     ax, bx
        jne     .no
        push    ds
        lds     dx, [old2f]
        mov     ax, 0x252F
        int     0x21
        pop     ds
        clc
        retf
.no:    stc
        retf

m_hooked:       db 'DOSMGRTB: another program took INT 2Fh', 0

; ---- not kept ---------------------------------------------------------------

init:   mov     ax, 0x4C44              ; the kernel's table
        mov     bx, KM_DOSMGR
        mov     di, 0xFFFF
        int     0x2F
        mov     dx, m_kernel
        cmp     di, 0xFFFF
        je      .fail
        mov     [table], di
        mov     [table + 2], es
        mov     ax, 0x352F
        int     0x21
        mov     [old2f], bx
        mov     [old2f + 2], es
        mov     dx, int2f
        mov     ax, 0x252F
        int     0x21
        mov     ax, init
        clc
        retf
.fail:  stc
        retf

m_kernel:       db 'DOSMGRTB: this kernel has no table for it', 0
kmd_end:
