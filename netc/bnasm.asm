; SPDX-License-Identifier: GPL-3.0-only
; bn.c's inner loop for the 8086, where nearly all of TLS's time goes:
;
;   limb __cdecl muladd(limb far *t, const limb far *a, limb b, unsigned n)
;
; t[0..n-1] += a[0..n-1] * b, returns the carry out. Large model: a far
; call, the arguments on the stack.

        cpu     8086
segment bnasm_TEXT class=CODE public
        global  _muladd
_muladd:
        push    bp
        mov     bp, sp
        push    si
        push    di
        push    ds
        push    es
        les     di, [bp + 6]
        lds     si, [bp + 10]
        mov     bx, [bp + 14]
        mov     cx, [bp + 16]
        xor     bp, bp                  ; the carry
        cld
.next:  lodsw
        mul     bx
        add     ax, bp
        adc     dx, 0
        add     [es:di], ax
        adc     dx, 0
        mov     bp, dx
        inc     di
        inc     di
        loop    .next
        xchg    ax, bp
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     bp
        retf

; void __cdecl redc(limb far *t, unsigned n, limb minv, const mont_term far *term,
;                   unsigned nterms)
;
; Montgomery's reduction for a prime of few terms (bn.c's reduce): n rounds,
; each m = t[i] minv, t += m p 2^(16 i), p as its terms: a limb, whether it
; is taken away, a 16-bit factor (1: no MUL). The terms that add come
; first, so t never goes below 0
        global  _redc
_redc:
        push    bp
        mov     bp, sp
        push    si
        push    di
        push    ds
        push    es
        les     di, [bp + 6]
        mov     cx, [bp + 10]
.round: mov     ax, [es:di]
        mov     bx, [bp + 12]
        cmp     bx, 1
        je      .m
        mul     bx
.m:     or      ax, ax
        jz      .next
        mov     bx, ax                  ; m
        push    cx
        lds     si, [bp + 14]
        mov     cl, [bp + 18]
.term:  lodsw                           ; AL: the limb, AH: taken away
        push    di
        mov     dl, al
        xor     dh, dh
        shl     dx, 1
        add     di, dx
        mov     ch, ah
        lodsw                           ; the factor
        cmp     ax, 1
        je      .one
        mul     bx
        or      ch, ch
        jnz     .sub2
        add     [es:di], ax
        adc     [es:di + 2], dx
        jmp     short .add4
.sub2:  sub     [es:di], ax
        sbb     [es:di + 2], dx
        jmp     short .sub4
.one:   or      ch, ch
        jnz     .sub1
        add     [es:di], bx
        jmp     short .add2
.sub1:  sub     [es:di], bx
        jmp     short .sub2b
.add4:  inc     di                      ; (INC keeps the carry)
        inc     di
.add2:  inc     di
        inc     di
.carry: jnc     .done
        adc     word [es:di], 0
        inc     di
        inc     di
        jmp     .carry
.sub4:  inc     di
        inc     di
.sub2b: inc     di
        inc     di
.borrow:jnc     .done
        sbb     word [es:di], 0
        inc     di
        inc     di
        jmp     .borrow
.done:  pop     di
        dec     cl
        jnz     .term
        pop     cx
.next:  inc     di
        inc     di
        loop    .round
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     bp
        retf

; void __cdecl sqrfix(limb far *t, const limb far *a, unsigned n)
;
; A square's end (bn.c's mont_sqr): t holds the products a[i] a[j], i < j;
; t = 2 t + the a[i]^2, 2n limbs and the carry in t[2n]
        global  _sqrfix
_sqrfix:
        push    bp
        mov     bp, sp
        push    si
        push    di
        push    ds
        push    es
        les     di, [bp + 6]
        lds     si, [bp + 10]
        mov     cx, [bp + 14]
        push    cx
        push    di
        shl     cx, 1
        clc
.dbl:   rcl     word [es:di], 1
        inc     di
        inc     di
        loop    .dbl
        mov     ax, 0
        rcl     ax, 1
        mov     [es:di], ax
        pop     di
        pop     cx
        xor     bx, bx                  ; the carry
        cld
.sq:    lodsw
        mul     ax
        add     ax, bx
        adc     dx, 0
        add     [es:di], ax
        adc     [es:di + 2], dx
        sbb     bx, bx
        neg     bx
        add     di, 4
        loop    .sq
        add     [es:di], bx
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     bp
        retf
