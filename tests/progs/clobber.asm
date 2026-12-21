; SPDX-License-Identifier: GPL-3.0-only
; Takes all free memory, fills it with zeros and ends: whatever lay there
; unowned, such as COMMAND's transient part, is gone.
        cpu     8086
        org     0x100

start:  mov     sp, stack_top
        mov     bx, (prog_end - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        mov     ah, 0x48                ; BX = the largest block
        int     0x21
        jc      .done
        mov     dx, bx                  ; paragraphs left to fill
.block: mov     es, ax
        xor     di, di
        mov     cx, 0x800               ; 4 KB at a time
        cmp     dx, 0x100
        jae     .fill
        mov     cx, dx
        shl     cx, 1
        shl     cx, 1
        shl     cx, 1
.fill:  xor     ax, ax
        rep     stosw
        mov     ax, es
        add     ax, 0x100
        sub     dx, 0x100
        ja      .block
.done:  mov     ax, 0x4C00
        int     0x21

        times   64 db 0
stack_top:
prog_end:
