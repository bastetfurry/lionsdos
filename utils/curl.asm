; SPDX-License-Identifier: GPL-3.0-only
; CURL: what a URL holds, from a web server, as Unix's curl. Ours, not in
; MS-DOS; it needs TCPIP.KMD.
;
;   CURL [-s] [-f] [-i | -I] [-L] [-o file | -O] [-H header]... URL
;
; http:// here; https:// goes to CURLS.EXE (netc/curls.c: TLS, in C),
; beside CURL.COM, with the same command line. It asks as HTTP/1.0, so
; that the server sends the body as it is and closes after it. The body
; goes to the standard output, or to a file: -o names it, -O takes the
; URL's last part. -s: no meter of the bytes; -f: no body when the server
; says no (400 and up), errorlevel 22; -i: the server's header lines
; first; -I: only those (HEAD); -L: where the server sends us, up to 20
; times; -H: a header line of ours, up to 4.
;
; Errorlevels are curl's, so a batch file can tell what went wrong: 1 not
; http, 2 bad usage or no TCPIP.KMD, 3 a bad URL, 6 an unknown host, 7 no
; connection, 8 not HTTP, 18 less than the server said, 22 (-f), 23 the
; file, 28 nothing came for 60 seconds, 42 Esc or Ctrl-C, 47 sent on too
; often, 52 nothing came at all, 55 and 56 the connection broke. Unlike
; curl's, a file that is not complete is deleted.

        cpu     8086
        org     0x100

%define STDERR
MAXHDR  equ     4
MAXREDIR equ    20
BUFSZ   equ     2048
O_S     equ     1
O_F     equ     2
O_I     equ     4                       ; -i
O_HEAD  equ     8                       ; -I
O_L     equ     16

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'CURL', ' [-sfiILkv] [-o file | -O] [-H header] URL'
        cld
        push    ds
        pop     es
        mov     si, 0x80                ; the command line, as it came (for
        mov     di, tail                ; CURLS.EXE)
        mov     cx, 64
        rep     movsw
        mov     word [argp], 0
.arg:   call    nextarg
        jc      .done
        cmp     byte [si], '-'
        jne     .url
        inc     si
        cmp     byte [si], 0
        je      usage
.flag:  lodsb
        or      al, al
        jz      .arg
        mov     di, flags
        mov     cx, 7
        repne   scasb
        jne     .other
        mov     al, [di + 6]
        or      [opts], al
        jmp     .flag
.other: cmp     al, 'O'
        jne     .o
        mov     byte [remote], 1
        jmp     .flag
.o:     cmp     al, 'o'
        je      .file
        cmp     al, 'H'
        jne     usage
        call    .value
        mov     bx, [nhdr]
        cmp     bx, MAXHDR * 2
        jae     usage
        mov     [bx + hdrs], si
        inc     word [nhdr]
        inc     word [nhdr]
        jmp     .arg
.file:  call    .value
        mov     [outname], si
        jmp     .arg
.value: cmp     byte [si], 0            ; -ofile, or -o file
        jne     .ret
        call    nextarg
        jc      usage
.ret:   ret
.url:   cmp     word [url], 0
        jne     usage
        mov     [url], si
        jmp     .arg
.done:  mov     si, [url]
        or      si, si
        jz      usage
        call    tcpfind
        jc      fail
        call    conninit
        mov     si, [url]
        call    parse
        cmp     word [outname], 0
        jne     fetch
        cmp     byte [remote], 0
        je      fetch
        call    lastpart
        jmp     short fetch

usage:  call    say
        db      'Usage: CURL [-sfiIL] [-o file | -O] [-H header] URL', 13, 10, 0
fail:   mov     ax, 0x4C02
        int     0x21

; ---- one request --------------------------------------------------------------

fetch:  mov     si, host
        mov     di, ip
        mov     ah, T_RESOLVE
        tcall
        jnc     .ask
        mov     al, 6
        call    cerr
        call    say
        db      'Could not resolve host: ', 0
        mov     si, host
        call    puts
        jmp     quit
.ask:   call    request
        mov     si, ip
        call    connect
        jnc     .sent
        push    ax
        mov     al, 7
        call    cerr
        call    say
        db      'Failed to connect to ', 0
        mov     si, host
        call    puts
        call    say
        db      ' port ', 0
        mov     ax, [port]
        call    putdecw
        call    say
        db      ': ', 0
        pop     ax
        call    neterr
        jmp     quit
.sent:  mov     [handle], ax
        xchg    ax, bx
        call    lclear
        mov     si, sbuf
        mov     cx, [reqlen]
        call    sendall
        jnc     status
        mov     al, 55
        call    cerr
        call    say
        db      'Failed sending data to the peer', 0
        jmp     quit

; The status line: [code]
status: call    getline
        jnc     .line
        cmp     ax, TE_CLOSED
        jne     broken
        mov     al, 52
        call    cerr
        call    say
        db      'Empty reply from server', 0
        jmp     quit
.line:  mov     si, line
        mov     di, req1 + 1            ; "HTTP/"
        mov     cx, 5
        repe    cmpsb
        jne     .weird
.skip:  lodsb                           ; past the version
        cmp     al, ' '
        ja      .skip
        jne     .weird
        xor     bx, bx
        mov     cx, 3
.digit: lodsb
        sub     al, '0'
        cmp     al, 9
        ja      .weird
        cbw
        xchg    ax, bx
        mov     dx, 10
        mul     dx
        add     bx, ax
        loop    .digit
        mov     [code], bx
        test    byte [opts], O_F
        jz      .keep
        cmp     bx, 400
        jb      .keep
        mov     al, 22
        call    cerr
        call    say
        db      'The requested URL returned error: ', 0
        xchg    ax, bx
        call    putdecw
        jmp     quit
.weird: mov     al, 8
        call    cerr
        call    say
        db      'Weird server reply', 0
        jmp     quit
.keep:  call    follow                  ; an answer we pass on?
        jc      headers
        call    openout
        call    header
        ; fall through

; The header lines, up to the empty one
headers:
        mov     bx, [handle]
        call    getline
        jc      broken
        cmp     byte [line], 0
        je      .end
        call    header
        mov     si, lenkey
        call    named
        jne     .loc
        call    getnum32
        jc      headers
        mov     [length], ax
        mov     [length + 2], dx
        mov     byte [haslen], 1
        jmp     headers
.loc:   mov     si, lockey
        call    named
        jne     headers
        mov     di, locbuf
        mov     cx, 255
.copy:  lodsb
        stosb
        or      al, al
        loopnz  .copy
        mov     byte [di], 0
        jmp     headers
.end:   call    header
        call    follow
        jc      redirect
        test    byte [opts], O_HEAD
        jnz     done
        ; fall through

; What came after the header lines, then all the rest
body:   mov     si, [lpos]
        mov     cx, [lend]
        sub     cx, si
        call    write
.next:  call    whole
        jnc     done
        mov     bx, [handle]
        mov     di, rbuf
        mov     cx, BUFSZ
        call    recv
        jc      .end
        mov     si, rbuf
        call    write
        jmp     .next
.end:   cmp     ax, TE_CLOSED
        jne     broken
        call    whole
        jnc     done
        mov     al, 18
        call    cerr
        call    say
        db      'transfer closed with outstanding read data remaining', 0
        jmp     quit

done:   call    meter
        mov     bx, [handle]
        call    hangup
        mov     al, 0
        jmp     short close

; The connection broke, AX why
broken: mov     bl, 28
        cmp     ax, TE_TIMEOUT
        je      .say
        mov     bl, 56
.say:   push    ax
        mov     al, bl
        call    cerr
        pop     ax
        call    neterr
        ; fall through

; Ends with the errorlevel cerr was given, a file not complete deleted
quit:   call    nl
        call    dropall
        mov     al, [exit]
        ; fall through

close:  push    ax
        cmp     byte [created], 0
        je      .exit
        mov     bx, [outh]
        mov     ah, 0x3E
        int     0x21
        pop     ax
        push    ax
        or      al, al
        jz      .exit
        mov     dx, [outname]
        mov     ah, 0x41
        int     0x21
.exit:  pop     ax
        mov     ah, 0x4C
        int     0x21

; Esc, Ctrl-C (from conn.inc)
abort:  mov     al, 42
        call    cerr
        call    say
        db      'Interrupted', 0
        jmp     quit

; "curl: (AL) "; keeps AX
cerr:   call    meter
        mov     [exit], al
        push    ax
        call    say
        db      'curl: (', 0
        mov     ah, 0
        call    putdecw
        call    say
        db      ') ', 0
        pop     ax
        ret

; ---- the parts --------------------------------------------------------------

; The request to [sbuf], [reqlen] bytes
request:
        mov     di, sbuf
        mov     si, get
        test    byte [opts], O_HEAD
        jz      .verb
        mov     si, head
.verb:  call    copy
        mov     si, path
        call    copy
        mov     si, req1
        call    copy
        mov     si, host
        call    copy
        mov     ax, [port]
        cmp     ax, 80
        je      .agent
        mov     byte [di], ':'
        inc     di
        call    todec
.agent: mov     si, req2
        call    copy
        xor     bx, bx
.hdr:   cmp     bx, [nhdr]
        jae     .end
        mov     si, [bx + hdrs]
        call    copy
        call    crlf
        inc     bx
        inc     bx
        jmp     .hdr
.end:   call    crlf
        sub     di, sbuf
        mov     [reqlen], di
        ret

crlf:   mov     ax, 0x0A0D
        stosw
        ret

; SI to DI, without its 0
copy:   lodsb
        or      al, al
        jz      .end
        stosb
        jmp     copy
.end:   ret

; AX in decimal to DI
todec:  xor     dx, dx
        mov     cx, 10
        div     cx
        push    dx
        or      ax, ax
        jz      .put
        call    todec
.put:   pop     ax
        add     al, '0'
        stosb
        ret

; Carry if this answer is one -L follows: [code] 301, 302, 303, 307, 308
follow: test    byte [opts], O_L
        jz      .no
        mov     ax, [code]
        sub     ax, 301
        cmp     ax, 3
        jb      .yes
        sub     ax, 6
        cmp     ax, 2
        jb      .yes
.no:    clc
        ret
.yes:   stc
        ret

; There, if the server said where
redirect:
        cmp     byte [locbuf], 0
        je      body
        mov     bx, [handle]
        call    drop
        inc     byte [redirs]
        cmp     byte [redirs], MAXREDIR
        jbe     .go
        mov     al, 47
        call    cerr
        call    say
        db      'Maximum (20) redirects followed', 0
        jmp     quit
.go:    mov     si, locbuf
        cmp     byte [si], '/'
        jne     .url
        mov     di, path                ; on the same server
        call    copyz
        jmp     short .again
.url:   call    scheme
        jnc     .full
        mov     di, path                ; beside this one
        mov     cx, 0x7FFF
        mov     al, 0
        repne   scasb
.back:  dec     di
        cmp     byte [di], '/'
        jne     .back
        inc     di
        mov     si, locbuf
        call    copyz
        jmp     short .again
.full:  mov     si, locbuf
        call    parse
.again: mov     byte [haslen], 0
        mov     byte [locbuf], 0
        jmp     fetch

; SI to DI, with its 0, up to the end of the path's room
copyz:  lodsb
        stosb
        or      al, al
        jz      .ret
        cmp     di, path + 255
        jb      copyz
        mov     byte [di], 0
.ret:   ret

; The output: the file to create, or the standard output. The meter only
; if that is not the screen
openout:
        mov     bx, 1
        mov     dx, [outname]
        or      dx, dx
        jz      .meter
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jnc     .made
        mov     al, 23
        call    cerr
        call    say
        db      'Failed to open the output file', 0
        jmp     quit
.made:  xchg    ax, bx
        mov     byte [created], 1
.meter: mov     [outh], bx
        test    byte [opts], O_S
        jnz     .ret
        mov     ax, 0x4400
        int     0x21
        test    dl, 0x80
        jnz     .ret
        mov     byte [metered], 1
.ret:   ret

; The header line at [line] to the output, if it is wanted
header: test    byte [opts], O_I | O_HEAD
        jz      .ret
        cmp     byte [created], 0       ; (only once the output is chosen)
        jne     .out
        cmp     word [outh], 0
        je      .ret
.out:   mov     si, line
        mov     di, si
        mov     cx, -1
        mov     al, 0
        repne   scasb
        mov     word [di - 1], 0x0A0D
        not     cx
        inc     cx
        jmp     short output
.ret:   ret

; CX bytes at SI to the output, no more than the server said there are
write:  jcxz    .ret
        cmp     byte [haslen], 0
        je      .all
        mov     ax, [length]            ; what is left of it
        mov     dx, [length + 2]
        sub     ax, [count]
        sbb     dx, [count + 2]
        jnz     .all
        cmp     cx, ax
        jbe     .all
        mov     cx, ax
.all:   call    output
        add     [count], cx
        adc     word [count + 2], 0
        cmp     byte [metered], 0
        je      .ret
        mov     al, 13
        call    putc
        call    counts
.ret:   ret

; CX bytes at SI to the output; keeps CX
output: jcxz    .ret
        mov     dx, si
        mov     bx, [outh]
        mov     ah, 0x40
        int     0x21
        jc      .bad
        cmp     ax, cx
        jne     .bad
.ret:   ret
.bad:   mov     al, 23
        call    cerr
        call    say
        db      'Failure writing output to destination', 0
        jmp     quit

; "n bytes", or "n of m bytes"
counts: mov     ax, [count]
        mov     dx, [count + 2]
        call    putdec
        cmp     byte [haslen], 0
        je      .bytes
        call    say
        db      ' of ', 0
        mov     ax, [length]
        mov     dx, [length + 2]
        call    putdec
.bytes: call    say
        db      ' bytes', 0
        ret

; The meter's line ends; keeps AX
meter:  cmp     byte [metered], 0
        je      .ret
        mov     byte [metered], 0
        call    nl
.ret:   ret

; Carry while the server has more to send, as it said
whole:  cmp     byte [haslen], 0
        stc
        je      .ret
        mov     ax, [count]
        mov     dx, [count + 2]
        sub     ax, [length]
        sbb     dx, [length + 2]        ; (carry: less)
.ret:   ret

; Is [line] the header SI (lower case, with its colon)? ZF, and SI behind
; it and the blanks
named:  mov     di, line
.next:  lodsb
        or      al, al
        jz      .yes
        mov     ah, [di]
        inc     di
        or      ah, 0x20
        cmp     al, ah
        je      .next
        ret
.yes:   mov     si, di
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        dec     si
        cmp     al, al
        ret

; The decimal number at SI: DX:AX; carry if there is none
getnum32:
        xor     ax, ax
        xor     dx, dx
        xor     cx, cx
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .end
        inc     si
        inc     cx
        push    bx
        mov     bx, dx                  ; DX:AX * 10
        shl     ax, 1
        rcl     bx, 1
        mov     dx, ax
        mov     di, bx
        shl     ax, 1
        rcl     bx, 1
        shl     ax, 1
        rcl     bx, 1
        add     ax, dx
        adc     bx, di
        mov     dx, bx
        pop     bx
        mov     bh, 0
        add     ax, bx
        adc     dx, 0
        jmp     .digit
.end:   cmp     cx, 1
        ret

; ---- the URL ----------------------------------------------------------------

; Does SI begin with a scheme, as http:? Carry if not; else SI behind
; "://", and http's or not as the ZF
scheme: mov     di, si
.next:  lodsb
        cmp     al, ':'
        je      .colon
        or      al, al
        jz      .no
        cmp     al, '/'
        jne     .next
.no:    mov     si, di
        stc
        ret
.colon: cmp     word [si], '//'
        jne     .no
        inc     si
        inc     si
        push    si
        mov     cx, si
        sub     cx, di
        cmp     cx, 7                   ; "http://"
        jne     .other
        mov     si, http
.cmp:   mov     al, [di]
        or      al, 0x20
        cmp     al, [si]
        jne     .other
        inc     si
        inc     di
        cmp     byte [si], 0
        jne     .cmp
.other: pop     si
        clc
        ret

; The URL at SI to [host], [port], [path]; ends the program if it is bad
parse:  push    si
        call    scheme
        jc      .host
        je      .http
        pop     di
        mov     ax, si                  ; https: CURLS.EXE does it
        sub     ax, di
        cmp     ax, 8
        jne     .other
        mov     ax, [di]
        or      ax, 0x2020
        cmp     ax, 'ht'
        jne     .other
        mov     ax, [di + 2]
        or      ax, 0x2020
        cmp     ax, 'tp'
        jne     .other
        mov     al, [di + 4]
        or      al, 0x20
        cmp     al, 's'
        je      handoff
.other: mov     al, 1
        call    cerr
        call    say
        db      'Protocol "', 0
.name:  mov     al, [di]
        inc     di
        cmp     al, ':'
        je      .not
        call    putc
        jmp     .name
.not:   call    say
        db      '" not supported', 0
        jmp     quit
.http:  pop     ax
        push    si
.host:  pop     si
        mov     di, host
        mov     cx, 63
.hchar: lodsb
        call    .stop
        je      .hend
        stosb
        loop    .hchar
        jmp     short .bad
.hend:  mov     byte [di], 0
        cmp     di, host
        je      .bad
        mov     word [port], 80
        cmp     al, ':'
        jne     .path
        xor     bx, bx
.digit: lodsb
        sub     al, '0'
        cmp     al, 9
        ja      .pend
        cbw
        xchg    ax, bx
        mov     dx, 10
        mul     dx
        jc      .bad
        add     bx, ax
        jc      .bad
        jmp     .digit
.pend:  add     al, '0'
        or      bx, bx
        jz      .bad
        mov     [port], bx
        call    .stop
        jne     .bad
.path:  dec     si
        mov     di, path
        mov     byte [di], '/'
        cmp     al, '/'
        je      .pchar
        inc     di
.pchar: lodsb
        cmp     al, '#'
        je      .pend2
        cmp     al, ' '
        jbe     .pend2
        stosb
        cmp     di, path + 255
        jb      .pchar
.bad:   mov     al, 3
        call    cerr
        call    say
        db      'URL rejected: Malformed input', 0
        jmp     quit
.pend2: cmp     di, path
        jne     .zero
        inc     di
.zero:  mov     byte [di], 0
        ret
.stop:  cmp     al, ':'                 ; ZF: the host ends at AL
        je      .ret
        cmp     al, '/'
        je      .ret
        cmp     al, '?'
        je      .ret
        cmp     al, '#'
        je      .ret
        cmp     al, 0
.ret:   ret

; https: CURLS.EXE, beside us, with our command line as it came; its
; errorlevel is ours
handoff:
        call    dropall                 ; (a redirect's connection)
        mov     sp, stacktop
        mov     bx, (stacktop - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A                ; (ES: our PSP)
        int     0x21
        mov     ax, [0x2C]              ; our path, behind the environment
        push    ds
        mov     ds, ax
        xor     si, si
.scan:  cmp     word [si], 0
        je      .found
        inc     si
        jmp     .scan
.found: add     si, 4
        mov     di, exepath
        mov     bx, di
.copy:  lodsb
        stosb
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        jne     .end
.part:  mov     bx, di
.end:   or      al, al
        jnz     .copy
        pop     ds
        mov     di, bx
        mov     si, curls
        mov     cx, curls_len
        rep     movsb
        mov     [pblock + 4], cs
        mov     [pblock + 8], cs
        mov     [pblock + 12], cs
        mov     [cs:savesp], sp
        mov     dx, exepath
        mov     bx, pblock
        mov     ax, 0x4B00
        int     0x21
        cli                             ; (DOS 2 lost them)
        mov     ax, cs
        mov     ss, ax
        mov     sp, [cs:savesp]
        sti
        mov     ds, ax
        mov     es, ax
        jc      .none
        mov     ah, 0x4D
        int     0x21
        mov     ah, 0x4C
        int     0x21
.none:  mov     al, 1
        call    cerr
        call    say
        db      'https needs CURLS.EXE beside CURL.COM', 0
        jmp     quit

; -O: [outname] = the path's last part, without the query
lastpart:
        mov     si, path
        mov     di, fname
.next:  lodsb
        cmp     al, '/'
        jne     .char
        mov     di, fname
        jmp     .next
.char:  cmp     al, '?'
        je      .end
        or      al, al
        jz      .end
        cmp     di, fname + 63
        jae     .next
        stosb
        jmp     .next
.end:   mov     byte [di], 0
        cmp     di, fname
        je      .none
        mov     word [outname], fname
        ret
.none:  mov     al, 23
        call    cerr
        call    say
        db      'Remote file name has no length', 0
        jmp     quit

        %include "net.inc"
        %include "conn.inc"

curls:  db      'CURLS.EXE', 0
curls_len equ   $ - curls
pblock: dw      0, tail, 0, 0x5C, 0, 0x6C, 0    ; (the segments: handoff)
savesp: dw      0
flags:  db      'sfiILkv'               ; (-k -v: CURLS.EXE's, for https)
        db      O_S, O_F, O_I, O_HEAD, O_L, 0, 0
http:   db      'http://', 0
get:    db      'GET ', 0
head:   db      'HEAD ', 0
req1:   db      ' HTTP/1.0', 13, 10, 'Host: ', 0
req2:   db      13, 10, 'User-Agent: curl/LionsDOS', 13, 10
        db      'Accept: */*', 13, 10, 0
lenkey: db      'content-length:', 0
lockey: db      'location:', 0

argp:   dw      0
tcpip:  dd      0
url:    dw      0
outname:
        dw      0
outh:   dw      0
nhdr:   dw      0
hdrs:   times MAXHDR dw 0
handle: dw      0
code:   dw      0
reqlen: dw      0
count:  dd      0
length: dd      0
ip:     dd      0                       ; (connect: the port behind it)
port:   dw      80
opts:   db      0
remote: db      0
created:
        db      0
metered:
        db      0
haslen: db      0
redirs: db      0
exit:   db      0

bss     equ     $
host    equ     bss + CONNBSS
path    equ     host + 64
locbuf  equ     path + 256
fname   equ     locbuf + 256
sbuf    equ     fname + 64
rbuf    equ     sbuf + 1024
tail    equ     rbuf + BUFSZ            ; the command line, 128 bytes
exepath equ     tail + 128
stacktop equ    exepath + 128 + 512
