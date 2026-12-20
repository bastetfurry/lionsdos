; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM on LionsDOS and MS-DOS 5. A file on B: is
; open when the test changes the diskette; then it is written to and closed.
; Each critical error is logged and waits for a key: the test puts the
; right diskette back first.
        cpu     8086
        org     0x100
%include "log.inc"

start:  mov     sp, stack_top
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     dx, new24
        mov     ax, 0x2524
        int     0x21
        mov     dx, f_keep
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        SHOW    'create', cf
        mov     [handle], ax
        call    write
        mov     ah, 0x0D                ; all on the diskette
        int     0x21
        LOG     'CHANGE', 10
        xor     ah, ah
        int     0x16
        call    write
        mov     bx, [handle]
        mov     ah, 0x3E
        int     0x21
        SHOW    'close', cf
        mov     ah, 0x0D
        int     0x21
        mov     dl, 2
        mov     ah, 0x36
        int     0x21
        SHOW    'free on B', bx
        LOG     'END', 10
.halt:  hlt
        jmp     .halt

write:  mov     bx, [handle]
        mov     dx, text
        mov     cx, 3000
        mov     ah, 0x40
        int     0x21
        SHOW    'write', ax, cf
        ret

new24:  push    ax
        mov     ax, di
        SHOW    'CRITICAL', ax
        xor     ah, ah
        int     0x16
        pop     ax
        mov     al, 1                   ; retry
        iret

        log_code
f_keep: db      'B:\KEEP.DAT', 0
handle: dw      0
text:   times   3000 db 'k'
        resb    0
stack_top equ   text + 3000 + 1024
