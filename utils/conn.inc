; SPDX-License-Identifier: GPL-3.0-only
; TCP connections for the tools that wait on them (CURL, FTP): open one and
; wait, send all of something, receive with a time limit, read lines.
; While waiting, Esc, Ctrl-C and Ctrl-Break go to the includer's "abort";
; "dropall" there resets what is still open. The includer has net.inc, and
; "bss" where its free memory starts: ours comes first, CONNBSS bytes.

IDLE    equ     1092                    ; ticks without a byte: 60 s
LBUFSZ  equ     512
LINESZ  equ     256
lbuf    equ     bss                     ; what came, not yet read as lines
line    equ     lbuf + LBUFSZ           ; the line read
CONNBSS equ     LBUFSZ + LINESZ

; TCPIP.KMD's call, keeping BX, SI and DI
tsafe:  push    bx
        push    si
        push    di
        tcall
        pop     di
        pop     si
        pop     bx
        ret

; Ctrl-C and Ctrl-Break: noted, for idle
conninit:
        mov     ax, 0x2523
        mov     dx, .ctrlc
        int     0x21
        ret
.ctrlc: mov     byte [cs:stopped], 1
        iret

; Esc, Ctrl-C or Ctrl-Break: to abort; else keeps all
idle:   push    ax
        cmp     byte [stopped], 0
        jne     .stop
        mov     ah, 1
        int     0x16
        jz      .ret
        cmp     al, 27
        je      .key
        cmp     al, 3
        jne     .ret
.key:   mov     ah, 0
        int     0x16
.stop:  mov     byte [stopped], 0
        pop     ax
        jmp     abort
.ret:   pop     ax
        ret

; [since] = now; keeps all
stamp:  push    ax
        call    ticks
        mov     [since], ax
        pop     ax
        ret

; AX = the BIOS's ticks
ticks:  push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ax, [0x46C]
        pop     ds
        ret

; Esc and such; carry, AX = TE_TIMEOUT, when nothing has come for long
linger: call    idle
        call    ticks
        sub     ax, [since]
        cmp     ax, IDLE
        cmc
        mov     ax, TE_TIMEOUT
        ret

; ---- connections --------------------------------------------------------------

; SI -> address, port: AX = handle, once it is connected; carry: AX = error
connect:
        xor     bx, bx
        mov     ah, T_TOPEN
        call    tsafe
        jc      .ret
        xchg    ax, bx
        call    keep
.wait:  call    idle                    ; (TCP gives up by itself)
        mov     ah, T_TSTATUS
        call    tsafe
        jc      .fail
        cmp     al, S_CLOSED
        je      .why
        cmp     al, S_ESTAB
        jb      .wait
        xchg    ax, bx
        clc
.ret:   ret
.why:   mov     al, ah
        mov     ah, 0
        or      al, al
        jnz     .fail
        mov     al, TE_TIMEOUT
.fail:  push    ax
        call    drop
        pop     ax
        stc
        ret

; BX: sent all, and done with; keeps AX
hangup: push    ax
        mov     ah, T_TCLOSE
        call    tsafe
        mov     ah, T_TFREE
        call    tsafe
        call    forget
        pop     ax
        ret

; BX: reset, and done with; keeps AX
drop:   push    ax
        mov     ah, T_TABORT
        call    tsafe
        call    forget
        pop     ax
        ret

; All we still have: reset
dropall:
        mov     bx, [conns]
        call    .one
        mov     bx, [conns + 2]
.one:   cmp     bx, -1
        jne     drop
        ret

keep:   push    di                      ; BX, to the open ones
        mov     di, conns
        cmp     word [di], -1
        je      .put
        inc     di
        inc     di
.put:   mov     [di], bx
        pop     di
        ret

forget: cmp     [conns], bx             ; BX, not open any more
        jne     .two
        mov     word [conns], -1
.two:   cmp     [conns + 2], bx
        jne     .ret
        mov     word [conns + 2], -1
.ret:   ret

; BX, SI, CX bytes: all of it; carry: AX = error
sendall:
        call    stamp
        clc
.next:  jcxz    .ret                    ; (no carry)
        push    cx
        mov     ah, T_TSEND
        call    tsafe
        pop     dx
        jc      .ret
        add     si, cx
        xchg    cx, dx
        sub     cx, dx
        or      dx, dx
        jz      .wait
        call    stamp
        jmp     .next
.wait:  call    linger
        jnc     .next
.ret:   ret

; BX, DI = room, CX its size: CX bytes, at least 1; carry: AX = error,
; TE_CLOSED when the other side has sent all
recv:   call    stamp
.next:  push    cx
        push    ds
        pop     es
        mov     ah, T_TRECV
        call    tsafe
        pop     dx
        jc      .ret
        or      cx, cx
        jnz     .ret
        mov     cx, dx
        call    linger
        jnc     .next
.ret:   ret

; ---- lines --------------------------------------------------------------------

; No lines read yet: for a new connection
lclear: mov     word [lpos], lbuf
        mov     word [lend], lbuf
        ret

; BX: the next line at [line], without its CR LF, ending with 0; carry: AX
; = error, TE_CLOSED when there are no more. Longer ones are cut
getline:
        push    si
        push    di
        mov     di, line
.byte:  call    getbyte
        jc      .end
        cmp     al, 10
        je      .done
        cmp     di, line + LINESZ - 2   ; (room for CR LF behind it)
        jae     .byte
        stosb
        jmp     .byte
.end:   cmp     di, line                ; the last, without CR LF?
        je      .ret
        cmp     ax, TE_CLOSED
        stc
        jne     .ret
.done:  cmp     di, line
        je      .zero
        cmp     byte [di - 1], 13
        jne     .zero
        dec     di
.zero:  mov     byte [di], 0
        clc
.ret:   pop     di
        pop     si
        ret

; BX: AL = the next byte; carry: AX = error
getbyte:
        mov     si, [lpos]
        cmp     si, [lend]
        jb      .have
        push    cx
        push    di
        mov     di, lbuf
        mov     cx, LBUFSZ
        call    recv
        jc      .err
        mov     si, lbuf
        add     cx, si
        mov     [lend], cx
.err:   pop     di
        pop     cx
        jc      .ret
.have:  lodsb
        mov     [lpos], si
        clc
.ret:   ret

conns:  dw      -1, -1
since:  dw      0
lpos:   dw      lbuf
lend:   dw      lbuf
stopped:
        db      0
