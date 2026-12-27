; SPDX-License-Identifier: GPL-3.0-only
; TELNET: a terminal on another host (RFC 854), as Unix's telnet. Ours, not
; in MS-DOS; it needs TCPIP.KMD.
;
;   TELNET [-R] host [port]
;
; Port 23 unless one is given. The screen is a VT100 with ANSI's colours
; (vt.inc); the host is told it is an ANSI terminal, how large it is, and
; may echo. What comes is UTF-8, or with -R the PC's own characters, as
; BBSes send them. Ctrl-] ends the connection. Errorlevel 1 if it cannot be
; made, 2 on other errors.

        cpu     8086
        org     0x100

IAC     equ     255
TDONT    equ     254
TDO      equ     253
TWONT    equ     252
TWILL    equ     251
SB      equ     250
SE      equ     240
O_ECHO  equ     1
O_SGA   equ     3
O_TTYPE equ     24
O_NAWS  equ     31

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'TELNET', ' [-R] host [port]'
        cld
        mov     word [argp], 0
        call    nextarg
        jc      usage
        cmp     byte [si], '-'
        jne     .host
        mov     ax, [si + 1]
        and     al, ~0x20
        cmp     ax, 'R'
        jne     usage
        mov     byte [vtraw], 1
        call    nextarg
        jc      usage
.host:  mov     [name], si
        call    nextarg
        jc      .find
        call    getnum
        jc      usage
        or      ax, ax
        jz      usage
        mov     [port], ax
        call    nextarg
        jnc     usage
.find:  call    tcpfind
        jc      fail
        mov     si, [name]
        mov     di, ip
        call    getip
        jnc     .try
        mov     si, [name]
        mov     ah, T_RESOLVE
        tcall
        jc      .err
.try:   call    say
        db      'Trying ', 0
        mov     si, ip
        call    putip
        call    say
        db      '...', 13, 10, 0
        mov     ax, 0x2523              ; Ctrl-C: not ours to end it
        mov     dx, ctrlc
        int     0x21
        xor     bx, bx
        mov     si, ip
        mov     ah, T_TOPEN
        tcall
        jnc     connect
.err:   call    say
        db      'telnet: ', 0
        call    neterr
        call    nl
fail:   mov     ax, 0x4C02
        int     0x21

connect:
        mov     [handle], ax
.state: mov     ah, 1                   ; Esc: no more waiting
        int     0x16
        jz      .status
        mov     ah, 0
        int     0x16
        cmp     al, 27
        jne     .status
        xor     ax, ax                  ; (as if it timed out)
        jmp     short .gone
.status:
        mov     bx, [handle]
        mov     ah, T_TSTATUS
        tcall
        jc      .gone
        cmp     al, S_CLOSED
        je      .gone
        cmp     al, S_ESTAB
        jb      .state
        call    say
        db      'Connected to ', 0
        mov     si, [name]
        call    puts
        call    say
        db      '.', 13, 10, "Escape character is '^]'.", 13, 10, 0
        call    vtinit
        jmp     session
.gone:  push    ax
        call    free
        call    say
        db      'telnet: Unable to connect to remote host: ', 0
        pop     ax
        mov     al, ah
        mov     ah, 0
        or      al, al
        jnz     .why
        mov     al, TE_TIMEOUT
.why:   call    neterr
        call    nl
        mov     ax, 0x4C01
        int     0x21

usage:  call    say
        db      'Usage: TELNET [-R] host [port]', 13, 10, 0
        jmp     fail

ctrlc:  iret

; ---- connected --------------------------------------------------------------

session:
.next:  mov     bx, [handle]            ; what came
        mov     di, rbuf
        mov     cx, RBUFSZ
        push    ds
        pop     es
        mov     ah, T_TRECV
        tcall
        jc      .closed
        jcxz    .keys
        mov     si, rbuf
.byte:  lodsb
        push    cx
        push    si
        call    tin
        pop     si
        pop     cx
        loop    .byte
        call    vtsync
        call    flush
.keys:  mov     ah, 1
        int     0x16
        jz      .alive
        mov     ah, 0
        int     0x16
        cmp     al, 0x1D                ; Ctrl-]
        je      .quit
        call    key
        call    flush
        jmp     .next
.alive: mov     bx, [handle]
        mov     ah, T_TSTATUS
        tcall
        jc      .lost
        cmp     al, S_CLOSED
        jne     .next
        mov     al, ah                  ; why
        mov     ah, 0
        or      al, al
        jnz     .lost
        mov     al, TE_NOTCONN
.lost:  push    ax
        call    finish
        call    say
        db      'telnet: ', 0
        pop     ax
        call    neterr
        call    nl
        mov     ax, 0x4C01
        int     0x21
.closed:
        cmp     ax, TE_CLOSED
        jne     .lost
        call    finish
        call    say
        db      'Connection closed by foreign host.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21
.quit:  call    finish
        call    say
        db      'Connection closed.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

; The terminal as it was, the connection away; keeps AX
finish: push    ax
        call    vtdone
        mov     al, [vtrow]             ; on a line of its own
        or      al, [vtcol]
        jz      .free
        call    nl
.free:  call    free
        pop     ax
        ret

free:   mov     bx, [handle]
        mov     ah, T_TCLOSE
        tcall
        mov     bx, [handle]
        mov     ah, T_TFREE
        tcall
        ret

; The key AX to the host; and on the screen, unless the host echoes
key:    call    vtkey
        jcxz    .ret
        cmp     byte [si], 13           ; Enter: CR LF
        jne     .send
        mov     byte [si + 1], 10
        inc     cx
.send:  lodsb
        call    send1
        test    byte [them], 1          ; (ECHO)
        jnz     .next
        call    vtput
.next:  loop    .send
        call    vtsync
.ret:   ret

; ---- the protocol -----------------------------------------------------------

; AL from the host
tin:    mov     bl, [tstate]
        mov     bh, 0
        shl     bx, 1
        jmp     [bx + .states]
.states:
        dw      .data, .iac, .opt, .sb, .sbiac
.data:  cmp     al, IAC
        jne     vtput
        mov     byte [tstate], 1
        ret
.iac:   mov     byte [tstate], 0
        cmp     al, IAC                 ; IAC IAC: the byte FFh
        je      vtput
        cmp     al, SB
        je      .sbstart
        cmp     al, TWILL
        jb      .ret                    ; NOP, GA and so on
        mov     [verb], al
        mov     byte [tstate], 2
.ret:   ret
.sbstart:
        mov     byte [sblen], 0
        mov     byte [tstate], 3
        ret
.sb:    cmp     al, IAC
        jne     .keep
        mov     byte [tstate], 4
        ret
.sbiac: mov     byte [tstate], 3
        cmp     al, IAC
        je      .keep
        mov     byte [tstate], 0
        cmp     al, SE
        je      subneg
        ret
.keep:  mov     bl, [sblen]
        cmp     bl, 15
        jae     .ret
        mov     bh, 0
        mov     [bx + sbbuf], al
        inc     byte [sblen]
        ret
.opt:   mov     byte [tstate], 0
        ; fall through

; [verb] for option AL: what we and they do
option: mov     ah, al
        call    optbit                  ; BL = its bit, or 0
        mov     al, [verb]
        cmp     al, TWILL
        je      .will
        cmp     al, TWONT
        je      .wont
        cmp     al, TDO
        je      .do
        test    [us], bl                ; TDONT
        jz      .ret
        not     bl
        and     [us], bl
        mov     al, TWONT
        jmp     short .say
.wont:  test    [them], bl
        jz      .ret
        not     bl
        and     [them], bl
        mov     al, TDONT
        jmp     short .say
.will:  test    bl, 1 | 2               ; ECHO, SGA: they may
        mov     al, TDONT
        jz      .say
        test    [them], bl
        jnz     .ret
        or      [them], bl
        mov     al, TDO
        jmp     short .say
.do:    test    bl, 2 | 4 | 8           ; SGA, TTYPE, NAWS: we will
        mov     al, TWONT
        jz      .say
        test    [us], bl
        jnz     .ret
        or      [us], bl
        mov     al, TWILL
        call    .say
        cmp     ah, O_NAWS
        jne     .ret
        mov     si, naws                ; how large the screen is
        mov     al, [vtcols]
        mov     [si + 4], al
        mov     al, [vtrows]
        mov     [si + 6], al
        mov     cx, 9
        jmp     sendraw
.say:   push    ax                      ; IAC AL AH
        mov     al, IAC
        call    outraw
        pop     ax
        call    outraw
        mov     al, ah
        jmp     outraw
.ret:   ret

; BL = the bit of option AH (ECHO 1, SGA 2, TTYPE 4, NAWS 8), or 0
optbit: mov     bx, 0x0101
        cmp     ah, O_ECHO
        je      .ret
        mov     bl, 2
        cmp     ah, O_SGA
        je      .ret
        mov     bl, 4
        cmp     ah, O_TTYPE
        je      .ret
        mov     bl, 8
        cmp     ah, O_NAWS
        je      .ret
        mov     bl, 0
.ret:   ret

; IAC SB ... IAC SE: TTYPE SEND is the only one we answer
subneg: cmp     word [sbbuf], O_TTYPE + 256
        jne     .ret
        mov     si, ttype
        mov     cx, ttype_len
        jmp     sendraw
.ret:   ret

; ---- to the host ------------------------------------------------------------

; AL, data: IAC twice
send1:  cmp     al, IAC
        jne     outraw
        call    outraw
outraw: push    bx
        mov     bx, [olen]
        cmp     bx, OBUFSZ
        jae     .full
        mov     [bx + obuf], al
        inc     word [olen]
.full:  pop     bx
        ret

; CX bytes at SI as they are (vt.inc's answers)
vtreply:
sendraw:
        lodsb
        call    outraw
        loop    sendraw
        ret

; What is waiting, to the connection
flush:  push    cx
        push    si
        mov     si, obuf
.next:  mov     cx, [olen]
        jcxz    .done
        mov     bx, [handle]
        mov     ah, T_TSEND
        push    si
        tcall
        pop     si
        jc      .done
        add     si, cx
        sub     [olen], cx
        jmp     .next
.done:  mov     word [olen], 0
        pop     si
        pop     cx
        ret

        %include "net.inc"
        %include "vt.inc"

naws:   db      IAC, SB, O_NAWS, 0, 80, 0, 25, IAC, SE
ttype:  db      IAC, SB, O_TTYPE, 0, 'ANSI', IAC, SE
ttype_len equ   $ - ttype

argp:   dw      0
tcpip:  dd      0
name:   dw      0
ip:     dd      0                       ; (T_TOPEN: the port behind it)
port:   dw      23
handle: dw      0
olen:   dw      0
tstate: db      0
verb:   db      0
us:     db      0                       ; the options we do, as optbit
them:   db      0                       ; and the host does
sblen:  db      0
sbbuf:  times 16 db 0

RBUFSZ  equ     1024
OBUFSZ  equ     256
rbuf    equ     $
obuf    equ     rbuf + RBUFSZ
