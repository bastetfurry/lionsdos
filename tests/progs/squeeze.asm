; SPDX-License-Identifier: GPL-3.0-only
; Runs A:\COMMAND.COM /C ECHO with less and less memory: for each size it
; leaves a block of that many paragraphs free, starts COMMAND and says the
; size and what EXEC returned. A COMMAND that copies itself over itself in
; a small block does not come back.
        cpu     8086
        org     0x100

start:  mov     sp, stack_top
        mov     bx, (prog_end - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     word [size], 2400
.size:  mov     bx, 0xFFFF              ; BX = the largest block
        mov     ah, 0x48
        int     0x21
        sub     bx, [size]              ; take all of it but [size]
        jbe     .next
        dec     bx                      ; and the MCB of the rest
        mov     ah, 0x48
        int     0x21
        jc      .next
        mov     [filler], ax
        mov     ax, [size]
        call    putnum
        mov     [save_sp], sp
        mov     [block + 4], cs
        mov     [block + 8], cs
        mov     [block + 12], cs
        push    cs
        pop     es
        mov     bx, block
        mov     dx, comspec
        mov     ax, 0x4B00
        int     0x21
        mov     bx, cs
        mov     ss, bx
        mov     sp, [save_sp]
        mov     ds, bx
        mov     es, bx
        mov     dl, '.'                 ; came back
        jnc     .said
        mov     dl, '!'                 ; could not start
.said:  mov     ah, 2
        int     0x21
        mov     dl, 13
        int     0x21
        mov     dl, 10
        int     0x21
        mov     es, [filler]
        mov     ah, 0x49
        int     0x21
.next:  sub     word [size], 100
        cmp     word [size], 600
        jae     .size
        mov     ax, 0x4C00
        int     0x21

putnum: mov     bx, 10                  ; AX in decimal, then a blank
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.put:   pop     dx
        add     dl, '0'
        mov     ah, 2
        int     0x21
        loop    .put
        mov     dl, ' '
        int     0x21
        ret

comspec: db     'A:\COMMAND.COM', 0
tail:   db      8, ' /C ECHO', 13
block:  dw      0, tail, 0, 0x5C, 0, 0x6C, 0
size:   dw      0
filler: dw      0
save_sp: dw     0
        times   128 db 0
stack_top:
prog_end:
