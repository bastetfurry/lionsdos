; SPDX-License-Identifier: GPL-3.0-only
; TCP for TCPIP.KMD (tcpip.asm), RFC 793 as far as a DOS program needs it.
;
; Each connection has a ring for what comes in and one for what goes out,
; 2 KB each: the window is what is free of the first. Segments are taken in
; order only; one that comes too early is dropped, and our ACK tells the
; other side what we still want. What we sent stays in the ring until the
; other side acknowledges it; when it does not in time (RTO, 1 s at first,
; doubled each time up to 60 s, six times), it is sent again from the first
; byte not acknowledged. When the other side's window is 0 the retry sends
; one byte, to ask. FIN when the program closes and all is sent.
;
; All of it runs in the program's call (poll): tcpin with the segments the
; queue holds, then tcpout with what each connection has to send.

NTCPMAX equ     2                       ; connections, at most (TCP=)
TXSIZE  equ     2048                    ; the rings: powers of 2, the same
RXSIZE  equ     TXSIZE
MSS     equ     1460                    ; ours
RTO0    equ     18                      ; ticks
RTOMAX  equ     1092
TRIES   equ     6

TF_ACKNOW       equ     1               ; flags: an ACK is due
TF_CLOSE        equ     2               ; the program sends no more
TF_FINSENT      equ     4
TF_FINACK       equ     8               ; the other side has our FIN
TF_SYNSENT      equ     16
TF_EOF          equ     32              ; we have the other side's FIN

FIN     equ     1                       ; in a segment
SYN     equ     2
RST     equ     4
PSH     equ     8
ACK     equ     16

struc T
.state:         resb 1
.flags:         resb 1
.used:          resb 1                  ; a program has it
.err:           resb 1                  ; why it closed (TE_)
.lport:         resw 1                  ; network order
.rport:         resw 1
.rip:           resb 4
.una:           resd 1                  ; the first not acknowledged
.rcv:           resd 1                  ; what we want next
.sent:          resw 1                  ; of the ring, from una: sent
.max:           resw 1                  ; and ever sent
.wnd:           resw 1                  ; the other side's window
.mss:           resw 1                  ; and its largest segment
.rto:           resw 1
.timer:         resw 1                  ; ticks: since when it waits
.tries:         resb 1
                resb 1
.txtail:        resw 1                  ; where una's byte is
.txcount:       resw 1
.rxhead:        resw 1
.rxtail:        resw 1
.rxcount:       resw 1
.tx:            resb TXSIZE
.rx:            resb RXSIZE
endstruc

%macro TCPBSS 0                         ; its variables, in the BSS
sg_ip:          resb 4                  ; the segment at hand
sg_sport:       resw 1
sg_dport:       resw 1
sg_seq:         resd 1
sg_ack:         resd 1
sg_win:         resw 1
sg_data:        resw 1
sg_dlen:        resw 1
sg_mss:         resw 1
sg_flags:       resb 1
                resb 1
tseq:           resd 1                  ; the segment going out
tlen:           resw 1
tflg:           resb 1
                resb 1
elapsed:        resw 1
tw0:            resw 1
%endmacro

; ---- the interface ----------------------------------------------------------

f_topen:
        mov     dx, bx
        call    tslot
        jc      .ret
        push    es
        push    cs
        pop     es
        lea     di, [bx + T.rip]
        mov     ds, [cs:cds]
        movsw
        movsw
        lodsw
        push    cs
        pop     ds
        pop     es
        xchg    al, ah
        mov     [bx + T.rport], ax
        xchg    ax, dx
        call    tport
        call    tnew
        mov     byte [bx + T.state], S_SYNSENT
        call    tout
        mov     ax, bx
        clc
.ret:   ret

f_tlisten:
        mov     ax, TE_HANDLE
        or      bx, bx
        jz      .bad
        mov     dx, bx
        call    tslot
        jc      .ret
        xchg    ax, dx
        call    tport
        call    tnew
        mov     byte [bx + T.state], S_LISTEN
        mov     ax, bx
        clc
        ret
.bad:   stc
.ret:   ret

f_tsend:
        call    tcheck
        jc      .ret
        mov     al, [bx + T.state]
        cmp     al, S_SYNSENT
        jb      .not
        cmp     al, S_ESTAB
        jbe     .ok
        cmp     al, S_CLOSEWAIT
        je      .ok
.not:   jmp     tnot
.ok:    test    byte [bx + T.flags], TF_CLOSE
        jnz     .not
        mov     ax, TXSIZE
        sub     ax, [bx + T.txcount]
        cmp     cx, ax
        jbe     .fits
        mov     cx, ax
.fits:  push    cx
        mov     di, [bx + T.txtail]
        add     di, [bx + T.txcount]
        and     di, TXSIZE - 1
        lea     bp, [bx + T.tx]
        push    es
        push    cs
        pop     es
        mov     ds, [cs:cds]
        call    ringin
        push    cs
        pop     ds
        pop     es
        pop     cx
        add     [bx + T.txcount], cx
        push    cx
        call    tout
        pop     cx
        clc
.ret:   ret

f_trecv:
        call    tcheck
        jc      .ret
        mov     ax, [bx + T.rxcount]
        or      ax, ax
        jnz     .data
        test    byte [bx + T.flags], TF_EOF
        jz      .none
        mov     ax, TE_CLOSED
        stc
        ret
.none:  cmp     byte [bx + T.state], S_CLOSED
        je      tnot
        xor     cx, cx
        ret
.data:  cmp     cx, ax
        jbe     .fits
        mov     cx, ax
.fits:  push    cx
        push    di
        mov     si, [bx + T.rxtail]
        lea     bp, [bx + T.rx]
        call    ringout
        mov     [bx + T.rxtail], si
        pop     di
        pop     cx
        mov     ax, [bx + T.rxcount]
        sub     [bx + T.rxcount], cx
        cmp     ax, RXSIZE / 2          ; the window was small: it is larger
        jbe     .ok                     ; now, say so
        or      byte [bx + T.flags], TF_ACKNOW
        push    cx
        call    tout
        pop     cx
.ok:    clc
.ret:   ret

f_tstatus:
        call    tcheck
        jc      .ret
        mov     al, [bx + T.state]
        mov     ah, [bx + T.err]
        mov     cx, [bx + T.rxcount]
        mov     dx, TXSIZE
        sub     dx, [bx + T.txcount]
        clc
.ret:   ret

f_tclose:
        call    tcheck
        jc      .ret
        call    tshut
        call    tout
        clc
.ret:   ret

f_tfree:
        call    tcheck
        jc      .ret
        call    tshut
        call    ticks
        mov     [tw0], ax
.wait:  mov     al, [bx + T.state]
        cmp     al, S_CLOSED
        je      .done
        cmp     al, S_FINWAIT2
        je      .done
        cmp     al, S_TIMEWAIT
        je      .done
        call    poll
        call    ticks
        sub     ax, [tw0]
        cmp     ax, 91
        jb      .wait
.done:  mov     byte [bx + T.used], 0
        clc
.ret:   ret

f_tabort:
        call    tcheck
        jc      .ret
        mov     al, [bx + T.state]
        cmp     al, S_SYNRCVD
        jb      .gone
        cmp     al, S_TIMEWAIT
        je      .gone
        call    tnext
        mov     cl, RST | ACK
        xor     si, si
        push    es
        push    cs
        pop     es
        call    tseg
        pop     es
.gone:  mov     byte [bx + T.state], S_CLOSED
        mov     byte [bx + T.used], 0
        clc
.ret:   ret

; We send no more: FIN when all is out; not yet connected: closed
tshut:  or      byte [bx + T.flags], TF_CLOSE
        cmp     byte [bx + T.state], S_SYNSENT
        ja      .ret
        mov     byte [bx + T.state], S_CLOSED
.ret:   ret

; Carry and AX = why BX can take no data
tnot:   mov     al, [bx + T.err]
        mov     ah, 0
        or      al, al
        jnz     .err
        mov     al, TE_NOTCONN
.err:   stc
        ret

; BX one of the connections, and the program's? Else carry
tcheck: push    cx
        mov     ax, tcps
        mov     cx, [ntcp]
        jcxz    .bad
.next:  cmp     bx, ax
        je      .found
        add     ax, T_size
        loop    .next
        jmp     short .bad
.found: cmp     byte [bx + T.used], 0
        je      .bad
        pop     cx
        clc
        ret
.bad:   pop     cx
        mov     ax, TE_HANDLE
        stc
        ret

; BX = a connection free for a program, or carry
tslot:  push    cx
        mov     bx, tcps
        mov     cx, [ntcp]
        jcxz    .none
.next:  cmp     byte [bx + T.used], 0
        jne     .other
        mov     al, [bx + T.state]
        cmp     al, S_CLOSED            ; or what only waits for the end
        je      .found
        cmp     al, S_FINWAIT2
        je      .found
        cmp     al, S_TIMEWAIT
        je      .found
.other: add     bx, T_size
        loop    .next
.none:  pop     cx
        mov     ax, TE_NOSOCK
        stc
        ret
.found: pop     cx
        mov     byte [bx + T.used], 1
        clc
        ret

; Our port AX (0: one of ours) to BX
tport:  or      ax, ax
        jnz     .port
        mov     ax, [nextport]
        inc     ax
        or      ah, 0xC0
        mov     [nextport], ax
.port:  xchg    al, ah
        mov     [bx + T.lport], ax
        ret

; BX fresh: our first sequence number from the clock, empty rings
tnew:   call    stamp
        mov     [bx + T.una], ax
        mov     [bx + T.una + 2], dx
        xor     ax, ax
        mov     [bx + T.flags], al
        mov     [bx + T.err], al
        mov     [bx + T.tries], al
        mov     [bx + T.sent], ax
        mov     [bx + T.max], ax
        mov     [bx + T.wnd], ax
        mov     [bx + T.txtail], ax
        mov     [bx + T.txcount], ax
        mov     [bx + T.rxhead], ax
        mov     [bx + T.rxtail], ax
        mov     [bx + T.rxcount], ax
        mov     word [bx + T.mss], 536
        mov     word [bx + T.rto], RTO0
        ret

; BX is closed, AX says why
tfail:  mov     [bx + T.err], al
        mov     byte [bx + T.state], S_CLOSED
        ret

; CX bytes from DS:SI into the ring at BP (ES), from its offset DI; DI =
; the offset behind them
ringin: mov     ax, TXSIZE
        sub     ax, di
        cmp     cx, ax
        jbe     .last
        sub     cx, ax
        xchg    ax, cx
        add     di, bp
        rep     movsb
        xchg    ax, cx
        xor     di, di
.last:  add     di, bp
        rep     movsb
        sub     di, bp
        and     di, TXSIZE - 1
        ret

; CX bytes out of the ring at BP (DS), from its offset SI, to ES:DI; SI =
; the offset behind them
ringout:
        mov     ax, TXSIZE
        sub     ax, si
        cmp     cx, ax
        jbe     .last
        sub     cx, ax
        xchg    ax, cx
        add     si, bp
        rep     movsb
        xchg    ax, cx
        xor     si, si
.last:  add     si, bp
        rep     movsb
        sub     si, bp
        and     si, TXSIZE - 1
        ret

; Start-up is done: AX = what TCPIP.KMD keeps. The connections, which lie
; over the start-up code, are cleared, and back to the loader
finish: push    ax
        push    cs
        pop     es
        mov     di, tcps
        mov     cx, ax
        sub     cx, di
        xor     al, al
        rep     stosb
        pop     ax
        clc
        retf

; ---- coming in --------------------------------------------------------------

; The segment in the frame at SI (in the queue) to its connection
tcpin:  mov     ax, [si + 16]
        xchg    al, ah
        sub     ax, 20
        jb      .ret
        mov     cx, ax                  ; TCP's length
        cmp     cx, 20
        jb      .ret
        mov     bx, [si + 26]           ; the checksum, with the addresses
        add     bx, [si + 28]
        adc     bx, [si + 30]
        adc     bx, [si + 32]
        adc     bx, 0x0600
        mov     dx, cx
        xchg    dl, dh
        adc     bx, dx
        adc     bx, 0
        push    si
        push    cx
        add     si, 34
        call    csumadd
        pop     cx
        pop     si
        or      ax, ax
        jnz     .ret
        mov     ax, [si + 26]
        mov     [sg_ip], ax
        mov     ax, [si + 28]
        mov     [sg_ip + 2], ax
        add     si, 34
        mov     ax, [si]
        mov     [sg_sport], ax
        mov     ax, [si + 2]
        mov     [sg_dport], ax
        mov     ax, [si + 4]
        xchg    al, ah
        mov     [sg_seq + 2], ax
        mov     ax, [si + 6]
        xchg    al, ah
        mov     [sg_seq], ax
        mov     ax, [si + 8]
        xchg    al, ah
        mov     [sg_ack + 2], ax
        mov     ax, [si + 10]
        xchg    al, ah
        mov     [sg_ack], ax
        mov     ax, [si + 14]
        xchg    al, ah
        mov     [sg_win], ax
        mov     al, [si + 13]
        mov     [sg_flags], al
        mov     al, [si + 12]
        and     ax, 0xF0
        shr     al, 1
        shr     al, 1                   ; the header's length
        cmp     ax, 20
        jb      .ret
        cmp     ax, cx
        ja      .ret
        sub     cx, ax
        mov     [sg_dlen], cx
        mov     dx, si
        add     dx, ax
        mov     [sg_data], dx
        mov     word [sg_mss], 536
        lea     di, [si + 20]           ; the options: MSS
.opt:   cmp     di, dx
        jae     .find
        mov     al, [di]
        cmp     al, 0
        je      .find
        inc     di
        cmp     al, 1
        je      .opt
        cmp     al, 2
        jne     .skip
        cmp     byte [di], 4
        jne     .skip
        mov     ax, [di + 1]
        xchg    al, ah
        mov     [sg_mss], ax
.skip:  mov     al, [di]
        mov     ah, 0
        cmp     al, 2
        jb      .find
        dec     ax
        add     di, ax
        jmp     .opt
.find:  xor     di, di                  ; the connection; else one listening
        mov     bx, tcps
        mov     cx, [ntcp]
        jcxz    .ret
.conn:  cmp     byte [bx + T.state], S_CLOSED
        je      .next
        mov     ax, [sg_dport]
        cmp     ax, [bx + T.lport]
        jne     .next
        cmp     byte [bx + T.state], S_LISTEN
        jne     .exact
        mov     di, bx
        jmp     short .next
.exact: mov     ax, [sg_sport]
        cmp     ax, [bx + T.rport]
        jne     .next
        mov     ax, [sg_ip]
        cmp     ax, [bx + T.rip]
        jne     .next
        mov     ax, [sg_ip + 2]
        cmp     ax, [bx + T.rip + 2]
        je      .found
.next:  add     bx, T_size
        loop    .conn
        mov     bx, di
        or      bx, bx
        jz      .ret                    ; nobody's: dropped
.found: mov     al, [sg_flags]
        mov     ah, [bx + T.state]
        cmp     ah, S_LISTEN
        je      tinlisten
        cmp     ah, S_SYNSENT
        je      tinsyn
        test    al, RST
        jz      .norst
        mov     ax, TE_RESET
        jmp     tfail
.norst: test    al, SYN
        jnz     .again
        test    al, ACK
        jz      .ret
        call    tack
        jmp     tdata
.again: cmp     ah, S_SYNRCVD           ; our SYN got lost: again
        jne     .ack
        and     byte [bx + T.flags], ~TF_SYNSENT
        ret
.ack:   or      byte [bx + T.flags], TF_ACKNOW
.ret:   ret

; A SYN for a connection that listens: it becomes the connection
tinlisten:
        test    al, RST | ACK
        jnz     .ret
        test    al, SYN
        jz      .ret
        mov     ax, [sg_ip]
        mov     [bx + T.rip], ax
        mov     ax, [sg_ip + 2]
        mov     [bx + T.rip + 2], ax
        mov     ax, [sg_sport]
        mov     [bx + T.rport], ax
        call    tnew
        call    tsyn
        mov     byte [bx + T.state], S_SYNRCVD
.ret:   ret

; The SYN at hand: what we want next, the other side's segment and window
tsyn:   mov     ax, [sg_seq]
        mov     dx, [sg_seq + 2]
        add     ax, 1
        adc     dx, 0
        mov     [bx + T.rcv], ax
        mov     [bx + T.rcv + 2], dx
        mov     ax, [sg_mss]
        cmp     ax, MSS
        jbe     .mss
        mov     ax, MSS
.mss:   mov     [bx + T.mss], ax
        mov     ax, [sg_win]
        mov     [bx + T.wnd], ax
        ret

; The answer to our SYN
tinsyn: mov     cx, [bx + T.una]
        mov     dx, [bx + T.una + 2]
        add     cx, 1
        adc     dx, 0
        test    al, ACK
        jz      .noack
        cmp     cx, [sg_ack]            ; for our SYN?
        jne     .ret
        cmp     dx, [sg_ack + 2]
        jne     .ret
        test    al, RST
        jz      .syn
        mov     ax, TE_RESET            ; refused
        jmp     tfail
.noack: test    al, RST
        jnz     .ret
.syn:   test    al, SYN
        jz      .ret
        test    al, ACK
        jz      .ret                    ; (both at once: not for us)
        mov     [bx + T.una], cx
        mov     [bx + T.una + 2], dx
        call    tsyn
        mov     byte [bx + T.state], S_ESTAB
        mov     byte [bx + T.tries], 0
        mov     word [bx + T.rto], RTO0
        or      byte [bx + T.flags], TF_ACKNOW
.ret:   ret

; The ACK at hand: what the other side has, and its window
tack:   mov     ax, [sg_ack]
        mov     dx, [sg_ack + 2]
        sub     ax, [bx + T.una]
        sbb     dx, [bx + T.una + 2]
        jnz     .ret                    ; old, or nothing we sent
        mov     cx, [bx + T.max]
        test    byte [bx + T.flags], TF_FINSENT
        jz      .syn
        inc     cx
.syn:   cmp     byte [bx + T.state], S_SYNRCVD
        jne     .most
        inc     cx
.most:  cmp     ax, cx
        ja      .ret
        mov     cx, [sg_win]
        mov     [bx + T.wnd], cx
        or      ax, ax
        jz      .ret
        add     [bx + T.una], ax
        adc     word [bx + T.una + 2], 0
        cmp     byte [bx + T.state], S_SYNRCVD
        jne     .ring
        mov     byte [bx + T.state], S_ESTAB
        dec     ax
.ring:  mov     cx, [bx + T.txcount]
        cmp     ax, cx
        jbe     .some
        or      byte [bx + T.flags], TF_FINACK
        mov     ax, cx
.some:  sub     [bx + T.txcount], ax
        mov     cx, [bx + T.txtail]
        add     cx, ax
        and     cx, TXSIZE - 1
        mov     [bx + T.txtail], cx
        sub     [bx + T.max], ax
        mov     cx, [bx + T.sent]
        sub     cx, ax
        jae     .sent
        xor     cx, cx
.sent:  mov     [bx + T.sent], cx
        call    ticks                   ; it goes on: wait anew
        mov     [bx + T.timer], ax
        mov     byte [bx + T.tries], 0
        mov     word [bx + T.rto], RTO0
        test    byte [bx + T.flags], TF_FINACK
        jz      .ret
        mov     al, [bx + T.state]
        mov     ah, S_FINWAIT2
        cmp     al, S_FINWAIT1
        je      .state
        mov     ah, S_TIMEWAIT
        cmp     al, S_CLOSING
        je      .state
        mov     ah, S_CLOSED
        cmp     al, S_LASTACK
        jne     .ret
.state: mov     [bx + T.state], ah
.ret:   ret

; The data and the FIN at hand
tdata:  mov     al, [bx + T.state]
        cmp     al, S_ESTAB
        je      .ok
        cmp     al, S_FINWAIT1
        je      .ok
        cmp     al, S_FINWAIT2
        je      .ok
        jmp     .tell
.ok:    mov     ax, [sg_seq]
        mov     dx, [sg_seq + 2]
        sub     ax, [bx + T.rcv]
        sbb     dx, [bx + T.rcv + 2]
        or      ax, dx
        jnz     .tell                   ; not what comes next
        mov     cx, [sg_dlen]
        jcxz    .fin
        mov     ax, RXSIZE
        sub     ax, [bx + T.rxcount]
        cmp     cx, ax
        jbe     .fits
        mov     cx, ax
.fits:  jcxz    .ack
        push    cx
        mov     si, [sg_data]
        mov     di, [bx + T.rxhead]
        lea     bp, [bx + T.rx]
        call    ringin
        mov     [bx + T.rxhead], di
        pop     cx
        add     [bx + T.rxcount], cx
        add     [bx + T.rcv], cx
        adc     word [bx + T.rcv + 2], 0
        or      byte [bx + T.flags], TF_ACKNOW
        cmp     cx, [sg_dlen]
        jne     .ret                    ; not all of it: not its FIN
.fin:   test    byte [sg_flags], FIN
        jz      .ret
        add     word [bx + T.rcv], 1
        adc     word [bx + T.rcv + 2], 0
        or      byte [bx + T.flags], TF_ACKNOW | TF_EOF
        mov     al, [bx + T.state]
        mov     ah, S_CLOSEWAIT
        cmp     al, S_ESTAB
        je      .state
        mov     ah, S_TIMEWAIT
        cmp     al, S_FINWAIT2
        je      .wait
        test    byte [bx + T.flags], TF_FINACK
        jnz     .wait
        mov     ah, S_CLOSING
        jmp     short .state
.wait:  push    ax
        call    ticks
        mov     [bx + T.timer], ax
        pop     ax
.state: mov     [bx + T.state], ah
.ret:   ret
.tell:  cmp     word [sg_dlen], 0       ; data or FIN we cannot take: say
        jne     .ack                    ; what we want
        test    byte [sg_flags], FIN
        jz      .ret
.ack:   or      byte [bx + T.flags], TF_ACKNOW
        ret

; ---- going out --------------------------------------------------------------

tcpout: mov     cx, [ntcp]
        jcxz    .ret
        mov     bx, tcps
.conn:  push    cx
        push    bx
        call    tout
        pop     bx
        pop     cx
        add     bx, T_size
        loop    .conn
.ret:   ret

; What connection BX has to send
tout:   push    es
        push    cs
        pop     es
        call    tout1
        pop     es
        ret
tout1:  mov     al, [bx + T.state]
        cmp     al, S_LISTEN
        jbe     .ret
        call    ticks
        sub     ax, [bx + T.timer]
        mov     [elapsed], ax
        mov     al, [bx + T.state]
        cmp     al, S_TIMEWAIT
        jne     .fw2
        cmp     word [elapsed], 36
        jb      .ack                    ; (the FIN's ACK, if it is due)
.close: mov     byte [bx + T.state], S_CLOSED
.ret:   ret
.ack:   jmp     .acks
.fw2:   cmp     al, S_FINWAIT2          ; nobody waits for its end: 10 s
        jne     .syn
        cmp     byte [bx + T.used], 0
        jne     .acks
        cmp     word [elapsed], 182
        jae     .close
        jmp     .acks
.syn:   cmp     al, S_SYNRCVD
        ja      .data
        test    byte [bx + T.flags], TF_SYNSENT
        jz      .sendsyn
        call    due
        jc      .ret
.sendsyn:
        or      byte [bx + T.flags], TF_SYNSENT
        call    ticks
        mov     [bx + T.timer], ax
        mov     ax, [bx + T.una]
        mov     dx, [bx + T.una + 2]
        mov     cl, SYN
        cmp     byte [bx + T.state], S_SYNRCVD
        jne     .first
        mov     cl, SYN | ACK
.first: xor     si, si
        jmp     tseg
.data:  call    waiting
        jz      .send
        call    due
        jc      .send
        mov     word [bx + T.sent], 0   ; all again, from una
        and     byte [bx + T.flags], ~TF_FINSENT
        cmp     word [bx + T.wnd], 0
        jne     .again
        inc     word [bx + T.wnd]       ; to ask for a window
.again: call    ticks
        mov     [bx + T.timer], ax
.send:  cmp     byte [bx + T.state], S_CLOSED
        je      .ret                    ; (it gave up)
        mov     cx, [bx + T.txcount]
        sub     cx, [bx + T.sent]
        jz      .fin
        mov     ax, [bx + T.wnd]
        sub     ax, [bx + T.sent]
        jbe     .fin
        cmp     cx, ax
        jbe     .wnd
        mov     cx, ax
.wnd:   cmp     cx, [bx + T.mss]
        jbe     .mss
        mov     cx, [bx + T.mss]
.mss:   call    waiting                 ; the first that waits: the timer
        jnz     .timed
        push    cx
        call    ticks
        mov     [bx + T.timer], ax
        pop     cx
.timed: push    cx
        mov     si, [bx + T.txtail]
        add     si, [bx + T.sent]
        and     si, TXSIZE - 1
        lea     bp, [bx + T.tx]
        mov     di, txbuf + 54
        call    ringout
        pop     si
        mov     ax, [bx + T.una]
        mov     dx, [bx + T.una + 2]
        add     ax, [bx + T.sent]
        adc     dx, 0
        add     [bx + T.sent], si
        mov     cx, [bx + T.sent]
        cmp     cx, [bx + T.max]
        jbe     .max
        mov     [bx + T.max], cx
.max:   mov     cl, ACK | PSH
        call    tseg
        jc      .ret
        and     byte [bx + T.flags], ~TF_ACKNOW
        jmp     .send
.fin:   mov     al, [bx + T.flags]
        and     al, TF_CLOSE | TF_FINSENT
        cmp     al, TF_CLOSE
        jne     .acks
        mov     cx, [bx + T.sent]
        cmp     cx, [bx + T.txcount]
        jne     .acks
        mov     al, [bx + T.state]
        mov     ah, S_FINWAIT1
        cmp     al, S_ESTAB
        je      .state
        mov     ah, S_LASTACK
        cmp     al, S_CLOSEWAIT
        je      .state
        mov     ah, al                  ; sent before: again
        cmp     al, S_FINWAIT1
        je      .state
        cmp     al, S_CLOSING
        je      .state
        cmp     al, S_LASTACK
        jne     .acks
.state: mov     [bx + T.state], ah
        call    waiting
        jnz     .timed2
        call    ticks
        mov     [bx + T.timer], ax
.timed2:
        or      byte [bx + T.flags], TF_FINSENT
        mov     ax, [bx + T.una]
        mov     dx, [bx + T.una + 2]
        add     ax, [bx + T.txcount]
        adc     dx, 0
        mov     cl, FIN | ACK
        jmp     short .flags
.acks:  test    byte [bx + T.flags], TF_ACKNOW
        jz      .ret2
        call    tnext
        mov     cl, ACK
.flags: and     byte [bx + T.flags], ~TF_ACKNOW
        xor     si, si
        jmp     tseg
.ret2:  ret

; DX:AX = the next sequence number of BX
tnext:  mov     ax, [bx + T.una]
        mov     dx, [bx + T.una + 2]
        add     ax, [bx + T.sent]
        adc     dx, 0
        test    byte [bx + T.flags], TF_FINSENT
        jz      .ret
        add     ax, 1
        adc     dx, 0
.ret:   ret

; ZF unless BX waits for an ACK: of data, or of its FIN
waiting:
        cmp     word [bx + T.sent], 0
        jne     .ret
        mov     al, [bx + T.flags]
        and     al, TF_FINSENT | TF_FINACK
        cmp     al, TF_FINSENT
        je      .yes
        cmp     al, al
        ret
.yes:   or      al, al
.ret:   ret

; Carry unless BX's time to wait is up; then it waits longer next time,
; or gives up (closed, carry)
due:    mov     ax, [elapsed]
        cmp     ax, [bx + T.rto]
        jb      .ret
        inc     byte [bx + T.tries]
        cmp     byte [bx + T.tries], TRIES
        jbe     .more
        mov     ax, TE_TIMEOUT
        call    tfail
        stc
        ret
.more:  mov     ax, [bx + T.rto]
        shl     ax, 1
        cmp     ax, RTOMAX
        jbe     .rto
        mov     ax, RTOMAX
.rto:   mov     [bx + T.rto], ax
        clc
.ret:   ret

; A segment of BX: DX:AX = its sequence number, CL = its flags, SI bytes
; of data at txbuf + 54. Carry and AX if it could not go
tseg:   push    bx
        mov     [tseq], ax
        mov     [tseq + 2], dx
        mov     [tflg], cl
        mov     [tlen], si
        mov     di, txbuf + 34
        mov     ax, [bx + T.lport]
        stosw
        mov     ax, [bx + T.rport]
        stosw
        mov     ax, dx
        xchg    al, ah
        stosw
        mov     ax, [tseq]
        xchg    al, ah
        stosw
        mov     ax, [bx + T.rcv + 2]
        xchg    al, ah
        stosw
        mov     ax, [bx + T.rcv]
        xchg    al, ah
        stosw
        mov     ah, cl
        mov     al, 0x50                ; 20 bytes
        test    cl, SYN
        jz      .len
        mov     al, 0x60                ; and the MSS
.len:   stosw
        mov     ax, RXSIZE
        sub     ax, [bx + T.rxcount]
        xchg    al, ah
        stosw
        xor     ax, ax
        stosw
        stosw
        mov     cx, 20
        test    byte [tflg], SYN
        jz      .sum
        mov     ax, 0x0402
        stosw
        mov     ax, (MSS >> 8) + (MSS & 0xFF) * 256
        stosw
        mov     cx, 24
.sum:   add     cx, [tlen]
        push    cx
        mov     ax, [cfg + CFG.ip]      ; the addresses, protocol, length
        add     ax, [cfg + CFG.ip + 2]
        adc     ax, [bx + T.rip]
        adc     ax, [bx + T.rip + 2]
        adc     ax, 0x0600
        xchg    cl, ch
        adc     ax, cx
        adc     ax, 0
        xchg    cl, ch
        xchg    ax, bx
        mov     si, txbuf + 34
        call    csumadd
        mov     [txbuf + 50], ax
        pop     cx
        pop     bx
        lea     si, [bx + T.rip]
        mov     al, 6
        jmp     ipsend
