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
; INT 2Fh AX=1605h, Windows starts: its startup information, with the
; kernel's variables that each virtual machine needs its own copy of
; (instance data), as MS-DOS 6.22 gives its own: the console's state, and the
; link to upper memory, which Windows changes for its machines and puts back
; at its end only if it is told so here.
;
; As in MS-DOS 5, which counts CX down to find the function: CX = 0 after
; the others up to 5, CX - 5 beyond.

        cpu     8086
        %include "kmd.inc"

        kmd     'DOSMGRTB', init, exit, 0

old2f:  dd      0
table:  dd      0                       ; the kernel's table

INST    equ     6                       ; pieces at most
sis:    db      3, 0                    ; the startup information: version,
.next:  dd      0                       ; the next program's,
        dd      0, 0                    ; no VxD,
        dw      inst                    ; and the pieces: far address, bytes,
.seg:   dw      0                       ; ends with 0
inst:   times INST * 3 + 2 dw 0

int2f:  cmp     ax, 0x1605
        je      .start
        cmp     ax, 0x1607
        jne     .on
        cmp     bx, 0x0015              ; DOSMGR's device number
        je      .ours
.on:    jmp     far [cs:old2f]
.start: test    dl, 1                   ; (not standard mode)
        jnz     .on
        pushf
        call    far [cs:old2f]
        mov     [cs:sis.next], bx
        mov     [cs:sis.next + 2], es
        push    cs
        pop     es
        mov     bx, sis
        iret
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

init:   xor     dx, dx
        mov     ax, 0x4C44              ; the kernel's table
        mov     bx, KM_DOSMGR
        mov     di, 0xFFFF
        int     0x2F
        cmp     di, 0xFFFF
        je      .fail
        mov     [table], di
        mov     [table + 2], es
        mov     [sis.seg], cs
        or      dx, dx                  ; DX:CX = the pieces, but for an
        jz      .done                   ; older kernel's
        mov     bx, es
        mov     es, dx
        mov     si, cx
        mov     di, inst
        mov     cx, INST
.piece: mov     ax, [es:si]
        or      ax, ax
        jz      .done
        mov     [di], ax
        mov     [di + 2], bx
        mov     ax, [es:si + 2]
        mov     [di + 4], ax
        add     si, 4
        add     di, 6
        loop    .piece
.done:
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
.fail:  mov     dx, m_kernel
        stc
        retf

m_kernel:       db 'DOSMGRTB: this kernel has no table for it', 0
kmd_end:
