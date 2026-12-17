; SPDX-License-Identifier: GPL-3.0-only
; What CONFIG.SYS has done. Runs as the shell and from INSTALL=.
        cpu     8086
        org     0x100
        %include "log.inc"
start:  jmp     main
main:   mov     bx, 0x1000
        mov     ah, 0x4A
        int     0x21
        cld
        LOG     'program tail='
        mov     si, 0x81
        mov     cl, [0x80]
        mov     ch, 0
        jcxz    .notail
.tail:  lodsb
        out     0xE9, al
        loop    .tail
.notail:
        LOG     '|'
        call    log_nl
        mov     di, 0x80
        mov     al, [di]
        cmp     al, 3
        jb      .shell
        cmp     byte [di + 2], '1'      ; "INSTALL=... 1st"
        jne     .shell
        mov     ax, 0x4C00
        int     0x21
.shell:
        mov     ah, 0x19
        int     0x21
        mov     dl, al
        mov     ah, 0x0E
        int     0x21
        mov     ah, 0
        SHOW    'lastdrive', ax
        mov     ax, 0x3300
        int     0x21
        mov     dh, 0
        SHOW    'break', dx
        mov     ah, 0x52
        int     0x21
        mov     ax, [es:bx + 0x3F]
        SHOW    'buffers', ax
        les     bx, [es:bx + 4]         ; file table
        xor     dx, dx
.sft:   add     dx, [es:bx + 4]
        les     bx, [es:bx]
        cmp     bx, 0xFFFF
        jne     .sft
        SHOW    'files', dx

        mov     bx, 60                  ; how many can be open?
        mov     ah, 0x67
        int     0x21
        SHOW    'handles', cf
        xor     cx, cx
.open:  push    cx
        mov     dx, n_self
        xor     cx, cx
        mov     ax, 0x3D00
        int     0x21
        pop     cx
        jc      .opened
        inc     cx
        mov     [last], ax
        jmp     .open
.opened:
        SHOW    'opened', cx, ax
        mov     bx, [last]              ; the last one works
        mov     cx, 2
        mov     dx, buffer
        mov     ah, 0x3F
        int     0x21
        mov     dx, [buffer]
        SHOW    'read', cf, ax, dx
        mov     bx, [last]
.close: mov     ah, 0x3E
        int     0x21
        dec     bx
        cmp     bx, 5
        jae     .close

        ; the character device
        mov     dx, n_test
        mov     ax, 0x3D02
        int     0x21
        SHOW    'open device', cf
        jc      .nodevice
        mov     bx, ax
        mov     ax, 0x4400
        int     0x21
        SHOW    'info', cf, ax, dx
        mov     cx, 5
        mov     dx, t_hello
        mov     ah, 0x40
        int     0x21
        SHOW    'write', cf, ax
        mov     cx, 3
        mov     dx, buffer
        mov     ah, 0x3F
        int     0x21
        mov     cx, [buffer]
        SHOW    'read', cf, ax, cx
        mov     dl, 0xE0                ; raw mode
        mov     dh, 0
        mov     ax, 0x4401
        int     0x21
        mov     cx, 5
        mov     dx, t_hello
        mov     ah, 0x40
        int     0x21
        SHOW    'write raw', cf, ax
        mov     cx, 4
        mov     dx, buffer
        mov     ax, 0x4402
        int     0x21
        SHOW    'ioctl read', cf, ax
        mov     cx, 4
        mov     dx, t_hello
        mov     ax, 0x4403
        int     0x21
        SHOW    'ioctl write', cf, ax
        mov     cx, 0x0345
        mov     dx, buffer
        mov     ax, 0x440C
        int     0x21
        SHOW    'generic', cf
        mov     ax, 0x4407
        int     0x21
        mov     ah, 0
        SHOW    'ready', cf, ax
        mov     ah, 0x45
        int     0x21
        push    ax
        mov     ah, 0x3E
        int     0x21
        pop     bx
        LOG     'closing the copy', 10
        mov     ah, 0x3E
        int     0x21
.nodevice:
        ; the disks
        mov     byte [n_disk], 'C'
        call    disk
        mov     byte [n_disk], 'D'
        call    disk
        mov     byte [n_disk], 'E'
        call    disk

        ; ANSI.SYS, if it is there: home, text, cursor position
        mov     dx, t_ansi
        mov     cx, t_ansilen
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        mov     ah, 3
        mov     bh, 0
        int     0x10
        SHOW    'cursor', dx
        mov     ah, 8
        int     0x10
        SHOW    'colour', ax
        mov     dx, t_ansi2
        mov     ah, 9
        int     0x21
        mov     ah, 3
        mov     bh, 0
        int     0x10
        SHOW    'cursor', dx
        mov     dx, t_report            ; the answer comes as key presses
        mov     ah, 9
        int     0x21
        mov     ah, 8
        int     0x21
        cmp     al, 27
        jne     .noansi
        LOG     'report '
.report:
        mov     ah, 8
        int     0x21
        cmp     al, 13
        je      .reported
        out     0xE9, al
        jmp     .report
.reported:
        call    log_nl
        mov     bx, 1
        mov     cx, 0x037F              ; screen size from the driver
        mov     dx, mode
        mov     ax, 0x440C
        int     0x21
        mov     dx, [mode + 14]
        mov     cx, [mode + 16]
        SHOW    'screen', cf, cx, dx
        jmp     .end
.noansi:
        LOG     'no ansi', 10
.end:   LOG     'END', 10
        jmp     $

disk:   LOG     'disk '
        mov     al, [n_disk]
        out     0xE9, al
        call    log_nl
        mov     dx, n_disk
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        SHOW    'create', cf, ax
        jc      .ret
        mov     bx, ax
        mov     cx, 3000
        mov     dx, 0x100
        mov     ah, 0x40
        int     0x21
        SHOW    'write', cf, ax
        mov     ah, 0x3E
        int     0x21
        mov     ah, 0x0D                ; buffers to the disk
        int     0x21
        mov     dx, n_disk
        mov     ax, 0x3D00
        int     0x21
        mov     bx, ax
        mov     cx, 4000
        mov     dx, buffer
        mov     ah, 0x3F
        int     0x21
        SHOW    'read', cf, ax
        mov     ah, 0x3E
        int     0x21
        push    cs
        pop     es
        mov     si, 0x100 + code_same
        mov     di, buffer + code_same
        mov     cx, 800
        repe    cmpsb
        mov     cx, 0
        je      .same
        inc     cx
.same:  SHOW    'different', cx
        mov     dl, [n_disk]
        sub     dl, 'A' - 1
        mov     ah, 0x36
        int     0x21
        SHOW    'free', ax, bx, cx, dx
        mov     bl, [n_disk]
        sub     bl, 'A' - 1
        mov     ax, 0x4408
        int     0x21
        SHOW    'removable', cf, ax
.ret:   ret
code_same equ   0                       ; nothing there changes while we run
        log_code
last:   dw      0
n_self: db      '\CONFIG.SYS', 0
n_test: db      'TEST$', 0
n_disk: db      'C:\FILE.BIN', 0
t_hello: db     'hello'
t_ansi: db      27, '[2J', 27, '[5;10H', 27, '[1;33;44mX'
t_ansilen equ   $ - t_ansi
t_ansi2: db     27, '[3A', 27, '[0m$'
t_report: db    27, '[6n$'
mode:   db      0, 0
        dw      14, 0
        times   14 db 0
        align   2, db 0
buffer:
