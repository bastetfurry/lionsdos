; SPDX-License-Identifier: GPL-3.0-only
; FTP: files to and from another host, as Unix's ftp. Ours, not in MS-DOS;
; it needs TCPIP.KMD.
;
;   FTP [-n] [host [port]]
;
; The commands come at "ftp> " from the standard input, so FTP < file runs
; them from a file (and shows them). With a host it connects at once and
; asks for the name and password, unless -n. Always passive: the server
; says on which port, and we call there, at the address we called first
; (as behind a NAT router). Binary unless ASCII is asked for; as both ends
; write lines with CR LF, the two are the same here. Esc or Ctrl-C stops a
; transfer. Errorlevel 1 if a command failed, 2 on bad usage.

        cpu     8086
        org     0x100

BUFSZ   equ     2048
INSZ    equ     128
NARGS   equ     3
N_CONN  equ     1                       ; the commands' needs: a connection,
N_ARG1  equ     2                       ; one argument, two
N_ARG2  equ     4

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'FTP', ' [-n] [host [port]]'
        cld
        push    ds
        pop     es
        mov     word [argp], 0
        call    nextarg
        jc      .go
        cmp     word [si], '-n'
        je      .n
        cmp     word [si], '-N'
        jne     .host
.n:     cmp     byte [si + 2], 0
        jne     usage
        mov     byte [noauto], 1
        call    nextarg
        jc      .go
.host:  mov     [args], si
        mov     byte [argc], 2
        call    nextarg
        jc      .go
        mov     [args + 2], si
        inc     byte [argc]
        call    nextarg
        jnc     usage
.go:    call    tcpfind
        jc      fail
        call    conninit
        mov     ax, 0x4400              ; the keyboard, or a file?
        xor     bx, bx
        int     0x21
        and     dl, 0x81
        cmp     dl, 0x81
        jne     .first
        mov     byte [console], 1
.first: cmp     byte [argc], 0
        je      prompt
        mov     [savesp], sp
        call    c_open
        mov     al, [failed]
        mov     [bad], al
        jmp     short prompt

usage:  call    say
        db      'Usage: FTP [-n] [host [port]]', 13, 10, 0
fail:   mov     ax, 0x4C02
        int     0x21

; ---- the commands -------------------------------------------------------------

prompt: mov     [savesp], sp
        mov     byte [stopped], 0
        call    say
        db      'ftp> ', 0
        call    readline
        jc      c_bye
        mov     byte [stopped], 0
        call    split
        cmp     byte [argc], 0
        je      prompt
        mov     si, [args - 2]          ; the command in lower case
.lower: mov     al, [si]
        cmp     al, 'A'
        jb      .next
        cmp     al, 'Z'
        ja      .next
        or      byte [si], 0x20
.next:  inc     si
        or      al, al
        jnz     .lower
        mov     si, cmds                ; which one?
.find:  cmp     byte [si], 0
        je      .bad
        mov     di, [args - 2]
.cmp:   lodsb
        scasb
        jne     .skip
        or      al, al
        jnz     .cmp
        lodsb                           ; what it needs
        mov     dl, [argc]
        test    al, N_ARG1
        jz      .arg2
        cmp     dl, 2
        jb      .few
.arg2:  test    al, N_ARG2
        jz      .conn
        cmp     dl, 3
        jb      .few
.conn:  test    al, N_CONN
        jz      .call
        cmp     word [ctl], -1
        jne     .call
        call    say
        db      'Not connected.', 13, 10, 0
        jmp     short .failed
.call:  lodsw
        mov     dx, [si]                ; (the server's word for it)
        mov     byte [failed], 0
        call    ax
        mov     al, [failed]
        or      [bad], al
        jmp     prompt
.skip:  dec     si                      ; to the next name
.past:  lodsb
        or      al, al
        jnz     .past
        add     si, 5
        jmp     .find
.few:   call    say
        db      'Not enough arguments.', 13, 10, 0
        jmp     short .failed
.bad:   call    say
        db      '?Invalid command.', 13, 10, 0
.failed:
        mov     byte [bad], 1
        jmp     prompt

; Esc, Ctrl-C (from conn.inc): the transfer stops; what the server says
; about it is read
abort:  mov     sp, [savesp]
        call    say
        db      13, 10, 'Interrupted.', 13, 10, 0
        mov     byte [bad], 1
        call    nodata
        cmp     byte [lopen], 0         ; a file not complete: away with it
        je      .ctl
        call    lclose
        cmp     byte [dir], 0
        jne     .ctl
        mov     dx, [lname]
        mov     ah, 0x41
        int     0x21
.ctl:   cmp     word [ctl], -1
        je      prompt
        mov     ax, 36                  ; (2 s)
        call    drain
        jmp     prompt

; open host [port]
c_open: cmp     word [ctl], -1
        je      .new
        call    say
        db      'Already connected, use close first.', 13, 10, 0
        jmp     failure
.new:   mov     word [port], 21
        cmp     byte [argc], 3
        jb      .name
        mov     si, [args + 2]
        call    getnum
        jc      .bad
        or      ax, ax
        jz      .bad
        mov     [port], ax
.name:  mov     si, [args]
        mov     di, hostname
        mov     cx, 63
.copy:  lodsb
        stosb
        or      al, al
        loopnz  .copy
        mov     byte [di], 0
        mov     si, hostname
        mov     di, ip
        mov     ah, T_RESOLVE
        tcall
        jc      .err
        mov     si, ip
        call    connect
        jnc     .made
.err:   push    ax
        call    say
        db      'ftp: ', 0
        mov     si, hostname
        call    puts
        call    say
        db      ': ', 0
        pop     ax
        call    neterr
        call    nl
        jmp     failure
.bad:   call    say
        db      'Bad port.', 13, 10, 0
        jmp     failure
.made:  mov     [ctl], ax
        call    lclear
        call    say
        db      'Connected to ', 0
        mov     si, hostname
        call    puts
        call    say
        db      '.', 13, 10, 0
        call    reply
        jc      .ret
        cmp     ax, 220
        jne     failure
        cmp     byte [noauto], 0
        jne     .ret
        call    say                     ; the name, and the password
        db      'Name (', 0
        mov     si, hostname
        call    puts
        call    say
        db      '): ', 0
        call    readline
        jc      .ret
        call    split                   ; (the name as the first)
        cmp     byte [argc], 1
        mov     byte [argc], 2
        mov     ax, [args - 2]
        mov     [args], ax
        jae     c_user
        mov     word [args], anon
        mov     byte [argc], 2
        jmp     short c_user
.ret:   ret

; user name [password]
c_user: mov     si, user
        mov     dx, [args]
        call    sendcmd
        jc      .ret
        cmp     ax, 331
        jne     .done
        mov     dx, [args + 2]
        cmp     byte [argc], 3
        jae     .pass
        call    say
        db      'Password: ', 0
        call    readpass
        jc      .ret
        mov     dx, inbuf
.pass:  mov     si, pass
        call    sendcmd
        jc      .ret
.done:  cmp     ax, 230
        je      .in
        call    say
        db      'Login failed.', 13, 10, 0
        jmp     failure
.in:    mov     dx, binword             ; binary, as Unix's ftp
        jmp     short typeto
.ret:   ret

; binary, ascii
c_binary:
c_ascii:
typeto: mov     si, type
        jmp     short simple1

; cd dir, delete file, mkdir dir, rmdir dir, pwd, cdup: the word, the
; argument if there is one
c_simple:
        mov     si, dx
        mov     dx, [args]
        cmp     byte [argc], 2
        jae     simple1
        xor     dx, dx
simple1:
        call    sendcmd
        jc      .ret
        cmp     ax, 400
        jb      .ret
        jmp     failure
.ret:   ret

; rename from to
c_rename:
        mov     si, rnfr
        mov     dx, [args]
        call    sendcmd
        jc      .ret
        cmp     ax, 350
        jne     failure
        mov     si, rnto
        mov     dx, [args + 2]
        jmp     simple1
.ret:   ret

; quote line: the rest of the line, as it is
c_quote:
        mov     si, [args]
        mov     di, si
        mov     cx, [inend]
        sub     cx, si
.join:  mov     al, 0                   ; (split cut it into words)
        repne   scasb
        jcxz    .send
        mov     byte [di - 1], ' '
        jmp     .join
.send:  xor     dx, dx
        jmp     simple1

; close, disconnect
c_close:
        mov     si, quit
        xor     dx, dx
        call    sendcmd
        jc      .ret
        mov     bx, [ctl]
        call    hangup
        mov     word [ctl], -1
.ret:   ret

; bye, quit, and the input's end
c_bye:  cmp     word [ctl], -1
        je      .exit
        call    c_close
.exit:  mov     al, [bad]
        mov     ah, 0x4C
        int     0x21

; lcd [dir]: here, the current directory
c_lcd:  cmp     byte [argc], 2
        jb      .show
        mov     dx, [args]
        mov     ah, 0x3B
        int     0x21
        jnc     .show
        call    say
        db      'local: no such directory', 13, 10, 0
        jmp     failure
.show:  call    say
        db      'Local directory now ', 0
        mov     ah, 0x19
        int     0x21
        add     al, 'A'
        call    putc
        call    say
        db      ':\', 0
        mov     si, inbuf
        xor     dl, dl
        mov     ah, 0x47
        int     0x21
        call    puts
        jmp     nl

; ls [path], dir [path]: to the screen
c_list: mov     [verb], dx
        mov     ax, [args]
        cmp     byte [argc], 2
        jae     .arg
        xor     ax, ax
.arg:   mov     [arg], ax
        mov     word [fh], 1
        mov     byte [dir], 0
        jmp     transfer

; get remote [local]
c_get:  mov     word [verb], retr
        mov     si, [args]
        mov     [arg], si
        mov     di, si                  ; its last part, unless named
.last:  lodsb
        cmp     al, '/'
        jne     .end
        mov     di, si
.end:   or      al, al
        jnz     .last
        cmp     byte [argc], 3
        jb      .local
        mov     di, [args + 2]
.local: mov     [lname], di
        call    names
        mov     dx, [lname]
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jc      lfail
        mov     [fh], ax
        mov     byte [lopen], 1
        mov     byte [dir], 0
        call    transfer
        call    lclose
        cmp     byte [failed], 0
        je      .ret
        mov     dx, [lname]             ; not all of it: away with it
        mov     ah, 0x41
        int     0x21
.ret:   ret

; put local [remote]
c_put:  mov     word [verb], stor
        mov     si, [args]
        mov     [lname], si
        mov     di, si                  ; its name, unless named
.last:  lodsb
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        jne     .end
.part:  mov     di, si
.end:   or      al, al
        jnz     .last
        cmp     byte [argc], 3
        jb      .remote
        mov     di, [args + 2]
.remote:
        mov     [arg], di
        call    names
        mov     dx, [lname]
        mov     ax, 0x3D00
        int     0x21
        jc      lfail
        mov     [fh], ax
        mov     byte [lopen], 1
        mov     byte [dir], 1
        call    transfer
        ; fall through

lclose: mov     byte [lopen], 0
        mov     bx, [fh]
        mov     ah, 0x3E
        int     0x21
        ret

lfail:  call    say
        db      'local: ', 0
        mov     si, [lname]
        call    puts
        call    say
        db      ': cannot open', 13, 10, 0
        jmp     failure

; "local: x remote: y"
names:  call    say
        db      'local: ', 0
        mov     si, [lname]
        call    puts
        call    say
        db      ' remote: ', 0
        mov     si, [arg]
        call    puts
        jmp     nl

; help, ?
c_help: call    say
        db      'Commands:', 0
        mov     si, cmds
.next:  cmp     byte [si], 0
        je      .end
        mov     al, ' '
        call    putc
        call    puts
.skip:  lodsb
        or      al, al
        jnz     .skip
        add     si, 5
        jmp     .next
.end:   jmp     nl

; The command failed
failure:
        mov     byte [failed], 1
        ret

; ---- the data connection ------------------------------------------------------

; [verb] with [arg] (or none) on a data connection: in (dir 0) to [fh], out
; (1) from it. Sets [failed] if it does not end with 226 or 250
transfer:
        mov     byte [failed], 1
        mov     si, pasv                ; where to call
        xor     dx, dx
        call    sendcmd
        jc      .ret
        cmp     ax, 227
        jne     .ret
        mov     si, line + 4
.digit: lodsb
        or      al, al
        jz      .ret
        sub     al, '0'
        cmp     al, 9
        ja      .digit
        dec     si
        mov     cx, 6
.num:   push    cx
        call    number
        pop     cx
        mov     ah, [dport]             ; the last two: the port
        mov     [dport], ax
        inc     si
        loop    .num
        mov     ax, [ip]
        mov     [dip], ax
        mov     ax, [ip + 2]
        mov     [dip + 2], ax
        mov     si, dip
        call    connect
        jnc     .data
        call    say
        db      'ftp: data connection: ', 0
        call    neterr
        jmp     nl
.data:  mov     [data], ax
        mov     si, [verb]
        mov     dx, [arg]
        call    sendcmd
        jc      .no
        cmp     ax, 100
        jb      .no
        cmp     ax, 200
        jb      .go
.no:    jmp     nodata
.go:    call    ticks
        mov     [t0], ax
        xor     ax, ax
        mov     [count], ax
        mov     [count + 2], ax
        cmp     byte [dir], 0
        jne     .out
.in:    mov     bx, [data]
        mov     di, buf
        mov     cx, BUFSZ
        call    recv
        jc      .end
        mov     dx, buf
        mov     bx, [fh]
        mov     ah, 0x40
        int     0x21
        jc      .full
        cmp     ax, cx
        jne     .full
        call    counted
        jmp     .in
.full:  call    say
        db      'local: write error', 13, 10, 0
        jmp     short .drop
.end:   cmp     ax, TE_CLOSED
        jne     .broken
        jmp     short .done
.out:   mov     dx, buf
        mov     cx, BUFSZ
        mov     bx, [fh]
        mov     ah, 0x3F
        int     0x21
        jc      .drop
        xchg    ax, cx
        jcxz    .done
        mov     bx, [data]
        mov     si, buf
        push    cx
        call    sendall
        pop     ax
        jc      .broken
        call    counted
        jmp     .out
.broken:
        call    say
        db      'ftp: data connection: ', 0
        call    neterr
        call    nl
.drop:  call    nodata
        jmp     .reply
.done:  mov     bx, [data]
        call    hangup
        mov     word [data], -1
        call    reply
        jc      .ret
        cmp     ax, 226
        je      .ok
        cmp     ax, 250
        jne     .ret
.ok:    mov     byte [failed], 0
        cmp     byte [dir], 0           ; how many, how long
        jne     .stats
        cmp     word [fh], 1
        je      .ret
.stats: mov     ax, [count]
        mov     dx, [count + 2]
        call    putdec
        call    say
        db      ' bytes ', 0
        mov     si, received
        cmp     byte [dir], 0
        je      .how
        mov     si, sent
.how:   call    puts
        call    say
        db      ' in ', 0
        call    ticks
        sub     ax, [t0]
        mov     dx, 10
        mul     dx
        mov     bx, 182
        div     bx
        xor     dx, dx
        mov     bx, 10
        div     bx
        push    dx
        call    putdecw
        mov     al, '.'
        call    putc
        pop     ax
        call    putdecw
        call    say
        db      ' secs', 13, 10, 0
.ret:   ret
.reply: mov     ax, 90                  ; (what the server says to it: 5 s)
        jmp     drain

; AX bytes more
counted:
        add     [count], ax
        adc     word [count + 2], 0
        ret

; The data connection, if there is one, reset
nodata: mov     bx, [data]
        cmp     bx, -1
        je      .ret
        call    drop
        mov     word [data], -1
.ret:   ret

; The decimal number at SI: AX, SI behind it
number: xor     ax, ax
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .ret
        mov     bh, 0
        mov     dx, 10
        mul     dx
        add     ax, bx
        inc     si
        jmp     .digit
.ret:   ret

; ---- the control connection ---------------------------------------------------

; The word SI, the argument DX (0: none) to the server, then its reply:
; AX = its code; carry if the connection is lost
sendcmd:
        mov     di, obuf
        call    copy
        or      dx, dx
        jz      .end
        mov     al, ' '
        stosb
        mov     si, dx
        call    copy
.end:   mov     ax, 0x0A0D
        stosw
        mov     cx, di
        mov     si, obuf
        sub     cx, si
        mov     bx, [ctl]
        call    sendall
        jc      lost
        ; fall through

; The server's reply, its lines shown: AX = its code, the last line at
; [line]; carry if the connection is lost
reply:  mov     bx, [ctl]
        call    getline
        jc      lost
        call    show
        mov     ax, [line]              ; the code, as it ends: "123 "
        mov     [code], ax
        mov     al, [line + 2]
        mov     [code + 2], al
        cmp     byte [line + 3], '-'
        jne     .code
.more:  mov     bx, [ctl]
        call    getline
        jc      lost
        call    show
        mov     ax, [line]
        cmp     ax, [code]
        jne     .more
        mov     al, [line + 2]
        cmp     al, [code + 2]
        jne     .more
        cmp     byte [line + 3], ' '
        jne     .more
.code:  mov     si, line
        call    number
        clc
        ret

; The line read, to the screen
show:   mov     si, line
        call    puts
        jmp     nl

; Replies, while they come within AX ticks
drain:  mov     [until], ax
        call    ticks
        add     [until], ax
.next:  call    ticks
        cmp     ax, [until]
        jae     .ret
        mov     ax, [lpos]              ; read, not yet taken?
        cmp     ax, [lend]
        jb      .reply
        mov     bx, [ctl]
        mov     ah, T_TSTATUS
        call    tsafe
        jc      .ret
        jcxz    .next
.reply: call    reply
        jnc     .next
.ret:   ret

; The control connection is gone
lost:   call    say
        db      'Connection closed by the server.', 13, 10, 0
        call    nodata
        mov     bx, [ctl]
        call    drop
        mov     word [ctl], -1
        mov     byte [failed], 1
        stc
        ret

; SI to DI, without its 0
copy:   lodsb
        or      al, al
        jz      .end
        stosb
        jmp     copy
.end:   ret

; ---- the input ----------------------------------------------------------------

; A line of the input to [inbuf], [inend] at its 0; carry at its end
readline:
        mov     di, inbuf
        cmp     byte [console], 0
        je      .file
        mov     dx, di                  ; the keyboard: a line at a time
        mov     cx, INSZ - 1
        xor     bx, bx
        mov     ah, 0x3F
        int     0x21
        jc      .eof
        or      ax, ax
        jz      .eof
        add     di, ax
        cmp     byte [inbuf], 0x1A      ; Ctrl-Z
        je      .eof
        jmp     short .end
.file:  mov     dx, di                  ; a file: a byte at a time
        mov     cx, 1
        xor     bx, bx
        mov     ah, 0x3F
        int     0x21
        jc      .eof
        or      ax, ax
        jz      .last
        mov     al, [di]
        cmp     al, 0x1A
        je      .last
        cmp     al, 10
        je      .shown
        cmp     di, inbuf + INSZ - 2
        jae     .file
        inc     di
        jmp     .file
.last:  cmp     di, inbuf               ; a last line without its end
        je      .eof
.shown: mov     byte [di], 0
        mov     si, inbuf               ; shown, as if typed
        cmp     byte [hide], 0
        jne     .nl
        call    puts
.nl:    call    nl
.end:   cmp     di, inbuf               ; without CR LF
        je      .zero
        cmp     byte [di - 1], 10
        je      .cut
        cmp     byte [di - 1], 13
        jne     .zero
.cut:   dec     di
        jmp     .end
.zero:  mov     byte [di], 0
        mov     [inend], di
        clc
        ret
.eof:   stc
        ret

; The password to [inbuf], not shown
readpass:
        cmp     byte [console], 0
        je      .file
        mov     di, inbuf
.key:   mov     ah, 8
        int     0x21
        cmp     al, 13
        je      .end
        cmp     al, 8
        je      .back
        cmp     di, inbuf + INSZ - 1
        jae     .key
        stosb
        jmp     .key
.back:  cmp     di, inbuf
        je      .key
        dec     di
        jmp     .key
.end:   mov     byte [di], 0
        call    nl
        clc
        ret
.file:  mov     byte [hide], 1          ; (not shown, though read as lines)
        call    readline
        mov     byte [hide], 0
        ret

; [inbuf] cut into words: [args - 2] the first, [argc] how many
split:  mov     si, inbuf
        mov     di, args - 2
        mov     byte [argc], 0
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        or      al, al
        jz      .ret
        cmp     byte [argc], NARGS + 1
        jae     .ret
        dec     si
        mov     ax, si
        stosw
        inc     byte [argc]
.word:  lodsb
        or      al, al
        jz      .ret
        cmp     al, ' '
        je      .cut
        cmp     al, 9
        jne     .word
.cut:   mov     byte [si - 1], 0
        jmp     .blank
.ret:   ret

        %include "net.inc"
        %include "conn.inc"

%macro command 3                        ; the name, what it needs, the server's
        db      %1, 0, %2               ; word (if one does it)
        dw      c_%3
%endmacro
cmds:   command 'open', N_ARG1, open
        dw      0
        command 'user', N_CONN | N_ARG1, user
        dw      0
        command 'ls', N_CONN, list
        dw      nlst
        command 'dir', N_CONN, list
        dw      list
        command 'cd', N_CONN | N_ARG1, simple
        dw      cwd
        command 'cdup', N_CONN, simple
        dw      cdup
        command 'pwd', N_CONN, simple
        dw      pwd
        command 'get', N_CONN | N_ARG1, get
        dw      0
        command 'put', N_CONN | N_ARG1, put
        dw      0
        command 'delete', N_CONN | N_ARG1, simple
        dw      dele
        command 'mkdir', N_CONN | N_ARG1, simple
        dw      mkd
        command 'rmdir', N_CONN | N_ARG1, simple
        dw      rmd
        command 'rename', N_CONN | N_ARG1 | N_ARG2, rename
        dw      0
        command 'binary', N_CONN, binary
        dw      binword
        command 'ascii', N_CONN, ascii
        dw      asciiword
        command 'quote', N_CONN | N_ARG1, quote
        dw      0
        command 'lcd', 0, lcd
        dw      0
        command 'close', N_CONN, close
        dw      0
        command 'bye', 0, bye
        dw      0
        command 'quit', 0, bye
        dw      0
        command 'help', 0, help
        dw      0
        command '?', 0, help
        dw      0
        db      0

user:   db      'USER', 0
pass:   db      'PASS', 0
type:   db      'TYPE', 0
binword:
        db      'I', 0
asciiword:
        db      'A', 0
nlst:   db      'NLST', 0
list:   db      'LIST', 0
cwd:    db      'CWD', 0
cdup:   db      'CDUP', 0
pwd:    db      'PWD', 0
dele:   db      'DELE', 0
mkd:    db      'MKD', 0
rmd:    db      'RMD', 0
rnfr:   db      'RNFR', 0
rnto:   db      'RNTO', 0
quit:   db      'QUIT', 0
pasv:   db      'PASV', 0
retr:   db      'RETR', 0
stor:   db      'STOR', 0
anon:   db      'anonymous', 0
received:
        db      'received', 0
sent:   db      'sent', 0

argp:   dw      0
tcpip:  dd      0
savesp: dw      0
ctl:    dw      -1
data:   dw      -1
fh:     dw      0
verb:   dw      0
arg:    dw      0
lname:  dw      0
inend:  dw      0
t0:     dw      0
count:  dd      0
ip:     dd      0                       ; the server, and its port
port:   dw      21
dip:    dd      0                       ; the data connection's
dport:  dw      0
code:   db      0, 0, 0
argc:   db      0
        dw      0                       ; (the command)
args:   times NARGS dw 0
noauto: db      0
console:
        db      0
failed: db      0
dir:    db      0
hide:   db      0
lopen:  db      0
bad:    db      0                       ; a command failed
until:  dw      0

bss     equ     $
hostname equ    bss + CONNBSS
inbuf   equ     hostname + 64
obuf    equ     inbuf + INSZ
buf     equ     obuf + INSZ + 80
