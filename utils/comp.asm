; SPDX-License-Identifier: GPL-3.0-only
; COMP: compare files byte by byte.
;
;   COMP [file1] [file2] [/D] [/A] [/L] [/N=n] [/C]
;
;   /D  differences in decimal      /A  as characters
;   /L  line numbers, not offsets   /N=n  only the first n lines
;   /C  capitals and small letters alike
;
; As MS-DOS 5's COMP: it asks for what is missing, file1 may have wildcards
; and file2 be a directory or a pattern like *.BAK, it stops after 10
; differences, and at the end asks whether to compare more files.
        cpu     8086
        org     0x100

O_A     equ     1
O_C     equ     2
O_D     equ     4
O_L     equ     8
CHUNK   equ     16384
OUTSIZE equ     128

        %include "help.inc"
start:
        helpopt 'COMP', ' [file1] [file2] [/D] [/A] [/L] [/N=n] [/C]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
        call    parse

again:  mov     byte [asked], 0
        mov     di, name1
        mov     dx, m_first
        call    askname
        mov     di, name2
        mov     dx, m_second
        call    askname
        cmp     byte [asked], 0
        je      .go
.option:
        mov     dx, m_option            ; options, until an empty line
        call    readline
        cmp     byte [si], 13
        je      .go
        call    parse
        jmp     .option
.go:    call    compare
.more:  mov     dx, m_more              ; more?
        call    errsz
        call    key
        and     al, 0xDF
        cmp     al, 'N'
        je      exit
        cmp     al, 'Y'
        jne     .more
        xor     ax, ax
        mov     [name1], al
        mov     [name2], al
        jmp     again

; One key and Enter, as MS-DOS's COMP: echoed to standard error
key:    call    stdeof
        mov     byte [keych], 0
.get:   mov     ah, 8
        int     0x21
        cmp     al, 13
        je      .enter
        mov     dx, m_rubout
        cmp     al, 8
        je      .erase
        cmp     byte [keych], 0
        jne     .get
        mov     [keych], al
        mov     dx, keych
        jmp     short .show
.erase: cmp     byte [keych], 0
        je      .get
        mov     byte [keych], 0
.show:  call    errsz
        jmp     .get
.enter: mov     dx, m_crlf
        call    errsz
        mov     al, [keych]
        ret

; Input from a file at its end: no answer will come (DOS would wait for
; one), so the end, as MS-DOS's COMP, errorlevel 34
stdeof: mov     ax, 0x4400
        xor     bx, bx
        int     0x21
        test    dl, 0x80
        jnz     .ret
        mov     ax, 0x4406
        int     0x21
        or      al, al
        jnz     .ret
        mov     si, m_eof
        call    puts
        call    nl
        mov     al, 34
        jmp     exital
.ret:   ret

syntax: mov     si, m_syntax
        call    puts
        call    nl
exit0:  xor     al, al
exital: push    ax
        call    flush
        pop     ax
        mov     ah, 0x4C
        int     0x21
exit:   jmp     exit0

; ---- the command line and the answers --------------------------------------

; Names and switches from SI (ends with CR)
parse:  call    skip
        cmp     al, 13
        je      .ret
        mov     dx, si                  ; the item: up to a blank
.end:   inc     si
        mov     al, [si]
        cmp     al, ' '
        je      .item
        cmp     al, 9
        je      .item
        cmp     al, 13
        jne     .end
.item:  mov     bx, dx
        cmp     byte [bx], '/'
        je      .switch
        mov     di, name1               ; a name: the first free place
        cmp     byte [di], 0
        je      .name
        mov     di, name2
        cmp     byte [di], 0
        jne     syntax
.name:  mov     al, [bx]
        call    upper
        stosb
        inc     bx
        cmp     bx, si
        jb      .name
        mov     byte [di], 0
        jmp     parse
.switch:
        mov     cx, si
        sub     cx, dx
        mov     al, [bx + 1]
        call    upper
        mov     ah, O_A
        cmp     al, 'A'
        je      .flag
        mov     ah, O_C
        cmp     al, 'C'
        je      .flag
        mov     ah, O_D
        cmp     al, 'D'
        je      .flag
        mov     ah, O_L
        cmp     al, 'L'
        je      .flag
        cmp     al, 'N'
        jne     .bad
        cmp     cx, 2
        je      .format
        cmp     byte [bx + 2], '='
        jne     .bad
        add     bx, 3                   ; /N=n
        xor     ax, ax
.digit: cmp     bx, si
        je      .number
        mov     cl, [bx]
        sub     cl, '0'
        cmp     cl, 9
        ja      .format
        push    dx
        mov     dx, 10
        mul     dx
        pop     dx
        xor     ch, ch
        add     ax, cx
        inc     bx
        jmp     .digit
.number:
        mov     [lines], ax
        jmp     parse
.format:
        push    si
        mov     si, m_format
        call    puts
        call    nl
        pop     si
        jmp     parse
.flag:  cmp     cx, 2
        jne     .bad
        or      [opts], ah
        jmp     parse
.bad:   push    cx
        push    dx
        mov     si, m_switch
        call    puts
        pop     si
        pop     cx
.show:  lodsb
        call    putc
        loop    .show
        call    nl
        mov     al, 1
        jmp     exital
.ret:   ret

; Ask for the name at DI if there is none; DX: the question
askname:
        cmp     byte [di], 0
        jne     .ret
        mov     byte [asked], 1
        push    di
        call    readline
        call    skip
        pop     di
.copy:  lodsb
        cmp     al, ' '
        jbe     .end
        call    upper
        stosb
        jmp     .copy
.end:   mov     byte [di], 0
.ret:   ret

; The question DX to standard error, then a line: SI, ends with CR
readline:
        mov     byte [line], 80
        call    errsz
        call    stdeof
        mov     dx, line
        mov     ah, 0x0A
        int     0x21
        call    errnl
        mov     si, line + 2
        ret

; ---- comparing -------------------------------------------------------------

compare:
        mov     si, name1               ; a directory: the name of file2 in it
        call    wild
        je      .files
        call    isdir
        jne     .files
        mov     si, name2
        call    filepart
        mov     di, name1
        call    append
.files: mov     dx, dta1
        mov     ah, 0x1A
        int     0x21
        mov     dx, name1
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        jnc     .each
        mov     si, name1
        jmp     cannot
.each:  call    fullname
        call    target
        mov     si, m_comparing
        call    puts
        mov     si, full1
        call    puts
        mov     si, m_and
        call    puts
        mov     si, full2
        call    puts
        mov     si, m_dots
        call    puts
        call    nl
        call    files
        mov     dx, dta1
        mov     ah, 0x1A
        int     0x21
        mov     ah, 0x4F
        int     0x21
        jnc     .each
        ret

; full2 for the file found: file2, its pattern filled in, or a name in
; directory file2
target: call    fulltwo
        mov     si, name2
        call    wild
        je      .ret
        cmp     byte [di - 2], '\'
        je      .ret
        call    isdir
        jne     .ret
        mov     si, dta1 + 0x1E
        mov     di, full2
        jmp     append
.ret:   ret

; Compare full1 and full2
files:  mov     dx, full1
        call    open
        jc      .cannot1
        mov     [h1], ax
        mov     dx, full2
        call    open
        jc      .cannot2
        mov     [h2], ax
        xor     ax, ax
        mov     [errors], ax
        mov     [offset], ax
        mov     [offset + 2], ax
        mov     [left1], ax             ; nothing read yet
        mov     [left2], ax
        inc     ax
        mov     [lineno], ax
        cmp     word [lines], 0
        jne     .loop
        mov     bx, [h1]                ; sizes
        call    size
        push    dx
        push    ax
        mov     bx, [h2]
        call    size
        pop     bx
        pop     cx
        cmp     ax, bx
        jne     .sizes
        cmp     dx, cx
        je      .loop
.sizes: mov     si, m_sizes
        call    puts
        call    nl
        call    nl
        jmp     .close
.loop:  mov     cx, [left1]             ; what both buffers have: alike
        cmp     cx, [left2]             ; up to where?
        jb      .min
        mov     cx, [left2]
.min:   jcxz    .one
        mov     si, [left1 + 2]
        mov     di, [left2 + 2]
        mov     ax, cx
        repe    cmpsb
        je      .span
        inc     cx                      ; (the one that differs)
.span:  sub     ax, cx
        push    cx
        call    advance
        pop     cx
        jc      .end
        jcxz    .loop
.one:   call    byte1                   ; the next pair, one by one
        jc      .end1
        mov     dl, al
        call    byte2
        jc      .end2
        mov     dh, al
        mov     ax, dx
        test    byte [opts], O_C
        jz      .case
        call    upper
        xchg    al, ah
        call    upper
.case:  cmp     al, ah
        je      .same
        push    dx                      ; (DL: is it a line's end)
        call    report
        pop     dx
        cmp     word [errors], 10
        jae     .ten
.same:  add     word [offset], 1
        adc     word [offset + 2], 0
        cmp     dl, 10
        jne     .loop
        inc     word [lineno]           ; a line ends
        mov     ax, [lines]
        or      ax, ax
        jz      .loop
        cmp     [lineno], ax
        jbe     .loop
        jmp     short .end
.end1:  call    byte2                   ; file1 has ended: file2 too?
        jc      .end
        mov     al, '1'
        jmp     short .short
.end2:  mov     al, '2'
.short: cmp     word [lines], 0
        je      .end
        mov     [m_only + 4], al        ; /N: one has fewer lines
        call    crnl
        mov     si, m_only
        call    puts
        mov     ax, [lineno]
        dec     ax
        xor     dx, dx
        mov     bx, 10
        call    number
        mov     si, m_lines
        call    puts
        call    nl
        call    crnl
        jmp     short .close
.ten:   call    crnl
        mov     si, m_ten
        call    puts
        call    nl
        call    crnl
        jmp     short .close
.end:   cmp     word [errors], 0
        je      .ok
        call    crnl
        jmp     short .close
.ok:    mov     si, m_ok
        call    puts
        call    nl
        call    nl
.close: mov     bx, [h2]
        mov     ah, 0x3E
        int     0x21
.close1:
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21
        ret
.cannot2:
        call    .close1
        mov     si, full2
        jmp     short cannot
.cannot1:
        mov     si, full1
cannot: push    si
        mov     si, m_cannot
        call    puts
        pop     si
        call    puts
        jmp     nl

; AX bytes alike in both: past them, counting lines if need be; CF when
; /N's lines are done
advance:
        add     [offset], ax
        adc     word [offset + 2], 0
        sub     [left1], ax
        sub     [left2], ax
        mov     di, [left1 + 2]
        add     [left1 + 2], ax
        add     [left2 + 2], ax
        mov     cx, ax
        test    byte [opts], O_L
        jnz     .scan
        cmp     word [lines], 0
        je      .ret
.scan:  mov     al, 10
.lf:    jcxz    .ret
        repne   scasb
        jne     .ret
        inc     word [lineno]
        mov     ax, [lines]
        or      ax, ax
        jz      .scan
        cmp     [lineno], ax
        jbe     .scan
        stc
        ret
.ret:   clc
        ret

; A difference: DL in file1, DH in file2
report: inc     word [errors]
        push    dx
        mov     si, m_error
        call    puts
        mov     si, m_offset
        mov     ax, [offset]
        mov     dx, [offset + 2]
        mov     bx, 16
        test    byte [opts], O_L
        jnz     .line
        cmp     word [lines], 0
        je      .where
.line:  mov     si, m_line
        mov     ax, [lineno]
        xor     dx, dx
        mov     bx, 10
.where: push    ax
        call    puts
        pop     ax
        call    number
        call    nl
        pop     dx
        push    dx
        mov     si, m_file1
        mov     al, dl
        call    .value
        pop     dx
        mov     si, m_file2
        mov     al, dh
.value: push    ax                      ; "fileN = " and the byte AL
        call    puts
        pop     ax
        xor     ah, ah
        xor     dx, dx
        mov     bx, 10
        test    byte [opts], O_D
        jnz     .num
        mov     bl, 16
        test    byte [opts], O_A
        jz      .num
        call    putc
        jmp     nl
.num:   call    number
        jmp     nl

; The next byte of file 1 or 2 into AL, CF at the end
byte1:  mov     si, left1
        mov     bx, [h1]
        mov     di, buf1
        jmp     short nextbyte
byte2:  mov     si, left2
        mov     bx, [h2]
        mov     di, buf2
nextbyte:                               ; [SI] = bytes left, [SI+2] = where
        cmp     word [si], 0
        jne     .have
        push    dx
        mov     dx, di
        mov     [si + 2], di
        mov     cx, CHUNK
        mov     ah, 0x3F
        int     0x21
        pop     dx
        jc      .end
        mov     [si], ax
        or      ax, ax
        jz      .end
.have:  dec     word [si]
        mov     bx, [si + 2]
        mov     al, [bx]
        inc     word [si + 2]
        clc
        ret
.end:   stc
        ret

size:   mov     ax, 0x4202              ; handle BX: DX:AX bytes
        call    .seek
        push    dx
        push    ax
        mov     ax, 0x4200              ; and back to the start
        call    .seek
        pop     ax
        pop     dx
        ret
.seek:  xor     cx, cx
        xor     dx, dx
        int     0x21
        ret

; ZF if the name at SI is a directory
isdir:  mov     dx, dta2
        mov     ah, 0x1A
        int     0x21
        mov     dx, si
        mov     cx, 0x16
        mov     ah, 0x4E
        int     0x21
        jc      .no
        test    byte [dta2 + 0x15], 0x10
        jz      .no
        cmp     al, al
        ret
.no:    or      sp, sp
        ret

%include "pairs.inc"

crnl:   mov     al, 13                  ; (MS-DOS's empty lines: CR CR LF)
        call    putc
        jmp     nl

errnl:  mov     dx, m_crlf
errsz:  call    flush                   ; DX, ends with 0, to standard error
        push    si
        mov     si, dx
        mov     cx, -1
.end:   lodsb
        inc     cx
        or      al, al
        jnz     .end
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        pop     si
        ret

m_eof:      db 'Unexpected End of File', 0
m_first:    db 'Name of first file to compare: ', 0
m_second:   db 'Name of second file to compare: ', 0
m_option:   db 'Option : ', 0
m_more:     db 'Compare more files (Y/N) ? ', 0
m_syntax:   db 'Bad command line syntax', 13, 10, 0
m_switch:   db 'Invalid switch -  ', 0
m_format:   db 'Format for /n switch is /n=XXXX', 0
m_comparing: db 'Comparing ', 0
m_and:      db ' and ', 0
m_dots:     db '...', 0
m_sizes:    db 'Files are different sizes', 0
m_cannot:   db "Can't find/open file:  ", 0
m_error:    db 'Compare error at ', 0
m_offset:   db 'OFFSET ', 0
m_line:     db 'LINE ', 0
m_file1:    db 'file1 = ', 0
m_file2:    db 'file2 = ', 0
m_ten:      db '10 Mismatches - ending compare', 0
m_ok:       db 'Files compare OK', 0
m_only:     db 'File1 Only Has ', 0
m_lines:    db ' Lines', 0
m_crlf:     db 13, 10, 0
m_rubout:   db 8, ' ', 8, 0

        align   2
bss:
        absolute bss
opts:           resb 1
asked:          resb 1
lines:          resw 1
outp:           resw 1
h1:             resw 1
h2:             resw 1
errors:         resw 1
offset:         resw 2
lineno:         resw 1
left1:          resw 2
left2:          resw 2
numpad:         resw 1
keych:          resb 2
name1:          resb 128
name2:          resb 128
bss_end:
full1:          resb 128 + 16          ; a directory and a name
full2:          resb 128 + 16
numbuf:         resb 11
numend:         resb 1
line:           resb 84
dta1:           resb 43
dta2:           resb 43
fcb1:           resb 37
fcb2:           resb 37
outbuf:         resb 128
buf1:           resb CHUNK
buf2:           resb CHUNK
