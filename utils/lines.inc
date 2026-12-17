; SPDX-License-Identifier: GPL-3.0-only
; Lines of text, and a string in them: what FIND needs, and a GREP will.
;
; The includer provides in its BSS:
;   inbuf    INSIZE bytes (at least 2 * LINESIZE): what was read
;   folded   LINESIZE bytes: a line in upper case
;   foldtab  256 bytes: each character in upper case (foldinit fills it)
;   lp, le   words: the unread part of inbuf
;   inhandle word, ineof byte
; and flush, called before each read (input may be the keyboard). Before
; each file: inhandle set, newinput called.

%ifndef LINESIZE
%define LINESIZE 4096                   ; a longer line counts as several
%endif

; foldtab: a..z and, above 127, what the country's case map makes of them
foldinit:
        mov     di, foldtab
        xor     ax, ax
.same:  stosb
        inc     al
        jnz     .same
        mov     di, foldtab + 'a'
        mov     al, 'A'
.az:    stosb
        inc     al
        cmp     al, 'Z'
        jbe     .az
        mov     ax, 0x3800              ; the case map of the country
        mov     dx, folded
        int     0x21
        jc      .ret
        mov     ax, [folded + 0x12]
        mov     [casemap], ax
        mov     ax, [folded + 0x14]
        mov     [casemap + 2], ax
        or      ax, [casemap]
        jz      .ret
        mov     al, 0x80
        mov     di, foldtab + 0x80
.high:  push    ax
        push    di
        call    far [casemap]
        pop     di
        stosb
        pop     ax
        inc     al
        jnz     .high
.ret:   ret

; SI, CX: a text to upper case, into folded (SI then points there)
foldline:
        push    cx
        mov     di, folded
        mov     bx, foldtab
        jcxz    .done
.char:  lodsb
        xlatb
        stosb
        loop    .char
.done:  pop     cx
        mov     si, folded
        ret

newinput:
        mov     word [lp], inbuf
        mov     word [le], inbuf
        mov     byte [ineof], 0
        ret

; The next line: SI, CX. It ends after its LF, at the end of the text
; (^Z or the end of the file), or after LINESIZE characters. AL = 10 if it
; ends with a LF. CF: no more lines.
nextline:
        mov     si, [lp]
        mov     cx, [le]
        sub     cx, si                  ; what is there
        mov     dx, cx
        cmp     cx, LINESIZE
        jbe     .seek
        mov     cx, LINESIZE
.seek:  mov     di, si                  ; a LF in it?
        mov     al, 10
        jcxz    .nolf
        repne   scasb
        je      .found
.nolf:  cmp     dx, LINESIZE            ; no: a whole line's worth?
        jae     .found
        cmp     byte [ineof], 0
        jne     .last
        call    fill
        jmp     nextline
.last:  mov     di, [le]                ; the rest, without its LF
        cmp     di, si
        je      .none
.found: mov     cx, di                  ; SI..DI: the line
        sub     cx, si
        mov     [lp], di
        mov     di, si                  ; a ^Z in it ends the text
        mov     al, 0x1A
        repne   scasb                   ; (none: DI at the end again)
        jne     .ok
        dec     di
        mov     byte [ineof], 1
        mov     [le], di
        mov     [lp], di
.ok:    mov     cx, di
        sub     cx, si
        jcxz    .none
        mov     al, [di - 1]
        clc
        ret
.none:  stc
        ret

; More of the text into inbuf, behind what is left of it
fill:   call    flush
        mov     si, [lp]
        mov     cx, [le]
        sub     cx, si
        mov     di, inbuf
        rep     movsb
        mov     word [lp], inbuf
        mov     [le], di
        mov     dx, di
        mov     cx, inbuf + INSIZE
        sub     cx, di
        mov     ah, 0x3F
        mov     bx, [inhandle]
        int     0x21
        jc      .end
        or      ax, ax
        jz      .end
        add     [le], ax
        ret
.end:   mov     byte [ineof], 1
        ret

; Is the string at pat (patlen characters) in SI, CX? ZF if it is. An empty
; string is in no line.
contains:
        mov     dx, [patlen]
        or      dx, dx
        jz      .no
        sub     cx, dx
        jb      .no
        inc     cx                      ; the places it could begin
        mov     di, si
        mov     al, [pat]
.scan:  repne   scasb
        jne     .no
        push    cx
        push    di
        mov     si, pat + 1
        mov     cx, dx
        dec     cx
        repe    cmpsb                   ; (none left: ZF stays from scasb)
        pop     di
        pop     cx
        je      .ret
        jcxz    .no
        jmp     .scan
.no:    or      sp, sp                  ; NZ
.ret:   ret
