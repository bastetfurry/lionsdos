; SPDX-License-Identifier: GPL-3.0-only
; PKTTEST.COM: a packet driver at INT 60h to 80h, what it says of itself,
; and an ARP request to QEMU's gateway (10.0.2.2, from 10.0.2.15), whose
; answer it prints. For tests/test_net.py.
;
;   INT 61h NE2000 class 1 type 54 level 2 52:54:00:12:34:56
;   gateway 52:55:0A:00:02:02
;   frames in 1 out 1

        cpu     8086
        org     0x100

        mov     dx, 0x60
.find:  xor     ax, ax
        mov     es, ax
        mov     bx, dx
        shl     bx, 1
        shl     bx, 1
        les     di, [es:bx]
        cmp     word [es:di + 3], 'PK'
        jne     .next
        cmp     word [es:di + 5], 'T '
        jne     .next
        cmp     word [es:di + 7], 'DR'
        jne     .next
        cmp     word [es:di + 9], 'VR'
        je      .found
.next:  inc     dx
        cmp     dx, 0x80
        jbe     .find
        mov     dx, m_none
        jmp     quit
.found: mov     [vec], dl
        mov     [call_int + 1], dl
        mov     dx, m_int
        call    say
        mov     al, [vec]
        call    hex2
        mov     dx, m_h
        call    say
        mov     ax, 0x01FF              ; driver_info
        call    pd
        jc      fail
        push    ax
        push    bx
        push    cx
        push    dx
        push    cs
        pop     es
        mov     di, buf                 ; its name, a copy
.name:  lodsb
        stosb
        or      al, al
        jnz     .name
        push    cs
        pop     ds
        mov     dx, buf
        call    say0
        mov     dx, m_class
        call    say
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        push    ax
        push    dx
        mov     al, ch
        mov     ah, 0
        call    dec
        mov     dx, m_type
        call    say
        pop     ax
        call    dec
        mov     dx, m_level
        call    say
        pop     ax
        mov     ah, 0
        call    dec
        mov     ax, 0x0201              ; access_type, ARP
        mov     bx, -1
        mov     dl, 0
        mov     si, t_arp
        mov     cx, 2
        push    cs
        pop     es
        mov     di, receiver
        call    pd
        jc      fail
        mov     [handle], ax
        xchg    ax, bx
        mov     ah, 6                   ; get_address
        mov     di, request + 6
        mov     cx, 6
        call    pd
        jc      fail
        mov     si, request + 6
        mov     di, request + 22
        movsw
        movsw
        movsw
        mov     al, ' '
        call    putc
        mov     si, request + 6
        call    mac
        mov     dx, m_crlf
        call    say
        mov     ah, 4                   ; send_pkt
        mov     si, request
        mov     cx, request_end - request
        call    pd
        jc      fail
        mov     ah, 0                   ; wait 2 seconds at most
        int     0x1A
        mov     bx, dx
.wait:  cmp     byte [got], 0
        jne     .got
        mov     ah, 0
        int     0x1A
        sub     dx, bx
        cmp     dx, 36
        jb      .wait
        mov     dx, m_noreply
        call    say
        jmp     .stats
.got:   mov     dx, m_gw
        call    say
        mov     si, frame + 22          ; who answers: its address
        call    mac
        mov     dx, m_crlf
        call    say
.stats: mov     ah, 24                  ; get_statistics
        mov     bx, [handle]
        call    pd
        jc      fail
        push    cs
        pop     es
        mov     di, buf
        mov     cx, 28
        rep     movsb
        push    cs
        pop     ds
        mov     dx, m_in
        call    say
        mov     ax, [buf]
        call    dec
        mov     dx, m_out
        call    say
        mov     ax, [buf + 4]
        call    dec
        mov     dx, m_crlf
        call    say
        mov     ah, 3                   ; release_type
        mov     bx, [handle]
        call    pd
        jc      fail
        mov     ax, 0x4C00
        int     0x21

fail:   push    dx
        mov     dx, m_err
        call    say
        pop     ax
        mov     al, ah
        call    dec
        mov     dx, m_crlf
quit:   call    say
        mov     ax, 0x4C01
        int     0x21

; the packet driver (driver_info and get_statistics change DS)
pd:
call_int:
        int     0x60
        ret

; The driver calls this: AX = 0, CX = the length: ES:DI = where; AX = 1:
; it is there
receiver:
        or      ax, ax
        jnz     .there
        push    cs
        pop     es
        mov     di, frame
        cmp     byte [cs:got], 0
        jne     .no
        cmp     cx, FRAME
        jbe     .ret
.no:    xor     di, di
        mov     es, di
.ret:   retf
.there: cmp     word [cs:frame + 20], 0x0200   ; a reply
        jne     .ret
        cmp     word [cs:frame + 28], 0x000A   ; from 10.0.2.2
        jne     .ret
        cmp     word [cs:frame + 30], 0x0202
        jne     .ret
        mov     byte [cs:got], 1
        retf

; the address at SI
mac:    mov     cx, 6
        jmp     short .first
.byte:  mov     al, ':'
        call    putc
.first: lodsb
        call    hex2
        loop    .byte
        ret

hex2:   push    ax
        push    cx
        mov     cl, 4
        shr     al, cl
        call    digit
        pop     cx
        pop     ax
        and     al, 15
digit:  add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 'A' - '9' - 1
putc:   push    ax
        push    dx
        xchg    ax, dx
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

dec:    xor     dx, dx                  ; AX
        mov     cx, 10
        div     cx
        push    dx
        or      ax, ax
        jz      .out
        call    dec
.out:   pop     ax
        jmp     digit

say:    mov     ah, 9
        int     0x21
        ret
say0:   mov     si, dx                  ; ends with 0
.c:     lodsb
        or      al, al
        jz      .r
        call    putc
        jmp     .c
.r:     ret

t_arp:  db      0x08, 0x06
request:
        times 6 db 0xFF                 ; to all
        times 6 db 0                    ; from us
        db      0x08, 0x06              ; ARP
        dw      0x0100, 0x0008          ; Ethernet, IPv4
        db      6, 4
        dw      0x0100                  ; a request
        times 6 db 0                    ; from us
        db      10, 0, 2, 15
        times 6 db 0
        db      10, 0, 2, 2
request_end:

vec:    db      0
got:    db      0
handle: dw      0
m_none: db      'No packet driver', 13, 10, '$'
m_int:  db      'INT $'
m_h:    db      'h $'
m_class:
        db      ' class $'
m_type: db      ' type $'
m_level:
        db      ' level $'
m_gw:   db      'gateway $'
m_noreply:
        db      'no reply', 13, 10, '$'
m_in:   db      'frames in $'
m_out:  db      ' out $'
m_err:  db      'error $'
m_crlf: db      13, 10, '$'

FRAME   equ     1514
buf:    times 64 db 0
frame:
