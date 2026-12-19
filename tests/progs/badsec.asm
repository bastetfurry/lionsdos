; SPDX-License-Identifier: GPL-3.0-only
; BADSEC: a test TSR that makes diskette sectors fail to read, for good or
; only for the first few tries (a sector that a reread fixes).
;
;   BADSEC unit cyl head sector times [unit cyl head sector times ...]
;
; unit is the BIOS drive (0 = A:, 1 = B:), sector counts from 1, times is how
; often a read or verify of it fails with a data error (BIOS status 10h)
; before it reads fine; 0 = forever. Up to 8 sectors. Run again to replace
; the list (BADSEC alone: no bad sectors). Each failing call first reads the
; sectors before the bad one, as a controller would, and returns AL = their
; count. Not part of the distribution.

        cpu     8086
        org     0x100
MAXBAD  equ     8
ENT     equ     5                       ; unit, cyl, head, sector, times
start:  jmp     init

sig:    db      'BS'
old13:  dd      0
list:   times   MAXBAD * ENT db 0xFF
lastn   equ     $

new13:  cmp     ah, 2
        je      .rw
        cmp     ah, 4
        je      .rw
.chain: jmp     far [cs:old13]
.rw:    push    si
        push    bx
        mov     si, list
        mov     bh, 0xFF                ; lowest bad sector of the call so far
.next:  cmp     [cs:si], dl
        jne     .skip
        cmp     [cs:si + 1], ch
        jne     .skip
        cmp     [cs:si + 2], dh
        jne     .skip
        mov     bl, [cs:si + 3]
        cmp     bl, cl
        jb      .skip
        push    ax
        add     al, cl
        cmp     bl, al                  ; past the last one asked for?
        pop     ax
        jae     .skip
        cmp     bl, bh
        jae     .skip
        mov     bh, bl
        mov     [cs:hit], si
.skip:  add     si, ENT
        cmp     si, lastn
        jb      .next
        cmp     bh, 0xFF
        jne     .bad
        pop     bx
        pop     si
        jmp     .chain

.bad:   mov     si, [cs:hit]
        cmp     byte [cs:si + 4], 0     ; forever?
        je      .fail
        dec     byte [cs:si + 4]
        jnz     .fail
        mov     byte [cs:si], 0xFF      ; failed often enough: gone
.fail:  sub     bh, cl                  ; good sectors before it
        mov     al, bh
        pop     bx
        pop     si
        or      al, al
        jz      .none
        push    ax
        pushf
        call    far [cs:old13]          ; read those, as the controller would
        pop     ax
.none:  push    ds
        push    ax
        mov     ax, 0x40
        mov     ds, ax
        mov     byte [0x41], 0x10       ; the BIOS's last status
        pop     ax
        pop     ds
        mov     ah, 0x10                ; data error (CRC)
        sti
        stc
        retf    2
hit:    dw      0

resident:

; ---- installation ------------------------------------------------------
init:   cld
        mov     si, 0x81                ; read up to 8 groups of 5 numbers
        mov     di, table
.group: call    number
        jc      .done
        stosb
        mov     cx, ENT - 1
.rest:  call    number
        jc      usage
        stosb
        loop    .rest
        cmp     di, table + MAXBAD * ENT
        jb      .group
        call    number
        jnc     usage
.done:  mov     ax, 0x3513
        int     0x21                    ; ES:BX = INT 13h
        cmp     word [es:sig], 'BS'
        je      .copy
        mov     [old13], bx
        mov     [old13 + 2], es
        push    cs
        pop     es
        call    .put
        mov     dx, new13
        mov     ax, 0x2513
        int     0x21
        mov     es, [0x2C]              ; no environment needed
        mov     ah, 0x49
        int     0x21
        mov     dx, (resident - start + 0x100 + 15) / 16
        mov     ax, 0x3100
        int     0x21
.copy:  call    .put                    ; already resident: new list
        mov     ax, 0x4C00
        int     0x21
.put:   mov     si, table
        mov     di, list
        mov     cx, MAXBAD * ENT
        rep     movsb
        ret

usage:  mov     dx, msg
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21

; Decimal number at SI to AL; carry at the end of the line
number: lodsb
        cmp     al, ' '
        je      number
        cmp     al, 9
        je      number
        cmp     al, 13
        je      .end
        xor     dx, dx
.dig:   sub     al, '0'
        cmp     al, 9
        ja      usage
        mov     ah, dl                  ; DL = DL * 10 + AL
        shl     dl, 1
        shl     dl, 1
        add     dl, ah
        shl     dl, 1
        add     dl, al
        lodsb
        cmp     al, ' '
        je      .got
        cmp     al, 13
        jne     .dig
.got:   dec     si
        mov     al, dl
        clc
        ret
.end:   dec     si
        stc
        ret

msg:    db      'BADSEC unit cyl head sector times [...]', 13, 10, '$'
table:  times   MAXBAD * ENT db 0xFF
