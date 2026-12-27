; SPDX-License-Identifier: GPL-3.0-only
; NC: a TCP connection between the standard input and output and another
; host, as Unix's netcat. Ours, not in MS-DOS; it needs TCPIP.KMD.
;
;   NC host port            connects
;   NC -L port              waits for one that calls
;
; What comes in goes to the standard output, the standard input goes out.
; At the input's end (Ctrl-Z at the keyboard) we send no more, and when the
; other side has sent all, NC ends. Esc or Ctrl-C ends it at once.
; Errorlevel 1 if the connection fails, 2 on other errors.

        cpu     8086
        org     0x100

BUFSZ   equ     1024

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'NC', ' host port | NC -L port'
        cld
        mov     word [argp], 0
        call    nextarg
        jc      usage
        cmp     word [si], '-l'
        je      .listen
        cmp     word [si], '-L'
        jne     .host
.listen:
        cmp     byte [si + 2], 0
        jne     usage
        mov     byte [listen], 1
        jmp     short .port
.host:  mov     [name], si
.port:  call    nextarg
        jc      usage
        call    getnum
        jc      usage
        or      ax, ax
        jz      usage
        mov     [port], ax
        call    nextarg
        jnc     usage
        call    tcpfind
        jc      fail
        cmp     byte [listen], 0
        jne     .open
        mov     si, [name]
        mov     di, ip
        call    getip                   ; an address, or a name
        jnc     .open
        mov     si, [name]
        mov     ah, T_RESOLVE
        tcall
        jc      .err
.open:  mov     ax, 0x4400              ; the keyboard, or a file?
        xor     bx, bx
        int     0x21
        and     dl, 0x81
        cmp     dl, 0x81
        jne     .file
        mov     byte [console], 1
.file:  mov     ax, 0x2523              ; Ctrl-C: stop, not quit
        mov     dx, ctrlc
        int     0x21
        mov     bx, [port]
        mov     ah, T_TLISTEN
        cmp     byte [listen], 0
        jne     .call
        xor     bx, bx
        mov     si, ip
        mov     ah, T_TOPEN
.call:  tcall
        jnc     loop
.err:   call    say
        db      'nc: ', 0
        call    neterr
        call    nl
        jmp     short fail

usage:  call    say
        db      'Usage: NC host port, or NC -L port', 13, 10, 0
fail:   mov     ax, 0x4C02
        int     0x21

; ---- connected, or about to be ----------------------------------------------

loop:   mov     [handle], ax
.next:  call    stopkey
        jc      abort
        mov     bx, [handle]
        mov     ah, T_TSTATUS
        tcall
        jc      .gone
        cmp     al, S_CLOSED
        je      .gone
        cmp     al, S_SYNRCVD
        jbe     .next                   ; not yet connected
        call    output
        jc      done
        call    input
        jmp     .next
.gone:  or      ah, ah                  ; closed as it should be: the rest
        jnz     .why
.rest:  call    output
        jc      done
        or      cx, cx
        jnz     .rest
        mov     ah, TE_NOTCONN
.why:   mov     al, ah                  ; refused, or broken off
        mov     ah, 0
        push    ax
        call    free
        call    say
        db      'nc: ', 0
        pop     ax
        call    neterr
        call    nl
        mov     ax, 0x4C01
        int     0x21

; What came in to the standard output; carry when the other side is done
output: mov     bx, [handle]
        mov     di, rbuf
        mov     cx, BUFSZ
        push    ds
        pop     es
        mov     ah, T_TRECV
        tcall
        jc      .end
        jcxz    .ret
        mov     dx, rbuf
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
.ret:   clc
        ret
.end:   cmp     ax, TE_CLOSED
        stc
        je      .done
        clc                             ; (the status says why)
.done:  ret

; The standard input out, as much as the connection takes
input:  cmp     byte [ineof], 0
        jne     .ret
        mov     cx, [have]
        or      cx, cx
        jnz     .send
        cmp     byte [console], 0
        jne     .key
        mov     dx, sbuf
        mov     cx, BUFSZ
        xor     bx, bx
        mov     ah, 0x3F
        int     0x21
        jc      .eof
        or      ax, ax
        jz      .eof
        mov     [have], ax
        mov     word [from], sbuf
        jmp     short .send
.key:   mov     ah, 6                   ; a key, if there is one
        mov     dl, 0xFF
        int     0x21
        jz      .ret
        cmp     al, 0x1A                ; Ctrl-Z
        je      .eof
        cmp     al, 27
        je      abort
        mov     di, sbuf
        mov     [from], di
        stosb
        mov     dl, al
        cmp     al, 13
        jne     .echo
        mov     ax, 0x0A0D              ; Enter: CR LF
        stosw
        dec     di
        mov     dl, 10
        mov     ah, 2
        push    dx
        mov     dl, 13
        int     0x21
        pop     dx
.echo:  mov     ah, 2
        int     0x21
        sub     di, sbuf
        mov     [have], di
.send:  mov     bx, [handle]
        mov     si, [from]
        mov     cx, [have]
        mov     ah, T_TSEND
        tcall
        jc      .ret
        add     [from], cx
        sub     [have], cx
.ret:   ret
.eof:   mov     byte [ineof], 1
        mov     bx, [handle]
        mov     ah, T_TCLOSE
        tcall
        ret

; Esc or Ctrl-C: carry
stopkey:
        cmp     byte [stopped], 0
        jne     .yes
        cmp     byte [console], 0
        jne     .no                     ; (input reads the keys)
        mov     ah, 1                   ; the keyboard's, not the input's
        int     0x16
        jz      .no
        mov     ah, 0
        int     0x16
        cmp     al, 27
        je      .yes
.no:    clc
        ret
.yes:   stc
        ret

ctrlc:  mov     byte [cs:stopped], 1
        iret

abort:  mov     bx, [handle]
        mov     ah, T_TABORT
        tcall
        mov     ax, 0x4C00
        int     0x21

done:   call    free
        mov     ax, 0x4C00
        int     0x21

free:   mov     bx, [handle]
        mov     ah, T_TCLOSE
        tcall
        mov     bx, [handle]
        mov     ah, T_TFREE
        tcall
        ret

        %include "net.inc"

argp:   dw      0
tcpip:  dd      0
name:   dw      0
handle: dw      0
from:   dw      0
have:   dw      0
listen: db      0
console:
        db      0
ineof:  db      0
stopped:
        db      0
ip:     dd      0                       ; (T_TOPEN: the port behind it)
port:   dw      0
rbuf    equ     $
sbuf    equ     rbuf + BUFSZ
