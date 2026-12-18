; SPDX-License-Identifier: GPL-3.0-only
; For the tools that compare pairs of files, COMP and FC: names, wildcards,
; numbers and output.
;
; The includer has: name1, name2 (the names as given, uppercase), full1,
; full2 (128 bytes each), dta1 (43), fcb1, fcb2 (37 each), numbuf/numend,
; numpad (a word: width, then the character to fill with; 0: none),
; outp, outbuf and OUTSIZE.

skip:   lodsb
        cmp     al, ' '
        je      skip
        cmp     al, 9
        je      skip
        dec     si
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 0x20
.ret:   ret

; full1: the directory of name1 and the name in dta1
fullname:
        mov     si, name1
        call    filepart
        mov     cx, si
        sub     cx, name1
        mov     si, name1
        mov     di, full1
        rep     movsb
        mov     si, dta1 + 0x1E
        jmp     copysz

; full2: name2, its pattern filled in with the name in dta1
fulltwo:
        mov     si, name2
        mov     di, full2
        call    wild
        jne     copysz
        call    filepart                ; its directory
        mov     cx, si
        sub     cx, name2
        push    si
        mov     si, name2
        rep     movsb
        pop     si
        push    di
        mov     di, fcb2                ; the pattern and the name, as FCBs
        mov     ax, 0x2901
        int     0x21
        mov     si, dta1 + 0x1E
        mov     di, fcb1
        mov     ax, 0x2901
        int     0x21
        pop     di
        mov     si, fcb1 + 1
        mov     bx, fcb2 + 1
        xor     cx, cx
.merge: mov     al, [bx]
        cmp     al, '?'
        jne     .fixed
        mov     al, [si]
.fixed: cmp     cl, 8
        jne     .nodot
        mov     byte [di], '.'
        inc     di
.nodot: cmp     al, ' '
        je      .blank
        stosb
.blank: inc     si
        inc     bx
        inc     cx
        cmp     cl, 11
        jb      .merge
        cmp     byte [di - 1], '.'
        jne     .done
        dec     di
.done:  mov     byte [di], 0
        ret

; ZF if the name at SI has wildcards
wild:   push    si
.char:  lodsb
        cmp     al, '?'
        je      .ret
        cmp     al, '*'
        je      .ret
        or      al, al
        jnz     .char
        inc     ax                      ; NZ
.ret:   pop     si
        ret

; SI past the directory part of the name at SI
filepart:
        mov     bx, si
.char:  lodsb
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        jne     .next
.part:  mov     bx, si
.next:  or      al, al
        jnz     .char
        mov     si, bx
        ret

; "\" and the name at SI after the name at DI
append: xor     al, al
        mov     cx, 128
        repne   scasb
        dec     di
        mov     al, '\'
        stosb
copysz: lodsb                           ; SI to DI, with its 0
        stosb
        or      al, al
        jnz     copysz
        ret

open:   mov     ax, 0x3D00
        int     0x21
        ret

; ---- output ----------------------------------------------------------------

; DX:AX in base BX, filled to the width in numpad
number: push    si
        mov     si, numend
        mov     byte [si], 0
.digit: push    ax                      ; DX:AX / BX
        mov     ax, dx
        xor     dx, dx
        div     bx
        mov     cx, ax
        pop     ax
        div     bx
        xchg    dx, cx                  ; DX:AX = quotient, CX = remainder
        add     cl, '0'
        cmp     cl, '9'
        jbe     .put
        add     cl, 7
.put:   dec     si
        mov     [si], cl
        mov     cx, ax
        or      cx, dx
        jnz     .digit
        mov     ax, [numpad]
.fill:  mov     cx, numend
        sub     cx, si
        cmp     cl, al
        jae     .show
        dec     si
        mov     [si], ah
        jmp     .fill
.show:  call    puts
        pop     si
        ret

puts:   lodsb
        or      al, al
        jz      .ret
        call    putc
        jmp     puts
.ret:   ret

nl:     mov     al, 13
        call    putc
        mov     al, 10
putc:   push    di
        mov     di, [outp]
        mov     [di], al
        inc     di
        mov     [outp], di
        cmp     di, outbuf + OUTSIZE
        pop     di
        jb      flush.ret
flush:  push    ax
        push    bx
        push    cx
        push    dx
        mov     dx, outbuf
        mov     cx, [outp]
        sub     cx, dx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        mov     word [outp], outbuf
        pop     dx
        pop     cx
        pop     bx
        pop     ax
.ret:   ret
