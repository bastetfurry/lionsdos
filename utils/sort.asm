; SPDX-License-Identifier: GPL-3.0-only
; SORT: standard input to standard output, its lines in order.
;
;   SORT [/R] [/+n] < file      command | SORT [/R] [/+n]
;
;   /R   the other way round    /+n   from column n of each line on
;
; As MS-DOS 5's SORT: lines end with CR LF, ^Z ends the text, the order is
; the country's collating table (AH=65h AL=06h: capitals and small letters,
; accented letters and their plain ones, alike). Lines that are alike stay in
; the order they came in; /R gives exactly the reverse. Unlike MS-DOS's it
; sorts as much as fits in memory, not only 63 KB.
        cpu     8086
        org     0x100

OUTSIZE equ     4096
MAXLINE equ     65520
MAXLINES equ    32767

        %include "help.inc"
start:
        helpopt 'SORT', ' [/R] [/+n] < file'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        call    options
        call    table
        mov     ax, cs                  ; the text: above our 64 KB
        add     ax, 0x1000
        mov     [textseg], ax
        cmp     ax, [2]
        jae     nomem
        call    readall
        mov     word [handler], count   ; how many lines
        call    walk
        call    arrays
        mov     word [handler], store   ; where each is
        call    walk
        mov     ax, [key]
        or      ax, ax
        jz      .sort
        dec     ax                      ; /+n: n - 1 characters left out
        mov     [key], ax
.sort:  call    sort
        mov     word [key], 0
        call    output
        call    flush
        mov     ax, 0x4C00
        int     0x21

; ---- the command line ----------------------------------------------------

options:
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
.next:  lodsb
        cmp     al, ' '
        je      .next
        cmp     al, 9
        je      .next
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        jne     .many
        lodsb
        cmp     al, '+'
        je      .column
        and     al, 0xDF
        cmp     al, 'R'
        jne     .switch
        mov     byte [reverse], 1
        mov     al, [si]
        call    .end
        jne     .switch
        jmp     .next
.column:
        mov     al, [si]
        call    .end
        je      .missing
        xor     ax, ax                  ; DX:AX, the number
        xor     dx, dx
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .number
        inc     si
        push    bx
        mov     bx, ax                  ; DX:AX * 10
        mov     cx, dx
        shl     ax, 1
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1
        add     ax, bx
        adc     dx, cx
        shl     ax, 1
        rcl     dx, 1
        pop     bx
        xor     bh, bh
        add     ax, bx
        adc     dx, 0
        cmp     dx, 2                   ; (stays small enough to tell)
        jb      .digit
        mov     dx, 2
        jmp     .digit
.number:
        mov     cl, [si]
        xchg    ax, cx
        call    .end
        xchg    ax, cx
        jne     .format
        or      dx, dx
        jnz     .range
        or      ax, ax
        jz      .range
        mov     [key], ax
        jmp     .next
.ret:   ret
.many:  mov     si, m_many
        jmp     short .fail
.switch:
        mov     si, m_switch
        jmp     short .fail
.missing:
        mov     si, m_missing
        jmp     short .fail
.format:
        mov     si, m_format
        jmp     short .fail
.range: mov     si, m_range
.fail:  jmp     error

; ZF if AL ends a switch: a blank, the next switch, the end of the line
.end:   cmp     al, ' '
        je      .endret
        cmp     al, 9
        je      .endret
        cmp     al, '/'
        je      .endret
        cmp     al, 13
.endret:
        ret

; The collating table, from the system or else a..z as A..Z
table:  mov     di, coll
        xor     ax, ax
.same:  stosb
        inc     al
        jnz     .same
        mov     ax, 0x6506
        mov     bx, 0xFFFF
        mov     dx, bx
        mov     cx, 5
        mov     di, nlsbuf
        int     0x21
        jc      .own
        cmp     byte [nlsbuf], 6
        jne     .own
        push    ds
        lds     si, [nlsbuf + 1]
        lodsw
        mov     cx, ax
        cmp     cx, 256
        jbe     .copy
        mov     cx, 256
.copy:  mov     di, coll
        rep     movsb
        pop     ds
        ret
.own:   mov     di, coll + 'a'
        mov     al, 'A'
.az:    stosb
        inc     al
        cmp     al, 'Z'
        jbe     .az
        ret

; ---- the text --------------------------------------------------------------

; All of standard input from textseg on, up to a ^Z: [tlen] bytes
readall:
        mov     ax, [tlen]              ; room left above it
        mov     dx, [tlen + 2]
        call    far_of                  ; ES:DI where the next part goes
        mov     ax, [2]
        mov     bx, es
        sub     ax, bx                  ; paragraphs above ES
        cmp     ax, 0x0800
        jb      .room
        mov     cx, 0x8000
        jmp     short .read
.room:  mov     cl, 4
        shl     ax, cl
        sub     ax, di
        jbe     nomem
        mov     cx, ax
.read:  push    ds
        push    es
        pop     ds
        mov     dx, di
        mov     ah, 0x3F
        xor     bx, bx
        int     0x21
        pop     ds
        jc      .done
        or      ax, ax
        jz      .done
        mov     cx, ax                  ; a ^Z in it?
        mov     al, 0x1A
        mov     bx, di
        repne   scasb
        jne     .all
        dec     di
        sub     di, bx
        add     [tlen], di
        adc     word [tlen + 2], 0
        ret
.all:   sub     di, bx
        add     [tlen], di
        adc     word [tlen + 2], 0
        jmp     readall
.done:  ret

; DX:AX, a place in the text, as ES:DI
far_of: mov     di, ax
        and     di, 15
        push    cx
        mov     cl, 4
.shift: shr     dx, 1
        rcr     ax, 1
        dec     cl
        jnz     .shift
        pop     cx
        add     ax, [textseg]
        mov     es, ax
        ret

; Each line of the text to [handler]: DX:AX where it begins, CX its length.
; Lines end with CR LF; what follows the last one is a line too. A text
; without lines is one empty line.
walk:   xor     ax, ax
        mov     [wpos], ax
        mov     [wpos + 2], ax
        mov     [lstart], ax
        mov     [lstart + 2], ax
        mov     [lines], ax
        mov     [prevcr], al
        mov     ax, [tlen]
        mov     dx, [tlen + 2]
        mov     [rem], ax
        mov     [rem + 2], dx
.window:
        mov     ax, [rem]               ; up to 32 KB at a time
        mov     dx, [rem + 2]
        or      dx, dx
        jnz     .big
        or      ax, ax
        jz      .end
        cmp     ax, 0x8000
        jbe     .size
.big:   mov     ax, 0x8000
.size:  mov     [wsize], ax
        mov     ax, [wpos]
        mov     dx, [wpos + 2]
        call    far_of
        mov     [woff], di
        mov     cx, [wsize]
.scan:  mov     al, 10
        repne   scasb
        jne     .wend
        mov     bx, di                  ; a CR before the LF?
        dec     bx
        cmp     bx, [woff]
        je      .first
        cmp     byte [es:bx - 1], 13
        jmp     short .test
.first: cmp     byte [prevcr], 13
.test:  jne     .cont
        push    cx
        push    di
        push    es
        mov     ax, di                  ; where the next line begins
        sub     ax, [woff]
        xor     dx, dx
        add     ax, [wpos]
        adc     dx, [wpos + 2]
        push    dx
        push    ax
        sub     ax, 2
        sbb     dx, 0
        call    .line
        pop     ax
        pop     dx
        mov     [lstart], ax
        mov     [lstart + 2], dx
        pop     es
        pop     di
        pop     cx
.cont:  jcxz    .wend
        jmp     .scan
.wend:  mov     bx, [woff]
        add     bx, [wsize]
        mov     al, [es:bx - 1]
        mov     [prevcr], al
        mov     ax, [wsize]
        add     [wpos], ax
        adc     word [wpos + 2], 0
        sub     [rem], ax
        sbb     word [rem + 2], 0
        jmp     .window
.end:   mov     ax, [tlen]              ; the rest
        mov     dx, [tlen + 2]
        cmp     ax, [lstart]
        jne     .line
        cmp     dx, [lstart + 2]
        jne     .line
        cmp     word [lines], 0
        je      .line
        ret
; A line from [lstart] to DX:AX
.line:  sub     ax, [lstart]
        sbb     dx, [lstart + 2]
        jnz     nomem                   ; too long to sort
        cmp     ax, MAXLINE
        ja      nomem
        mov     cx, ax
        mov     ax, [lstart]
        mov     dx, [lstart + 2]
        inc     word [lines]
        jmp     [handler]

count:  cmp     word [lines], MAXLINES
        ja      nomem
        ret

; Line [lines] - 1: its place and length into its record (8 bytes each)
store:  mov     bx, ax
        and     bx, 15
        call    far_of
        mov     ax, es
        push    ax
        mov     ax, [lines]
        dec     ax
        call    record
        pop     ax
        mov     [es:di], ax
        mov     [es:di + 2], bx
        mov     [es:di + 4], cx
        ret

; Line AX's record: ES:DI
record: shr     ax, 1
        sbb     di, di
        and     di, 8
        add     ax, [cs:recseg]
        mov     es, ax
        ret

; Above the text: the records, then two lists of line numbers
arrays: mov     ax, [tlen]
        mov     dx, [tlen + 2]
        add     ax, 15
        adc     dx, 0
        call    far_of
        mov     ax, es
        mov     [recseg], ax
        mov     bx, [lines]
        inc     bx
        shr     bx, 1
        add     ax, bx
        jc      nomem                   ; (each sum may pass 1 MB)
        mov     [idxseg], ax
        mov     bx, [lines]
        add     bx, 7                   ; 2 bytes each, in paragraphs
        mov     cl, 3
        shr     bx, cl
        add     ax, bx
        jc      nomem
        mov     [tmpseg], ax
        add     ax, bx
        jc      nomem
        cmp     ax, [2]
        ja      nomem
        mov     es, [idxseg]            ; first: as they came
        xor     di, di
        xor     ax, ax
        mov     cx, [lines]
.number:
        stosw
        inc     ax
        loop    .number
        ret

nomem:  mov     si, m_memory
        jmp     error

; ---- sorting -------------------------------------------------------------

; Merge sort, runs of 1, 2, 4 ... from [idxseg] to [tmpseg] and back.
; Alike lines keep their order.
sort:   mov     ax, [lines]
        shl     ax, 1
        mov     [n2], ax
        mov     word [w2], 2
.pass:  mov     ax, [w2]
        cmp     ax, [n2]
        jae     .ret
        call    pass
        mov     ax, [idxseg]
        xchg    ax, [tmpseg]
        mov     [idxseg], ax
        shl     word [w2], 1
        jnc     .pass
.ret:   ret

pass:   xor     ax, ax
        mov     [lo], ax
.run:   mov     ax, [lo]
        cmp     ax, [n2]
        jae     .ret
        mov     [i], ax
        mov     [k], ax
        add     ax, [w2]
        jc      .mclamp
        cmp     ax, [n2]
        jbe     .mid
.mclamp:
        mov     ax, [n2]
.mid:   mov     [mid], ax
        mov     [j], ax
        add     ax, [w2]
        jc      .hclamp
        cmp     ax, [n2]
        jbe     .hi
.hclamp:
        mov     ax, [n2]
.hi:    mov     [hi], ax
.merge: mov     si, [i]
        cmp     si, [mid]
        je      .right
        mov     di, [j]
        cmp     di, [hi]
        je      .left
        mov     es, [idxseg]
        mov     dx, [es:si]             ; the left one
        mov     ax, [es:di]             ; the right one, if it comes first
        call    compare
        mov     es, [idxseg]
        jb      .takeright
        mov     si, [i]
        add     word [i], 2
        jmp     short .take
.takeright:
        mov     si, [j]
        add     word [j], 2
.take:  mov     ax, [es:si]
        mov     es, [tmpseg]
        mov     di, [k]
        stosw
        mov     [k], di
        jmp     .merge
.right: mov     si, [j]                 ; the rest of one side
        mov     cx, [hi]
        jmp     short .rest
.left:  mov     cx, [mid]
.rest:  sub     cx, si
        shr     cx, 1
        mov     di, [k]
        push    ds
        mov     es, [tmpseg]
        mov     ds, [idxseg]
        rep     movsw
        pop     ds
        mov     ax, [hi]
        mov     [lo], ax
        jmp     .run
.ret:   ret

; Line AX against line DX, from column [key] on: CF if it comes first
compare:
        push    ds
        push    bp
        call    .get
        push    es
        pop     ds
        mov     si, di
        mov     bp, cx
        mov     ax, dx
        call    .get
        mov     dx, cx
        cmp     cx, bp
        jbe     .min
        mov     cx, bp
.min:   mov     bx, coll
.same:  jcxz    .lens
        repe    cmpsb                   ; quickly past what is the same
        je      .lens
        mov     al, [si - 1]            ; different: the same in order?
        cs      xlatb
        mov     ah, al
        mov     al, [es:di - 1]
        cs      xlatb
        cmp     ah, al
        jne     .done
        jmp     .same
.lens:  cmp     bp, dx                  ; the shorter one first
.done:  pop     bp
        pop     ds
        ret
.get:   call    record                  ; ES:DI, CX: line AX from [key]
        mov     cx, [es:di + 4]
        mov     ax, [es:di]
        mov     di, [es:di + 2]
        mov     es, ax
        sub     cx, [cs:key]
        jae     .from
        xor     cx, cx
.from:  add     di, [cs:key]
        ret

; ---- output --------------------------------------------------------------

output: xor     ax, ax
        mov     [i], ax
.line:  mov     ax, [i]
        cmp     ax, [lines]
        jae     .ret
        inc     word [i]
        cmp     byte [reverse], 0
        je      .which
        not     ax
        add     ax, [lines]
.which: shl     ax, 1
        mov     si, ax
        mov     es, [idxseg]
        mov     ax, [es:si]
        call    compare.get
        mov     si, di
        call    write
        mov     si, m_crlf
        push    ds
        pop     es
        mov     cx, 2
        call    write
        jmp     .line
.ret:   ret

; ES:SI, CX to standard output
write:  mov     ax, outbuf + OUTSIZE
        sub     ax, [outp]
        cmp     cx, ax
        jbe     .copy
        call    flush
        cmp     cx, OUTSIZE
        jbe     .copy
        push    ds                      ; a long line: straight out
        mov     dx, si
        mov     bx, 1
        mov     ah, 0x40
        push    es
        pop     ds
        int     0x21
        pop     ds
        ret
.copy:  push    ds
        push    es
        mov     di, [outp]
        push    es
        pop     ds
        push    cs
        pop     es
        rep     movsb
        pop     es
        pop     ds
        mov     [outp], di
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

; "SORT: " and the message at SI to standard error, errorlevel 1
error:  push    si
        mov     si, m_sort
        call    .put
        pop     si
        call    .put
        mov     si, m_crlf
        call    .put
        mov     ax, 0x4C01
        int     0x21
.put:   mov     dx, si
.end:   lodsb
        or      al, al
        jnz     .end
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        ret

m_sort:     db 'SORT: ', 0
m_switch:   db 'Invalid switch', 0
m_many:     db 'Too many parameters', 0
m_missing:  db 'Required parameter missing', 0
m_format:   db 'Parameter format not correct', 0
m_range:    db 'Parameter value not in allowed range', 0
m_memory:   db 'Insufficient memory', 0
m_crlf:     db 13, 10, 0

        align   2
bss:
        absolute bss
reverse:        resb 1
prevcr:         resb 1
key:            resw 1
outp:           resw 1
handler:        resw 1
textseg:        resw 1
recseg:         resw 1
idxseg:         resw 1
tmpseg:         resw 1
lines:          resw 1
tlen:           resw 2
wpos:           resw 2
lstart:         resw 2
rem:            resw 2
wsize:          resw 1
woff:           resw 1
n2:             resw 1
w2:             resw 1
lo:             resw 1
mid:            resw 1
hi:             resw 1
i:              resw 1
j:              resw 1
k:              resw 1
nlsbuf:         resb 6
bss_end:
coll:           resb 256
outbuf:         resb OUTSIZE
