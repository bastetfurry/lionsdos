; SPDX-License-Identifier: GPL-3.0-only
; FIND: the lines of files that contain a string.
;
;   FIND [/V] [/C] [/N] [/I] "string" [[d:][path]file ...]
;
;   /V  the lines without the string     /C  only how many lines
;   /N  with their numbers               /I  upper and lower case alike
;
; As MS-DOS 5's FIND: without files it reads standard input. A line goes
; out as it was, with CR LF added where the text has none; a line longer
; than 4096 characters counts as several. ^Z ends a text. Wrong parameters
; give errorlevel 1.
        cpu     8086
        org     0x100

%define LINEMAX 2                       ; (lib.inc's getline: not used)
%define LINESIZE 4096
INSIZE  equ     2 * LINESIZE + 2048
OUTSIZE equ     2048
OPT_V   equ     1
OPT_C   equ     2
OPT_N   equ     4
OPT_I   equ     8

        %include "help.inc"
start:
        helpopt 'FIND', ' [/V] [/C] [/N] [/I] "text" [[d:][path]file ...]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        mov     si, 0x81                ; the command line ends with CR
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
        call    switches
        call    pattern
        call    foldinit
        test    byte [opts], OPT_I
        jz      .files
        mov     si, pat
        mov     cx, [patlen]
        mov     bx, foldtab
.fold:  jcxz    .files
        lodsb
        xlatb
        mov     [si - 1], al
        dec     cx
        jmp     .fold

.files: mov     si, [args]              ; the files, or standard input
.next:  call    skip
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .sw
        cmp     al, '"'
        je      .quoted
        call    onefile
        inc     byte [files]
        jmp     .next
.end:   cmp     byte [files], 0
        jne     done
        mov     word [inhandle], 0
        call    search
        jmp     short done
.sw:    inc     si                      ; (checked already)
        inc     si
        jmp     .next
.quoted:
        mov     si, m_format
        jmp     fatal

done:   call    flush
        mov     ax, 0x4C00
        int     0x21

; ---- the command line ----------------------------------------------------

; Check every switch first: /V /C /N /I, each alone
switches:
        mov     si, 0x81
.next:  lodsb
        cmp     al, 13
        je      .ret
        cmp     al, '"'
        je      .quote
        cmp     al, '='
        je      .keyword
        cmp     al, '/'
        jne     .next
        lodsb
        call    upper
        mov     ah, OPT_V
        cmp     al, 'V'
        je      .ok
        mov     ah, OPT_C
        cmp     al, 'C'
        je      .ok
        mov     ah, OPT_N
        cmp     al, 'N'
        je      .ok
        mov     ah, OPT_I
        cmp     al, 'I'
        jne     .bad
.ok:    mov     al, [si]                ; nothing may follow but a gap
        call    delim
        je      .set
        cmp     al, 13
        je      .set
        cmp     al, '/'
        je      .set
        cmp     al, '"'
        jne     .bad
.set:   or      [opts], ah
        jmp     .next
.quote: lodsb                           ; past a string
        cmp     al, 13
        je      .ret
        cmp     al, '"'
        jne     .quote
        jmp     .next
.ret:   ret
.bad:   mov     si, m_switch
        jmp     short usage
.keyword:
        mov     si, m_keyword
        jmp     short usage

; The string, in quotes, before any file. "" in it is one ".
pattern:
        mov     si, 0x81
.next:  call    skip
        cmp     al, '/'
        jne     .str
        inc     si
        inc     si
        jmp     .next
.str:   cmp     al, 13
        je      .missing
        cmp     al, '"'
        jne     .format
        inc     si
        mov     di, pat
.char:  lodsb
        cmp     al, 13
        je      .format
        cmp     al, '"'
        jne     .keep
        cmp     byte [si], '"'
        jne     .end
        inc     si
.keep:  stosb
        jmp     .char
.end:   sub     di, pat
        mov     [patlen], di
        mov     [args], si
        ret
.missing:
        mov     si, m_missing
        jmp     short usage
.format:
        mov     si, m_format

; "FIND: " and a message, errorlevel 1
usage:  push    si
        mov     si, m_find
        call    error
        pop     si
fatal:  call    error
        call    nlerr
        mov     ax, 0x4C01
        int     0x21

; SI past blanks; AL = the character there
skip:   mov     al, [si]
        call    delim
        jne     .ret
        inc     si
        jmp     skip
.ret:   ret

; ZF if AL parts words: blank, tab, comma, semicolon
delim:  cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, ';'
.ret:   ret

; ---- a file --------------------------------------------------------------

; The file named at SI (up to a gap, a switch or a quote)
onefile:
        mov     di, name
        mov     bx, foldtab
.char:  lodsb
        call    delim
        je      .end
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .end
        cmp     al, '"'
        je      .end
        xlatb                           ; shown in upper case
        stosb
        jmp     .char
.end:   dec     si
        mov     byte [di], 0
        push    si
        mov     ax, 0x3D00
        mov     dx, name
        int     0x21
        jc      .cannot
        mov     [inhandle], ax
        mov     si, m_head
        call    puts
        mov     si, name
        call    puts
        test    byte [opts], OPT_C
        jnz     .search
        call    nl
.search:
        call    search
        mov     ah, 0x3E
        mov     bx, [inhandle]
        int     0x21
        pop     si
        ret
.cannot:
        mov     si, m_notfound
        cmp     ax, 5
        jne     .say
        mov     si, m_denied
.say:   call    error
        mov     si, name
        call    error
        call    nlerr
        pop     si
        ret

; The lines of [inhandle] that are wanted, or how many there are
search: call    newinput
        xor     ax, ax
        mov     [count], ax
        mov     [count + 2], ax
        mov     [number], ax
        mov     [number + 2], ax
.line:  call    nextline
        jc      .end
        add     word [number], 1
        adc     word [number + 2], 0
        push    ax
        push    si
        push    cx
        test    byte [opts], OPT_I
        jz      .look
        call    foldline
.look:  call    contains
        pop     cx
        pop     si
        pop     ax
        lahf                            ; ZF: found; /V turns it round
        test    byte [opts], OPT_V
        jz      .which
        xor     ah, 0x40
.which: sahf
        jne     .line
        add     word [count], 1
        adc     word [count + 2], 0
        test    byte [opts], OPT_C
        jnz     .line
        test    byte [opts], OPT_N
        jz      .show
        push    ax
        mov     al, '['
        call    putc
        mov     ax, [number]
        mov     dx, [number + 2]
        call    putnum
        mov     al, ']'
        call    putc
        pop     ax
.show:  push    ax
        call    write
        pop     ax
        cmp     al, 10
        je      .line
        call    nl
        jmp     .line
.end:   test    byte [opts], OPT_C
        jz      .ret
        cmp     word [inhandle], 0
        je      .count
        mov     al, ':'
        call    putc
        mov     al, ' '
        call    putc
.count: mov     ax, [count]
        mov     dx, [count + 2]
        call    putnum
        call    nl
.ret:   ret

putnum: push    cx                      ; DX:AX
        xor     cx, cx
        call    putdec
        pop     cx
        ret

; ---- output: standard output through outbuf, errors to standard error ----

%define NO_PUTC
putc:   push    di                      ; AL
        mov     di, [outp]
        mov     [di], al
        inc     di
        mov     [outp], di
        cmp     di, outbuf + OUTSIZE
        pop     di
        jae     flush
        ret

; SI, CX to standard output
write:  mov     di, [outp]
        mov     ax, outbuf + OUTSIZE
        sub     ax, di
        cmp     cx, ax
        ja      .big
        rep     movsb
        mov     [outp], di
        ret
.big:   call    flush
        cmp     cx, OUTSIZE
        jb      write
        mov     dx, si
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        ret

flush:  push    ax
        push    bx
        push    cx
        push    dx
        mov     dx, outbuf
        mov     cx, [outp]
        sub     cx, dx
        jz      .ret
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        mov     word [outp], outbuf
.ret:   pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; SI (ends with 0) to standard error, after what waits for standard output
error:  call    flush
        push    si
        mov     dx, si
.end:   lodsb
        or      al, al
        jnz     .end
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        pop     si
        ret
nlerr:  mov     si, m_crlf
        jmp     error

%include "lib.inc"
%include "lines.inc"

m_find:     db 'FIND: ', 0
m_switch:   db 'Invalid switch', 0
m_keyword:  db 'Invalid keyword', 0
m_missing:  db 'Required parameter missing', 0
m_format:   db 'Parameter format not correct', 0
m_notfound: db 'File not found - ', 0
m_denied:   db 'Access denied  - ', 0
m_head:     db 13, 10, '---------- ', 0
m_crlf:     db 13, 10, 0

        align   2
bss:
        absolute bss
opts:           resb 1
files:          resb 1
ineof:          resb 1
patlen:         resw 1
args:           resw 1
outp:           resw 1
inhandle:       resw 1
lp:             resw 1
le:             resw 1
count:          resw 2
number:         resw 2
casemap:        resw 2
numbuf:         resb 11
numend:         resb 1
linebuf:        resb LINEMAX + 3
pat:            resb 128
name:           resb 128
bss_end:
foldtab:        resb 256
outbuf:         resb OUTSIZE
folded:         resb LINESIZE
inbuf:          resb INSIZE

disk:           resb 1                  ; (lib.inc's sectors: not used)
s_cmd:          resb 1
spt:            resw 1
heads:          resw 1
dmabuf:         resw 1
dmabufs:        resw 1
