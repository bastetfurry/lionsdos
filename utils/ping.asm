; SPDX-License-Identifier: GPL-3.0-only
; PING: asks a host for an echo, once a second, as Linux's ping does. Ours,
; not in MS-DOS; it needs TCPIP.KMD.
;
;   PING [-c count] [-s size] host
;
; Until Esc or Ctrl-C without -c. Errorlevel 0 if an answer came, 1 if
; none, 2 on errors. The timer runs in mode 2 meanwhile (as the BIOS's does
; on most PCs): its count then tells the time to a microsecond.

        cpu     8086
        org     0x100

SECOND  equ     1193182                 ; the timer's counts

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'PING', ' [-c count] [-s size] host'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [size], 56
.arg:   call    nextarg
        jc      .args
        cmp     byte [si], '-'
        jne     .host
        mov     al, [si + 1]
        or      al, 0x20
        cmp     byte [si + 2], 0
        jne     usage
        mov     bx, count
        cmp     al, 'c'
        je      .num
        mov     bx, size
        cmp     al, 's'
        jne     usage
.num:   push    bx
        call    nextarg
        pop     bx
        jc      usage
        push    bx
        call    getnum
        pop     bx
        jc      usage
        mov     [bx], ax
        jmp     .arg
.host:  cmp     word [host], 0
        jne     usage
        mov     [host], si
        jmp     .arg
.args:  cmp     word [host], 0
        je      usage
        cmp     word [size], 1472
        ja      usage
        call    tcpfind
        jc      fail
        mov     si, [host]
        mov     di, ip
        mov     ah, T_RESOLVE
        tcall
        jnc     .known
        call    said
        jmp     fail
.known: call    say
        db      'PING ', 0
        mov     si, [host]
        call    puts
        call    say
        db      ' (', 0
        mov     si, ip
        call    putip
        call    say
        db      ') ', 0
        mov     ax, [size]
        call    putdecw
        mov     al, '('
        call    putc
        mov     ax, [size]
        add     ax, 28
        call    putdecw
        call    say
        db      ') bytes of data.', 13, 10, 0
        mov     word [min], -1
        mov     ax, 0x2523              ; Ctrl-C: stop, not quit
        mov     dx, ctrlc
        int     0x21
        cli
        mov     al, 0x34                ; timer 0 in mode 2
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        sti

.ping:  inc     word [seq]
        mov     ah, T_STAMP
        tcall
        mov     [sent_at], ax
        mov     [sent_at + 2], dx
        mov     si, ip
        mov     cx, [size]
        mov     dx, [seq]
        mov     ah, T_PING
        tcall
        jnc     .sent
        call    said
        jmp     short .wait
.sent:  inc     word [sent]
.wait:  call    stopkey
        jc      .end
        mov     di, pong
        mov     ah, T_PONG
        tcall
        jc      .time
        mov     ax, [pong + PONG.seq]
        cmp     ax, [seq]
        jne     .time
        call    reply
        mov     ax, [count]             ; the last one: done
        cmp     ax, [seq]
        je      .end
.rest:  call    stopkey                   ; the rest of the second
        jc      .end
        call    since
        jb      .rest
        jmp     short .next
.time:  call    since
        jb      .wait
.next:  mov     ax, [count]
        or      ax, ax
        jz      .ping
        cmp     ax, [seq]
        ja      .ping

.end:   cli                             ; the timer as the BIOS left it
        mov     al, 0x36
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        sti
        call    say
        db      13, 10, '--- ', 0
        mov     si, [host]
        call    puts
        call    say
        db      ' ping statistics ---', 13, 10, 0
        mov     ax, [sent]
        call    putdecw
        call    say
        db      ' packets transmitted, ', 0
        mov     ax, [got]
        call    putdecw
        call    say
        db      ' received, ', 0
        mov     ax, [sent]              ; lost, in per cent
        sub     ax, [got]
        mov     cx, 100
        mul     cx
        mov     cx, [sent]
        jcxz    .loss
        div     cx
.loss:  call    putdecw
        call    say
        db      '% packet loss', 13, 10, 0
        mov     cx, [got]
        jcxz    .none
        call    say
        db      'rtt min/avg/max = ', 0
        mov     ax, [min]
        call    tenths
        mov     al, '/'
        call    putc
        mov     ax, [sum]
        mov     dx, [sum + 2]
        mov     bx, cx
        call    divw
        call    tenths
        mov     al, '/'
        call    putc
        mov     ax, [max]
        call    tenths
        call    say
        db      ' ms', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21
.none:  mov     ax, 0x4C01
        int     0x21

usage:  call    say
        db      'Usage: PING [-c count] [-s size] host', 13, 10, 0
fail:   mov     ax, 0x4C02
        int     0x21

; "ping: host: what AX means"
said:   call    say
        db      'ping: ', 0
        mov     si, [host]
        call    puts
        call    say
        db      ': ', 0
        call    neterr
        jmp     nl

; Carry if Esc or Ctrl-C was pressed
stopkey:  cmp     byte [stopped], 0
        jne     .yes
        mov     ah, 1
        int     0x16
        jz      .no
        mov     ah, 0
        int     0x16
        cmp     al, 27
        je      .yes
        cmp     al, 3
        jne     .no
.yes:   stc
        ret
.no:    clc
        ret

ctrlc:  mov     byte [cs:stopped], 1
        iret

; Below if less than a second has gone since the last echo went out
since:  mov     ah, T_STAMP
        tcall
        sub     ax, [sent_at]
        sbb     dx, [sent_at + 2]
        cmp     dx, SECOND >> 16
        jne     .ret
        cmp     ax, SECOND & 0xFFFF
.ret:   ret

; "64 bytes from a.b.c.d: icmp_seq=1 ttl=56 time=12.4 ms"
reply:  inc     word [got]
        mov     ax, [pong + PONG.size]
        add     ax, 8
        call    putdecw
        call    say
        db      ' bytes from ', 0
        mov     si, pong + PONG.ip
        call    putip
        call    say
        db      ': icmp_seq=', 0
        mov     ax, [seq]
        call    putdecw
        call    say
        db      ' ttl=', 0
        mov     al, [pong + PONG.ttl]
        mov     ah, 0
        call    putdecw
        call    say
        db      ' time=', 0
        mov     ax, [pong + PONG.stamp]       ; in tenths of a millisecond:
        mov     dx, [pong + PONG.stamp + 2]   ; counts * 10 / 1193
        sub     ax, [sent_at]
        sbb     dx, [sent_at + 2]
        shl     ax, 1
        rcl     dx, 1
        mov     bx, ax
        mov     cx, dx
        shl     ax, 1
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1
        add     ax, bx
        adc     dx, cx
        mov     bx, 1193
        call    divw
        or      dx, dx
        jz      .fits
        mov     ax, 0xFFFF
.fits:  add     [sum], ax
        adc     word [sum + 2], 0
        cmp     ax, [min]
        jae     .min
        mov     [min], ax
.min:   cmp     ax, [max]
        jbe     .max
        mov     [max], ax
.max:   call    tenths
        call    say
        db      ' ms', 13, 10, 0
        ret

; AX tenths as "12.4"
tenths: xor     dx, dx
        mov     bx, 10
        div     bx
        call    putdecw
        mov     al, '.'
        call    putc
        mov     al, dl
        add     al, '0'
        jmp     putc

        %include "net.inc"

bss:
        absolute bss
argp:   resw    1
tcpip:  resd    1
host:   resw    1
count:  resw    1
size:   resw    1
seq:    resw    1
sent:   resw    1
got:    resw    1
min:    resw    1
max:    resw    1
sum:    resd    1
sent_at:
        resd    1
stopped:
        resb    1
ip:     resb    4
pong:   resb    PONG_size
bss_end:
