; SPDX-License-Identifier: GPL-3.0-only
; TCPIP.KMD: IPv4 on a packet driver (docs/NETWORK.md), a LionsDOS
; extension. ARP, IP, ICMP echo, UDP, the DHCP client and DNS; TCP comes.
;
;   MODULE=TCPIP.KMD [INT=60] [IP=a.b.c.d [MASK=a.b.c.d] [GW=a.b.c.d]
;                    [DNS=a.b.c.d]]
;
; INT: the packet driver's (hex); else the first between 60h and 80h.
; Without IP= it asks DHCP while it loads. Programs call it as
; utils/tcpip.inc says.
;
; The packet driver hands it the frames, and it deals with most there and
; then: data for a UDP socket goes into its buffer, an echo reply into a
; record for T_PONG. A question to us (ARP, ping) is answered in the
; frame's own buffer, and the answer waits in a queue; TCP's segments wait
; there, too. Each call of a program first works through the queue, then
; sends what TCP has to (tcp.inc): nothing is sent while the packet driver
; is busy receiving, and TCP's state changes only between calls. When no
; program calls, nobody is answered.
;
; Its buffers lie behind the file: the start-up code moves itself out of
; their way (to INITAT) first, so the file has no zeros for them. The TCP
; connections lie over the start-up code, which is gone when they begin.

        cpu     8086
        %include "kmd.inc"
        %include "tcpip.inc"

FRAMESZ equ     1514
NSOCK   equ     3                       ; UDP sockets
USIZE   equ     640                     ; the datagrams waiting at one
RQSIZE  equ     3200                    ; the queue of frames for later
Q_SEND  equ     1                       ; in it: an answer to send
Q_TCP   equ     2                       ; a TCP segment for us
NARP    equ     8                       ; addresses known
ICMP_ID equ     0x444C                  ; 'LD', ours in echo requests
INITAT  equ     0x3800                  ; where start-up runs

struc US                                ; a UDP socket; its handle is its
.used:  resb 1                          ; offset
        resb 1
.lport: resw 1                          ; network order
.rip:   resb 4
.rport: resw 1                          ; network order
.fill:  resw 1                          ; of buf: datagrams, each
.buf:   resb USIZE                      ; length, address, port, data
endstruc

        section .text
        db      'KMD', KMD_VERSION      ; (kmd.inc's header, but the size:
        dw      (TCPEND + 15) / 16      ; start-up runs at INITAT)
        dw      start, exit, 0
        db      'TCPIP   '
        dd      0
        dw      0
        times   TCPIP_ENTRY - ($ - $$) db 0
        jmp     api

; ---- the interface ----------------------------------------------------------

api:    push    bp
        push    ds
        push    cs
        pop     ds
        pop     word [cds]
        cld
        call    poll
        cmp     ah, T_FUNCS
        jae     .bad
        push    bx
        mov     bl, ah
        mov     bh, 0
        shl     bx, 1
        mov     bx, [funcs + bx]
        mov     [func], bx
        pop     bx
        call    [func]
.ret:   mov     ds, [cds]
        pop     bp
        retf
.bad:   mov     ax, TE_FUNC
        stc
        jmp     .ret

funcs:  dw      f_info, f_set, dhcp, f_resolve, f_stamp, f_ping, f_pong
        dw      f_uopen, f_usend, f_urecv, f_uclose
        dw      f_topen, f_tlisten, f_tsend, f_trecv, f_tstatus, f_tclose
        dw      f_tfree, f_tabort

; The functions: DS = ours, [cds] the caller's; carry and AX = the error

f_info: push    di
        mov     si, cfg
        mov     cx, CFG_size
        rep     movsb
        pop     di
        mov     cx, CFG_size
        mov     ax, 1
        clc
        ret

f_set:  push    es
        push    cs
        pop     es
        mov     di, cfg + CFG.ip
        mov     cx, 16
        mov     ds, [cs:cds]
        rep     movsb
        push    cs
        pop     ds
        pop     es
        mov     byte [cfg + CFG.dhcp], 0
        jmp     arpclear

f_resolve:
        push    es
        push    di
        push    cs
        pop     es
        mov     di, namebuf
        mov     cx, NAMESZ - 1
        mov     ds, [cs:cds]
.copy:  lodsb
        stosb
        or      al, al
        loopnz  .copy
        mov     byte [es:di], 0
        push    cs
        pop     ds
        call    resolve
        pop     di
        pop     es
        jc      .ret
        mov     si, addr
        movsw
        movsw
.ret:   ret

f_stamp:
        call    stamp
        clc
        ret

f_ping: mov     ax, TE_SIZE
        cmp     cx, 1472
        ja      .bad
        push    es
        push    cs
        pop     es
        mov     di, pingip
        mov     ds, [cs:cds]
        movsw
        movsw
        push    cs
        pop     ds
        mov     di, txbuf + 34
        mov     ax, 0x0008              ; an echo request
        stosw
        xor     ax, ax
        stosw
        mov     ax, ICMP_ID
        stosw
        xchg    ax, dx
        xchg    al, ah
        stosw
        push    cx
        mov     al, 'a'
        jcxz    .sum
.fill:  stosb
        inc     ax
        cmp     al, 'z'
        jbe     .next
        mov     al, 'a'
.next:  loop    .fill
.sum:   pop     cx
        add     cx, 8
        push    cx
        mov     si, txbuf + 34
        call    csum
        mov     [txbuf + 36], ax
        pop     cx
        mov     si, pingip
        mov     al, 1
        call    ipsend
        pop     es
        ret
.bad:   stc
        ret

f_pong: cmp     byte [pongok], 0
        je      nodata
        mov     si, pong
        mov     cx, PONG_size
        push    di
        cli
        rep     movsb
        mov     byte [pongok], 0
        sti
        pop     di
        ret
nodata: mov     ax, TE_NODATA
        stc
        ret

f_uopen:
        push    es
        push    cs
        pop     es
        mov     di, tmpip
        mov     ds, [cs:cds]
        movsw
        movsw
        lodsw
        push    cs
        pop     ds
        pop     es
        xchg    ax, dx
        xchg    ax, bx
        mov     si, tmpip
        call    uopen
        jc      .ret
        xchg    ax, bx
.ret:   ret

f_usend:
        call    ucheck
        jc      .ret
        mov     ax, TE_SIZE
        cmp     cx, 1472
        ja      .bad
        push    es
        push    cs
        pop     es
        mov     di, txbuf + 42
        push    cx
        mov     ds, [cs:cds]
        rep     movsb
        push    cs
        pop     ds
        pop     cx
        pop     es
        jmp     udpout
.bad:   stc
.ret:   ret

f_urecv:
        call    ucheck
        jc      .ret
        call    uhead
        jc      .ret
        lodsw
        add     si, 6
        cmp     cx, ax
        jbe     .copy
        mov     cx, ax
.copy:  push    cx
        push    di
        rep     movsb
        pop     di
        pop     cx
        call    udrop
        clc
.ret:   ret

f_uclose:
        call    ucheck
        jc      .ret
        mov     byte [bx + US.used], 0
.ret:   ret

; ---- UDP --------------------------------------------------------------------

; A socket: AX = our port (0: one of ours), DX = theirs, SI -> their
; address. BX = it, AX = our port; carry if none is free
uopen:  push    ax
        mov     bx, socks
.find:  cmp     byte [bx + US.used], 0
        je      .free
        add     bx, US_size
        cmp     bx, socks + NSOCK * US_size
        jb      .find
        pop     ax
        mov     ax, TE_NOSOCK
        stc
        ret
.free:  pop     ax
        or      ax, ax
        jnz     .port
        mov     ax, [nextport]
        inc     ax
        or      ah, 0xC0
        mov     [nextport], ax
.port:  push    ax
        xchg    al, ah
        mov     [bx + US.lport], ax
        xchg    dl, dh
        mov     [bx + US.rport], dx
        mov     ax, [si]
        mov     [bx + US.rip], ax
        mov     ax, [si + 2]
        mov     [bx + US.rip + 2], ax
        mov     word [bx + US.fill], 0
        mov     byte [bx + US.used], 1
        pop     ax
        clc
        ret

; BX a socket in use? Else carry
ucheck: mov     ax, socks
.next:  cmp     bx, ax
        je      .found
        add     ax, US_size
        cmp     ax, socks + NSOCK * US_size
        jb      .next
.bad:   mov     ax, TE_HANDLE
        stc
        ret
.found: cmp     byte [bx + US.used], 0
        je      .bad
        clc
        ret

; SI -> the first datagram at socket BX, else carry
uhead:  cmp     word [bx + US.fill], 0
        je      nodata
        lea     si, [bx + US.buf]
        clc
        ret

; The first datagram at socket BX is read
udrop:  push    cx
        push    si
        push    di
        push    es
        push    cs
        pop     es
        cli
        lea     di, [bx + US.buf]
        mov     cx, [di]
        add     cx, 8
        mov     si, di
        add     si, cx
        sub     [bx + US.fill], cx
        mov     cx, [bx + US.fill]
        rep     movsb
        sti
        pop     es
        pop     di
        pop     si
        pop     cx
        ret

; The CX bytes at txbuf + 42 from socket BX to its other side
udpout: mov     ax, [bx + US.lport]
        mov     [txbuf + 34], ax
        mov     ax, [bx + US.rport]
        mov     [txbuf + 36], ax
        add     cx, 8
        mov     ax, cx
        xchg    al, ah
        mov     [txbuf + 38], ax
        mov     word [txbuf + 40], 0    ; no checksum
        lea     si, [bx + US.rip]
        mov     al, 17
        ; and on

; ---- IP ---------------------------------------------------------------------

; The CX bytes at txbuf + 34 to the address at SI, protocol AL; carry and AX
ipsend: push    es
        push    cs
        pop     es
        mov     di, txbuf + 14
        push    ax
        mov     ax, 0x0045
        stosw
        mov     ax, cx
        add     ax, 20
        xchg    al, ah
        stosw
        mov     ax, [ipid]
        inc     word [ipid]
        xchg    al, ah
        stosw
        xor     ax, ax
        stosw
        pop     ax
        mov     ah, al
        mov     al, 64                  ; TTL
        stosw
        xor     ax, ax
        stosw
        push    si
        mov     si, cfg + CFG.ip
        movsw
        movsw
        pop     si
        push    si
        movsw
        movsw
        push    cx
        mov     si, txbuf + 14
        mov     cx, 20
        call    csum
        mov     [txbuf + 24], ax
        pop     cx
        pop     si
        call    route
        jc      .ret
        mov     si, di
        mov     di, txbuf
        movsw
        movsw
        movsw
        mov     si, cfg + CFG.mac
        movsw
        movsw
        movsw
        mov     ax, 0x0008
        stosw
        add     cx, 34
        mov     si, txbuf
        call    pdsend
.ret:   pop     es
        ret

; SI -> an address: DI -> where its frames go, or carry and AX
route:  mov     di, bcast
        mov     ax, [si]
        and     ax, [si + 2]
        cmp     ax, -1
        je      .ret                    ; (no carry)
        mov     ax, [si]
        xor     ax, [cfg + CFG.ip]
        and     ax, [cfg + CFG.mask]
        jnz     .gw
        mov     ax, [si + 2]
        xor     ax, [cfg + CFG.ip + 2]
        and     ax, [cfg + CFG.mask + 2]
        jz      .hop
.gw:    mov     si, cfg + CFG.gw
        mov     ax, [si]
        or      ax, [si + 2]
        jnz     .hop
.none:  mov     ax, TE_NOROUTE
        stc
        ret
.hop:   call    arpfind
        jnc     .ret
        push    cx
        mov     cx, 3
.ask:   call    arpask
        call    ticks
        mov     [t0], ax
.wait:  call    flush
        call    arpfind
        jnc     .got
        call    ticks
        sub     ax, [t0]
        cmp     ax, 18
        jb      .wait
        loop    .ask
        pop     cx
        jmp     .none
.got:   pop     cx
.ret:   ret

; SI -> an address: DI -> its hardware address, or carry
arpfind:
        push    ax
        push    bx
        mov     bx, arpc
.next:  mov     ax, [si]
        cmp     ax, [bx]
        jne     .other
        mov     ax, [si + 2]
        cmp     ax, [bx + 2]
        jne     .other
        lea     di, [bx + 4]
        pop     bx
        pop     ax
        clc
        ret
.other: add     bx, 10
        cmp     bx, arpc + NARP * 10
        jb      .next
        pop     bx
        pop     ax
        stc
        ret

; SI -> an address, BX -> its hardware address: remember them
arplearn:
        push    di
        call    arpfind
        jnc     .have
        mov     di, [arpnext]
        add     word [arpnext], 10
        cmp     word [arpnext], arpc + NARP * 10
        jb      .slot
        mov     word [arpnext], arpc
.slot:  mov     ax, [si]
        mov     [di], ax
        mov     ax, [si + 2]
        mov     [di + 2], ax
        add     di, 4
.have:  push    si
        mov     si, bx
        movsw
        movsw
        movsw
        pop     si
        pop     di
        ret

arpclear:
        push    es
        push    cs
        pop     es
        mov     di, arpc
        mov     cx, NARP * 10 / 2
        xor     ax, ax
        rep     stosw
        pop     es
        clc
        ret

; Who has the address at SI? Asks all
arpask: push    cx
        push    si
        push    di
        push    es
        push    cs
        pop     es
        mov     di, arpbuf
        mov     ax, -1
        stosw
        stosw
        stosw
        mov     si, cfg + CFG.mac
        movsw
        movsw
        movsw
        mov     si, arphead
        mov     cx, 5
        rep     movsw
        mov     si, cfg + CFG.mac
        movsw
        movsw
        movsw
        mov     si, cfg + CFG.ip
        movsw
        movsw
        xor     ax, ax
        stosw
        stosw
        stosw
        pop     es
        pop     di
        pop     si
        push    si
        mov     ax, [si]
        mov     [arpbuf + 38], ax
        mov     ax, [si + 2]
        mov     [arpbuf + 40], ax
        mov     si, arpbuf
        mov     cx, 42
        call    pdsend
        pop     si
        pop     cx
        ret

; The frame at DS:SI, CX bytes, to the packet driver; carry and AX
pdsend: push    dx
        mov     ah, 4
        call    pd
        pop     dx
        mov     ax, TE_SEND
        ret

pd:     db      0xCD                    ; INT
pdint:  db      0x60
        ret

; The answers waiting in the queue go out, up to a TCP segment
flush:  push    ax
        push    cx
        push    dx
        push    si
.next:  call    rqpeek
        jc      .done
        cmp     word [si + 2], Q_SEND
        jne     .done
        call    rqsend
        jmp     .next
.done:  pop     si
        pop     dx
        pop     cx
        pop     ax
        ret

; All of the queue, then what TCP has to send; keeps all
poll:   push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    es
        push    cs
        pop     es
.next:  call    rqpeek
        jc      .out
        cmp     word [si + 2], Q_SEND
        jne     .tcp
        call    rqsend
        jmp     .next
.tcp:   add     si, 4
        call    tcpin
        call    rqnext
        jmp     .next
.out:   call    tcpout
        pop     es
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; SI -> the queue's first entry (length, kind, frame), or carry
rqpeek: mov     si, [rqtail]
        cmp     si, [rqhead]
        je      .none
        cmp     word [rq + si], -1      ; the rest is at the start
        jne     .ok
        xor     si, si
        mov     [rqtail], si
        cmp     si, [rqhead]
        je      .none
.ok:    add     si, rq
        clc
        ret
.none:  stc
        ret

; The first entry is done with
rqnext: mov     si, [rqtail]
        mov     ax, [rq + si]
        add     ax, 4 + 1
        and     al, 0xFE
        add     si, ax
        mov     [rqtail], si
        ret

; The first entry, at SI, goes out
rqsend: mov     cx, [si]
        add     si, 4
        call    pdsend
        jmp     rqnext

; The frame, CX bytes, into the queue as kind AX; lost if there is no room
enqueue:
        push    ax
        mov     dx, cx
        add     dx, 4 + 1
        and     dl, 0xFE                ; what it needs
        mov     di, [rqhead]
        mov     bx, [rqtail]
        cmp     di, bx
        jb      .below
        mov     ax, RQSIZE - 2          ; (2 for the mark)
        sub     ax, di
        cmp     dx, ax
        jbe     .here
        cmp     dx, bx                  ; at the start, then
        jae     .full
        mov     word [rq + di], -1
        xor     di, di
        jmp     short .here
.below: mov     ax, bx
        sub     ax, di
        cmp     dx, ax
        jae     .full
.here:  pop     ax
        push    di
        add     di, rq
        mov     [di], cx
        mov     [di + 2], ax
        add     di, 4
        mov     si, frame
        rep     movsb
        pop     di
        add     di, dx
        mov     [rqhead], di
        ret
.full:  pop     ax
        ret

; The Internet checksum of CX bytes at SI: AX, to be stored as it is. Zero
; over a header that has a correct one
csum:   push    bx
        xor     bx, bx
        call    csumadd
        pop     bx
        ret
; The same, BX = a sum to start from (it changes)
csumadd:
        shr     cx, 1
        pushf
        jcxz    .odd
.word:  lodsw
        add     bx, ax
        adc     bx, 0
        loop    .word
.odd:   popf
        jnc     .done
        lodsb
        mov     ah, 0
        add     bx, ax
        adc     bx, 0
.done:  xchg    ax, bx
        not     ax
        ret

; AX = the BIOS's clock, ticks
ticks:  push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:0x46C]
        pop     es
        ret

; DX:AX = now: the ticks' low word, and how far the timer is in this one
stamp:  push    es
        xor     ax, ax
        mov     es, ax
        pushf
        cli
        out     0x43, al                ; latch timer 0
        in      al, 0x40
        mov     ah, al
        in      al, 0x40
        xchg    al, ah
        not     ax
        mov     dx, [es:0x46C]
        push    bx
        mov     bx, ax
        mov     al, 0x0A                ; has it gone round, unseen yet?
        out     0x20, al
        in      al, 0x20
        xchg    ax, bx
        test    bl, 1
        jz      .late
        cmp     ax, 0x8000
        jae     .late
        inc     dx
.late:  mov     bx, [last + 2]          ; never back: a tick that is due
        sub     bx, dx                  ; but not counted yet (QEMU is late)
        jb      .ret
        cmp     bx, 1
        ja      .ret                    ; (the clock's low word went round)
        je      .tick
        cmp     ax, [last]
        jae     .ret
.tick:  inc     dx
.ret:   mov     [last], ax
        mov     [last + 2], dx
        pop     bx
        popf
        pop     es
        ret

; ---- receiving --------------------------------------------------------------

; The packet driver's receiver: AX = 0: ES:DI = room for CX bytes; AX = 1:
; it is there
recv:   or      ax, ax
        jnz     .there
        cmp     byte [cs:inrecv], 0
        jne     .none
        cmp     cx, FRAMESZ
        ja      .none
        mov     byte [cs:inrecv], 1
        push    cs
        pop     es
        mov     di, frame
        retf
.none:  xor     di, di
        mov     es, di
        retf
.there: push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        mov     [flen], cx
        call    parse
        mov     byte [inrecv], 0
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        retf

parse:  mov     ax, [frame + 12]
        cmp     ax, 0x0608
        je      arpin
        cmp     ax, 0x0008
        jne     .ret
        cmp     byte [frame + 14], 0x45 ; IPv4, no options
        jne     .ret
        test    byte [frame + 20], 0x3F ; and no pieces
        jnz     .ret
        cmp     byte [frame + 21], 0
        jne     .ret
        mov     si, frame + 30
        call    forus
        jne     .ret
        mov     si, frame + 14
        mov     cx, 20
        call    csum
        or      ax, ax
        jnz     .ret
        mov     ax, [frame + 16]
        xchg    al, ah
        mov     cx, [flen]
        sub     cx, 14
        cmp     ax, cx
        ja      .ret
        sub     ax, 20
        jb      .ret
        mov     [plen], ax
        mov     al, [frame + 23]
        cmp     al, 1
        je      icmpin
        cmp     al, 17
        je      udpin
        cmp     al, 6
        jne     .ret
        cmp     word [ntcp], 0          ; TCP: for later, if it is ours
        je      .ret
        mov     si, frame + 30
        call    ours
        jne     .ret
        mov     cx, [flen]
        mov     ax, Q_TCP
        jmp     enqueue
.ret:   ret

; ZF if the address at SI is ours, or all; while we have none, all are
forus:  mov     ax, [si]
        and     ax, [si + 2]
        cmp     ax, -1
        je      ours.ret
        mov     ax, [cfg + CFG.ip]
        or      ax, [cfg + CFG.ip + 2]
        jz      ours.ret
ours:   mov     ax, [si]
        cmp     ax, [cfg + CFG.ip]
        jne     .ret
        mov     ax, [si + 2]
        cmp     ax, [cfg + CFG.ip + 2]
.ret:   ret

arpin:  mov     si, arphead + 2         ; IPv4 over Ethernet
        mov     di, frame + 14
        mov     cx, 2
        repe    cmpsw
        jne     .ret
        mov     si, frame + 28
        mov     ax, [si]
        or      ax, [si + 2]
        jz      .ret
        mov     bx, frame + 22
        call    arplearn
        cmp     word [frame + 20], 0x0100       ; a question
        jne     .ret
        mov     ax, [cfg + CFG.ip]
        or      ax, [cfg + CFG.ip + 2]
        jz      .ret
        mov     si, frame + 38
        call    ours
        jne     .ret
        mov     byte [frame + 21], 2    ; the answer, in its place
        mov     si, frame + 22
        mov     di, frame + 32
        mov     cx, 5
        rep     movsw
        mov     si, cfg + CFG.mac
        mov     di, frame + 22
        movsw
        movsw
        movsw
        mov     si, cfg + CFG.ip
        movsw
        movsw
        mov     ax, 42
        jmp     answer
.ret:   ret

; The frame's sender is who it goes back to, from us; AX bytes: queued
answer: push    ax
        mov     si, frame + 6
        mov     di, frame
        movsw
        movsw
        movsw
        mov     si, cfg + CFG.mac
        movsw
        movsw
        movsw
        pop     cx
        mov     ax, Q_SEND
        jmp     enqueue

icmpin: mov     cx, [plen]
        cmp     cx, 8
        jb      .ret
        mov     al, [frame + 34]
        cmp     al, 8
        je      .echo
        cmp     al, 0
        jne     .ret
        cmp     word [frame + 38], ICMP_ID
        jne     .ret
        mov     si, frame + 26
        mov     di, pong
        movsw
        movsw
        mov     ax, [frame + 40]
        xchg    al, ah
        stosw
        mov     ax, cx
        sub     ax, 8
        stosw
        mov     al, [frame + 22]
        stosw
        call    stamp
        stosw
        xchg    ax, dx
        stosw
        mov     byte [pongok], 1
.ret:   ret
.echo:  mov     si, frame + 30          ; to us, not to all
        call    ours
        jne     .ret
        mov     si, frame + 34
        call    csum
        or      ax, ax
        jnz     .ret
        mov     byte [frame + 34], 0
        mov     word [frame + 36], 0
        mov     si, frame + 34
        mov     cx, [plen]
        call    csum
        mov     [frame + 36], ax
        mov     si, frame + 26
        mov     di, frame + 30
        movsw
        movsw
        mov     si, cfg + CFG.ip
        mov     di, frame + 26
        movsw
        movsw
        mov     byte [frame + 22], 64
        mov     word [frame + 24], 0
        mov     si, frame + 14
        mov     cx, 20
        call    csum
        mov     [frame + 24], ax
        mov     ax, [plen]
        add     ax, 34
        jmp     answer

udpin:  cmp     word [plen], 8
        jb      .ret
        mov     ax, [frame + 36]
        mov     bx, socks
.find:  cmp     byte [bx + US.used], 0
        je      .other
        cmp     ax, [bx + US.lport]
        je      .found
.other: add     bx, US_size
        cmp     bx, socks + NSOCK * US_size
        jb      .find
.ret:   ret
.found: mov     cx, [frame + 38]
        xchg    cl, ch
        sub     cx, 8
        jb      .ret
        mov     ax, [plen]
        sub     ax, 8
        cmp     cx, ax
        ja      .ret
        mov     ax, [bx + US.fill]
        mov     dx, ax
        add     ax, cx
        add     ax, 8
        cmp     ax, USIZE
        ja      .ret                    ; no room: lost
        lea     di, [bx + US.buf]
        add     di, dx
        mov     ax, cx
        stosw
        mov     si, frame + 26
        movsw
        movsw
        mov     si, frame + 34
        movsw
        mov     si, frame + 42
        push    cx
        rep     movsb
        pop     cx
        add     cx, 8
        add     [bx + US.fill], cx
        ret

; ---- DHCP -------------------------------------------------------------------

; An address from a DHCP server; carry and AX
dhcp:   push    es
        push    cs
        pop     es
        call    .run
        pop     es
        ret
.run:   mov     ax, 68
        mov     dx, 67
        mov     si, bcast
        call    uopen
        jc      .ret
        mov     [dsock], bx
        push    es
        push    cs
        pop     es
        mov     di, cfg + CFG.ip        ; none until then
        xor     ax, ax
        stosw
        stosw
        mov     di, opts
        mov     cx, OPTS / 2
        rep     stosw
        pop     es
        call    ticks
        mov     [xid], ax
        mov     ax, [cfg + CFG.mac + 4]
        mov     [xid + 2], ax
        mov     byte [dtype], 1         ; DISCOVER, for an OFFER
        call    dask
        jc      .fail
        mov     byte [dtype], 3         ; REQUEST, for an ACK
        call    dask
        jc      .fail
        mov     ax, TE_TIMEOUT
        cmp     byte [o_type], 5
        jne     .fail
        push    es
        push    cs
        pop     es
        mov     si, offer
        mov     di, cfg + CFG.ip
        movsw
        movsw
        mov     si, o_mask              ; mask, gateway, DNS
        mov     cx, 6
        rep     movsw
        add     di, 6                   ; (the hardware address)
        mov     cx, 4                   ; server, lease
        rep     movsw
        mov     byte [cfg + CFG.dhcp], 1
        pop     es
        call    arpclear
        clc
        jmp     short .close
.fail:  mov     ax, TE_TIMEOUT
        stc
.close: mov     bx, [dsock]
        mov     byte [bx + US.used], 0
.ret:   ret

; Send [dtype] until an answer comes, four times; carry if none
dask:   mov     cx, 4
.try:   push    cx
        call    dmsg
        mov     bx, [dsock]
        call    udpout
        call    ticks
        mov     [t0], ax
.wait:  call    flush
        mov     bx, [dsock]
        call    uhead
        jc      .time
        call    dreply
        pushf
        mov     bx, [dsock]
        call    udrop
        popf
        jnc     .got
.time:  call    ticks
        sub     ax, [t0]
        cmp     ax, 36
        jb      .wait
        pop     cx
        loop    .try
        stc
        ret
.got:   pop     cx
        ret

; The message [dtype] at txbuf + 42; CX = its length
dmsg:   push    es
        push    cs
        pop     es
        mov     di, txbuf + 42
        mov     cx, 150
        xor     ax, ax
        rep     stosw
        mov     word [txbuf + 42], 0x0101       ; a request, Ethernet
        mov     byte [txbuf + 44], 6
        mov     si, xid
        mov     di, txbuf + 46
        movsw
        movsw
        mov     byte [txbuf + 52], 0x80 ; answer to all: we have no address
        mov     si, cfg + CFG.mac
        mov     di, txbuf + 42 + 28
        movsw
        movsw
        movsw
        mov     di, txbuf + 42 + 236
        mov     si, magic
        movsw
        movsw
        mov     ax, 53 + 256
        stosw
        mov     al, [dtype]
        stosb
        cmp     al, 3
        jne     .list
        mov     ax, 50 + 4 * 256
        stosw
        mov     si, offer
        movsw
        movsw
        mov     ax, 54 + 4 * 256
        stosw
        mov     si, o_server
        movsw
        movsw
.list:  mov     si, plist
        mov     cx, plist_end - plist
        rep     movsb
        mov     cx, 300
        pop     es
        ret

; The datagram at SI: the answer to [dtype]? Else carry. Its options to
; opts, its address to offer
dreply: lodsw
        add     si, 6
        cmp     ax, 240
        jb      .no
        mov     dx, si
        add     dx, ax                  ; its end
        cmp     byte [si], 2
        jne     .no
        mov     ax, [si + 4]
        cmp     ax, [xid]
        jne     .no
        mov     ax, [si + 6]
        cmp     ax, [xid + 2]
        jne     .no
        mov     ax, [si + 236]
        cmp     ax, [magic]
        jne     .no
        mov     ax, [si + 238]
        cmp     ax, [magic + 2]
        jne     .no
        push    si
        mov     byte [o_type], 0
        add     si, 240
.opt:   cmp     si, dx
        jae     .end
        lodsb
        cmp     al, 0
        je      .opt
        cmp     al, 255
        je      .end
        mov     ah, al
        lodsb
        mov     cl, al
        mov     ch, 0
        mov     bx, si
        add     bx, cx
        cmp     bx, dx
        ja      .end
        cmp     ah, 53
        jne     .addr
        mov     al, [si]
        mov     [o_type], al
.addr:  push    di
        mov     di, otab
.find:  cmp     byte [di], 0
        je      .next
        cmp     [di], ah
        je      .copy
        add     di, 3
        jmp     .find
.copy:  cmp     cl, 4
        jb      .next
        mov     di, [di + 1]
        push    si
        movsw
        movsw
        pop     si
        cmp     ah, 51                  ; the lease: in our order
        jne     .next
        mov     ax, [di - 4]
        xchg    al, ah
        xchg    ax, [di - 2]
        xchg    al, ah
        mov     [di - 4], ax
.next:  pop     di
        mov     si, bx
        jmp     .opt
.end:   pop     si
        mov     al, [o_type]
        cmp     byte [dtype], 1
        jne     .ack
        cmp     al, 2
        jne     .no
        jmp     short .yours
.ack:   cmp     al, 6                   ; NAK: that is an answer, too
        je      .yes
        cmp     al, 5
        jne     .no
.yours: push    es
        push    cs
        pop     es
        add     si, 16
        mov     di, offer
        movsw
        movsw
        pop     es
.yes:   clc
        ret
.no:    stc
        ret

; ---- DNS --------------------------------------------------------------------

; The address of the name in namebuf to addr; carry and AX
resolve:
        mov     si, namebuf
        mov     di, addr
        call    getip
        jc      .dns
        cmp     byte [si], 0
        je      .ret
.dns:   mov     si, cfg + CFG.dns
        mov     ax, [si]
        or      ax, [si + 2]
        mov     ax, TE_NOADDR
        jz      .bad
        xor     ax, ax
        mov     dx, 53
        call    uopen
        jc      .ret
        mov     [dsock], bx
        call    ticks
        mov     [qid], ax
        mov     di, txbuf + 42
        stosw
        mov     si, dnshead
        mov     cx, 5
        rep     movsw
        mov     si, namebuf
.label: mov     bx, di
        inc     di
        xor     cx, cx
.char:  lodsb
        cmp     al, '.'
        je      .end
        or      al, al
        jz      .end
        stosb
        inc     cx
        cmp     cx, 63
        jbe     .char
        jmp     short .noname
.end:   jcxz    .noname
        mov     [bx], cl
        or      al, al
        jnz     .label
        stosb
        mov     ax, 0x0100              ; an address (A), on the Internet
        stosw
        stosw
        sub     di, txbuf + 42
        mov     [qlen], di
        mov     cx, 3
.try:   push    cx
        mov     cx, [qlen]
        mov     bx, [dsock]
        call    udpout
        call    ticks
        mov     [t0], ax
.wait:  call    flush
        mov     bx, [dsock]
        call    uhead
        jc      .time
        call    dnsreply
        pushf
        mov     bx, [dsock]
        call    udrop
        popf
        jnc     .got
.time:  call    ticks
        sub     ax, [t0]
        cmp     ax, 36
        jb      .wait
        pop     cx
        loop    .try
        mov     ax, TE_TIMEOUT
        jmp     short .close
.got:   pop     cx
        jmp     short .close
.noname:
        mov     ax, TE_NONAME
.close: mov     bx, [dsock]
        mov     byte [bx + US.used], 0
        cmp     ax, 1                   ; carry unless AX = 0
        cmc
        ret
.bad:   stc
.ret:   ret

; The datagram at SI: carry if it is not the answer; AX = 0 and its address
; in addr, or AX = TE_NONAME
dnsreply:
        lodsw
        add     si, 6
        mov     dx, si
        add     dx, ax
        cmp     ax, 12
        jb      .no
        mov     ax, [si]
        cmp     ax, [qid]
        jne     .no
        mov     al, [si + 3]
        and     al, 15
        jnz     .noname
        mov     cx, [si + 6]
        xchg    cl, ch
        add     si, 12
        call    skipname
        add     si, 4
.answer:
        jcxz    .noname
        call    skipname
        lea     ax, [si + 10]
        cmp     ax, dx
        ja      .noname
        mov     ax, [si]
        mov     bx, [si + 8]
        xchg    bl, bh
        add     si, 10
        cmp     ax, 0x0100
        jne     .skip
        cmp     bx, 4
        jne     .skip
        mov     ax, [si]
        mov     [addr], ax
        mov     ax, [si + 2]
        mov     [addr + 2], ax
        xor     ax, ax
        ret
.skip:  add     si, bx
        dec     cx
        jmp     .answer
.noname:
        mov     ax, TE_NONAME
        clc
        ret
.no:    stc
        ret

; SI behind the name at SI (labels, or a pointer to them); not beyond DX
skipname:
.next:  cmp     si, dx
        jae     .ret
        lodsb
        or      al, al
        jz      .ret
        cmp     al, 0xC0
        jae     .ptr
        mov     ah, 0
        add     si, ax
        jmp     .next
.ptr:   inc     si
.ret:   ret

; getip needs a putc for its fellow putip; neither prints here
putc:   push    ax
        push    dx
        xchg    ax, dx
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

        %include "ipaddr.inc"
        %include "tcp.inc"

; ---- unloading --------------------------------------------------------------

exit:   mov     ah, 3
        mov     bx, [hip]
        call    pd
        mov     ah, 3
        mov     bx, [harp]
        call    pd
        clc
        retf

; ---- data -------------------------------------------------------------------

cfg:    times CFG_size db 0
bcast:  db      0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
arphead:                                ; an ARP question, from its type on
        db      0x08, 0x06, 0, 1, 0x08, 0, 6, 4, 0, 1
magic:  db      99, 130, 83, 99
plist:  db      55, 3, 1, 3, 6, 255     ; we want: mask, gateway, DNS
plist_end:
otab:   db      1                       ; options: where they go
        dw      o_mask
        db      3
        dw      o_gw
        db      6
        dw      o_dns
        db      54
        dw      o_server
        db      51
        dw      o_lease
        db      0
dnshead:
        db      1, 0, 0, 1, 0, 0, 0, 0, 0, 0    ; recursion, one question
arpnext:
        dw      arpc
nextport:
        dw      0xC000
ipid:   dw      0
hip:    dw      0                       ; the packet driver's handles
harp:   dw      0
last:   dd      0                       ; stamp's last
ntcp:   dw      0                       ; TCP connections, from TCP=
inrecv: db      0

TEXT    equ     $ - $$
        absolute $
bss:
cds:    resw    1
func:   resw    1
flen:   resw    1
plen:   resw    1
rqhead: resw    1
rqtail: resw    1
t0:     resw    1
dsock:  resw    1
qid:    resw    1
qlen:   resw    1
xid:    resd    1
dtype:  resb    1
pongok: resb    1
o_type: resb    1
        resb    1
offer:  resd    1
opts:                                   ; in the order of CFG
o_mask: resd    1
o_gw:   resd    1
o_dns:  resd    1
o_server:
        resd    1
o_lease:
        resd    1
OPTS    equ     $ - opts
addr:   resd    1
pingip: resd    1
tmpip:  resd    1
pong:   resb    PONG_size
NAMESZ  equ     128
namebuf:
        resb    NAMESZ
arpc:   resb    NARP * 10
arpbuf: resb    42
        alignb  2
frame:  resb    FRAMESZ
txbuf:  resb    FRAMESZ
socks:  resb    NSOCK * US_size
rq:     resb    RQSIZE
        TCPBSS                          ; (tcp.inc)
bss_end:
resident:
tcps:                                   ; TCP=, from finish on
TCPEND  equ     TEXT + (bss_end - bss) + NTCPMAX * T_size
        resb    INITAT - TEXT - (bss_end - bss) ; (an error if it does not fit)

; ---- start ------------------------------------------------------------------

        section .text
; The start-up code to INITAT, and on there
start:  push    es
        push    si
        push    di
        push    cs
        pop     es
        cld
        mov     si, section.init.start
        mov     di, INITAT
        mov     cx, init_end - INITAT
        rep     movsb
        pop     di
        pop     si
        pop     es
        jmp     init

        section init follows=.text vstart=INITAT
init:   push    es
        push    di
        push    cs
        pop     es
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        pop     di
        pop     es
        call    args
        mov     dx, m_usage
        jc      .fail
        call    findpd
        mov     dx, m_nopd
        jc      .fail
        mov     ax, 0x0201              ; access_type, IP
        mov     si, t_ip
        call    access
        jc      .pdfail
        mov     [hip], ax
        mov     ax, 0x0201
        mov     si, arphead             ; ARP
        call    access
        jc      .pdfail
        mov     [harp], ax
        mov     ah, 6                   ; get_address
        mov     bx, [hip]
        push    cs
        pop     es
        mov     di, cfg + CFG.mac
        mov     cx, 6
        call    pd
        mov     al, [pdint]
        mov     [cfg + CFG.pdint], al
        mov     ax, [cfg + CFG.ip]
        or      ax, [cfg + CFG.ip + 2]
        jnz     .static
        mov     dx, m_dhcp
        call    say
        call    dhcp
        jnc     .show
        mov     dx, m_nodhcp
        call    say
        jmp     short .done
.static:
        mov     ax, [cfg + CFG.mask]
        or      ax, [cfg + CFG.mask + 2]
        jnz     .show
        mov     word [cfg + CFG.mask], 0xFFFF
        mov     word [cfg + CFG.mask + 2], 0x00FF
.show:  mov     dx, m_ip
        call    say
        mov     si, cfg + CFG.ip
        call    putip
        mov     dx, m_mask
        call    say
        mov     si, cfg + CFG.mask
        call    putip
        mov     dx, m_gw
        call    say
        mov     si, cfg + CFG.gw
        call    putip
        mov     dx, m_dns
        call    say
        mov     si, cfg + CFG.dns
        call    putip
        mov     dx, m_crlf
        call    say
.done:  mov     al, [want]             ; the connections asked for
        cmp     al, NTCPMAX
        jbe     .want
        mov     al, NTCPMAX
.want:  mov     ah, 0
        mov     [ntcp], ax
        mov     dx, T_size
        mul     dx
        add     ax, tcps
        jmp     finish
.pdfail:
        mov     ah, 3                   ; what was taken, back
        mov     bx, [hip]
        or      bx, bx
        jz      .none
        call    pd
.none:  mov     dx, m_pd
.fail:  stc
        retf

; The packet driver: [pdint] if INT= was given, else the first. Carry if
; none
findpd: xor     ax, ax
        mov     es, ax
        mov     al, [pdint]
        cmp     byte [given], 0
        jne     .one
        mov     al, 0x60
.next:  call    .is
        je      .ret
        inc     ax
        cmp     al, 0x80
        jbe     .next
        stc
        ret
.one:   call    .is
        je      .ret
        stc
        ret
.is:    mov     bl, al
        mov     bh, 0
        shl     bx, 1
        shl     bx, 1
        push    es
        les     di, [es:bx]
        mov     si, pdsig
        mov     cx, 4
        add     di, 3
        repe    cmpsw
        pop     es
        jne     .no
        mov     [pdint], al
.ret:   clc                             ; (ZF stays)
.no:    ret

; access_type of the frame type at SI, for recv: AX = the handle
access: mov     bx, -1
        mov     dl, 0
        mov     cx, 2
        push    cs
        pop     es
        mov     di, recv
        jmp     pd

; The arguments at ES:SI; carry if one is wrong
args:   mov     al, [es:si]
        inc     si
        cmp     al, ' '
        je      args
        cmp     al, 9
        je      args
        cmp     al, 0
        je      .ret
        dec     si
        mov     bx, keys
.try:   mov     di, si
        cmp     word [bx], 0
        je      .bad
        lea     bp, [bx + 3]
.cmp:   mov     al, [es:di]
        inc     di
        cmp     al, 'a'
        jb      .up
        sub     al, 'a' - 'A'
.up:    cmp     al, [ds:bp]
        jne     .other
        inc     bp
        cmp     al, '='
        jne     .cmp
        mov     si, di
        mov     di, [bx]
        cmp     byte [bx + 2], 0
        je      .ip
        call    hex
        jc      .bad
        mov     [di], al
        cmp     di, pdint
        jne     args
        mov     byte [given], 1
        jmp     args
.ip:    call    getip
        jc      .bad
        jmp     args
.other: mov     bx, bp
.skip:  inc     bx
        cmp     byte [bx - 1], '='
        jne     .skip
        jmp     .try
.bad:   stc
.ret:   ret

; A hex number at ES:SI: AL
hex:    xor     dx, dx
        mov     cx, 0
.digit: mov     al, [es:si]
        cmp     al, 'a'
        jb      .up
        sub     al, 'a' - 'A'
.up:    sub     al, '0'
        cmp     al, 9
        jbe     .dig
        sub     al, 'A' - '0' - 10
        cmp     al, 10
        jb      .end
        cmp     al, 15
        ja      .end
.dig:   shl     dx, 1
        shl     dx, 1
        shl     dx, 1
        shl     dx, 1
        or      dl, al
        inc     si
        inc     cx
        jmp     .digit
.end:   cmp     byte [es:si], 'H'
        je      .h
        cmp     byte [es:si], 'h'
        jne     .done
.h:     inc     si
.done:  xchg    ax, dx
        or      ah, ah
        jnz     .bad
        jcxz    .bad
        clc
        ret
.bad:   stc
        ret

say:    push    si
        mov     si, dx
.char:  lodsb
        or      al, al
        jz      .ret
        call    putc
        jmp     .char
.ret:   pop     si
        ret

keys:   dw      pdint
        db      16, 'INT='
        dw      want
        db      16, 'TCP='
        dw      cfg + CFG.ip
        db      0, 'IP='
        dw      cfg + CFG.mask
        db      0, 'MASK='
        dw      cfg + CFG.gw
        db      0, 'GW='
        dw      cfg + CFG.dns
        db      0, 'DNS='
        dw      0

given:  db      0
want:   db      NTCPMAX
t_ip:   db      0x08, 0x00
pdsig:  db      'PKT DRVR'
m_usage:
        db      'TCPIP: INT=60 to 80, IP=, MASK=, GW=, DNS= a.b.c.d', 0
m_nopd: db      'TCPIP: no packet driver', 0
m_pd:   db      'TCPIP: the packet driver refuses', 0
m_dhcp: db      'TCPIP: asking DHCP', 13, 10, 0
m_nodhcp:
        db      'TCPIP: no answer from DHCP; IPCONFIG /RENEW asks again'
m_crlf: db      13, 10, 0
m_ip:   db      'TCPIP: ', 0
m_mask: db      ', mask ', 0
m_gw:   db      ', gateway ', 0
m_dns:  db      ', DNS ', 0
init_end:
INITSZ  equ     init_end - init
