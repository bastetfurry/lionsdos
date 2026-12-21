; SPDX-License-Identifier: GPL-3.0-only
; Takes a block at the top of memory (strategy last fit) and ends without
; freeing it: DOS frees it, but its header stays there, where COMMAND's
; transient part lies. Says "Top" when it got one.
        cpu     8086
        org     0x100

start:  mov     sp, stack_top
        mov     bx, (prog_end - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     ax, 0x5801
        mov     bx, 2
        int     0x21
        mov     bx, 0x40
        mov     ah, 0x48
        int     0x21
        pushf
        mov     ax, 0x5801
        xor     bx, bx
        int     0x21
        popf
        jc      .done
        mov     dx, top
        mov     ah, 9
        int     0x21
.done:  mov     ax, 0x4C00
        int     0x21

top:    db      'Top', 13, 10, '$'
        times   64 db 0
stack_top:
prog_end:
