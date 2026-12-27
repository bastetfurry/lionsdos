; SPDX-License-Identifier: GPL-3.0-only
; IPv4 addresses as text, for TCPIP.KMD and the network tools. The
; includer has putc (AL, keeps all).

; The address a.b.c.d at ES:SI to [DI], 4 bytes; SI behind it, DI too.
; Carry if there is none
getip:  push    bx
        push    cx
        mov     cx, 4
.part:  xor     bx, bx                  ; BL = the number, BH = its digits
.digit: mov     al, [es:si]
        sub     al, '0'
        cmp     al, 9
        ja      .end
        inc     si
        inc     bh
        cmp     bh, 3
        ja      .bad
        xchg    al, bl
        mov     ah, 10
        mul     ah
        add     al, bl
        adc     ah, 0
        jnz     .bad
        mov     bl, al
        jmp     .digit
.end:   or      bh, bh
        jz      .bad
        mov     [di], bl
        inc     di
        dec     cx
        jz      .done
        cmp     byte [es:si], '.'
        jne     .bad
        inc     si
        jmp     .part
.done:  clc
        jmp     short .ret
.bad:   stc
.ret:   pop     cx
        pop     bx
        ret

; The address at DS:SI as a.b.c.d
putip:  push    ax
        push    cx
        push    si
        mov     cx, 4
        jmp     short .first
.dot:   mov     al, '.'
        call    putc
.first: lodsb
        call    putbyte
        loop    .dot
        pop     si
        pop     cx
        pop     ax
        ret

; AL in decimal
putbyte:
        push    ax
        aam                             ; AH = AL / 10, AL = the units
        push    ax
        mov     al, ah
        aam                             ; AH = hundreds, AL = tens
        or      ah, ah
        jz      .tens
        push    ax
        mov     al, ah
        call    .digit
        pop     ax
        jmp     short .put
.tens:  or      al, al
        jz      .units
.put:   call    .digit
.units: pop     ax
        call    .digit
        pop     ax
        ret
.digit: add     al, '0'
        jmp     putc
