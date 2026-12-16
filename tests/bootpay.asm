; SPDX-License-Identifier: GPL-3.0-only
; Stand-in LIONSDOS.SYS for the boot tests: 90 KB, every sector after the
; first is filled with its own number. Reports if all arrived in order.
        cpu     8086
        org     0
SECTORS equ     180
        mov     bl, dl
        mov     ax, cs
        mov     ss, ax
        mov     sp, 512
        cld
        mov     dx, 1
.sector:
        mov     ax, cs
        mov     cl, 5
        mov     di, dx
        shl     di, cl
        add     ax, di
        mov     es, ax
        xor     di, di
        mov     ax, dx
        mov     cx, 256
        repe    scasw
        jne     .bad
        inc     dx
        cmp     dx, SECTORS
        jb      .sector
        mov     si, msg_ok
        cmp     bl, 0x80
        jne     .print
        mov     si, msg_okhd
        jmp     short .print
.bad:   mov     si, msg_bad
.print: cs lodsb
        or      al, al
        jz      .idle
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        jmp     .print
.idle:  hlt
        jmp     .idle
msg_ok:         db 'PAYLOAD OK FD', 0
msg_okhd:       db 'PAYLOAD OK HD', 0
msg_bad:        db 'PAYLOAD BAD', 0
        times 512 - ($ - $$) db 0
%assign n 1
%rep SECTORS - 1
        times 256 dw n
%assign n n + 1
%endrep
