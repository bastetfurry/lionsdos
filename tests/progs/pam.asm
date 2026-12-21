; SPDX-License-Identifier: GPL-3.0-only
; Test driver for UMB=: makes CC00-DFFF RAM on QEMU's PC (i440FX), whose BIOS
; leaves it read-only, as a memory card above 640 KB would on an XT. The
; chipset's PAM registers, 5Bh-5Dh in the host bridge's PCI space: read and
; write for each 16 KB. Below CC00 is the VGA BIOS. Keeps nothing.
        cpu     386
        org     0

        dw      0xFFFF, 0xFFFF
        dw      0x8000, strategy, interrupt
        db      'PAMRAM$$'
reqptr: dd      0

strategy:
        mov     [cs:reqptr], bx
        mov     [cs:reqptr + 2], es
        retf

interrupt:
        pushad
        push    es
        les     bx, [cs:reqptr]
        mov     word [es:bx + 3], 0x0100
        cmp     byte [es:bx + 2], 0
        jne     .out
        mov     word [es:bx + 14], 0    ; nothing kept
        mov     [es:bx + 16], cs
        mov     al, 0x5B                ; CC000: the upper half of 5Bh
        mov     ah, 0x30
        call    pam
        mov     al, 0x5C
        mov     ah, 0x33
        call    pam
        mov     ax, 0x335D
        call    pam
.out:   pop     es
        popad
        retf

pam:    mov     bx, ax                  ; register AL |= AH
        mov     dx, 0xCF8
        mov     eax, 0x80000000
        mov     al, bl
        and     al, 0xFC
        out     dx, eax
        mov     dl, 0xFC
        and     bl, 3
        add     dl, bl
        in      al, dx
        or      al, bh
        out     dx, al
        ret
