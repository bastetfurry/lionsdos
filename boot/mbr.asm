; SPDX-License-Identifier: GPL-3.0-only
; LionsDOS master boot record: starts the active partition. 8086 code.
        cpu     8086
        org     0x0600
start:
        cli
        cld
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        mov     si, sp                  ; move out of the way
        mov     di, 0x0600
        mov     cx, 256
        rep     movsw
        jmp     0:main
main:
        mov     si, table
        mov     cl, 4
.scan:  test    byte [si], 0x80
        jnz     .boot
        add     si, 16
        loop    .scan
        mov     si, msg_none
        jmp     short fail
.boot:  mov     di, 4
.retry: mov     dh, [si + 1]            ; DL is still the BIOS drive
        mov     cx, [si + 2]
        mov     bx, 0x7C00
        mov     ax, 0x0201
        int     0x13
        jnc     .loaded
        xor     ax, ax
        int     0x13
        dec     di
        jnz     .retry
        mov     si, msg_disk
        jmp     short fail
.loaded:
        cmp     word [0x7DFE], 0xAA55   ; DS:SI stays on the entry for the
        jne     .none                   ; boot sector, as MS-DOS's MBR does
        jmp     0:0x7C00
.none:  mov     si, msg_none
fail:   lodsb
        or      al, al
        jz      .wait
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        jmp     fail
.wait:  xor     ax, ax
        int     0x16
        int     0x19
msg_none:       db 'No bootable partition', 0
msg_disk:       db 'Disk error', 0
        times 446 - ($ - $$) db 0
table:  times 64 db 0
        dw      0xAA55
