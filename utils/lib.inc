; SPDX-License-Identifier: GPL-3.0-only
; Small helpers shared by the tools: output, input, numbers, disk sectors.
; The includer defines a 512-byte "sector" buffer and calls dmainit once.

; ---- output --------------------------------------------------------------

%ifndef NO_PUTC                         ; (a tool may bring its own)
putc:   push    ax                      ; AL
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
%endif

puts:   push    ax                      ; SI, ends with 0. Keeps SI.
        push    si
.next:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .next
.end:   pop     si
        pop     ax
        ret

say:    push    ax                      ; the text after the CALL. Keeps all.
        push    si
        push    bp
        mov     bp, sp
        mov     si, [bp + 6]
        call    puts
.skip:  lodsb
        or      al, al
        jnz     .skip
        mov     [bp + 6], si
        pop     bp
        pop     si
        pop     ax
        ret

nl:     push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret

spaces: jcxz    .ret                    ; CX of them
.one:   push    ax
        mov     al, ' '
        call    putc
        pop     ax
        loop    .one
.ret:   ret

; DX:AX / BX: quotient DX:AX, remainder BX
divw:   push    cx
        mov     cx, ax
        mov     ax, dx
        xor     dx, dx
        div     bx
        xchg    ax, cx
        div     bx
        mov     bx, dx
        mov     dx, cx
        pop     cx
        ret

; DX:AX in decimal, right-aligned in CX places (0: as long as it is)
putdec: push    ax
        push    bx
        push    cx
        push    dx
        push    si
        mov     si, numend
.digit: mov     bx, 10
        call    divw
        add     bl, '0'
        dec     si
        mov     [si], bl
        mov     bx, ax
        or      bx, dx
        jnz     .digit
        mov     ax, numend
        sub     ax, si
        sub     cx, ax
        jbe     .put
        call    spaces
.put:   call    puts
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

putdecw:                                ; AX, no padding
        push    cx
        push    dx
        xor     dx, dx
        xor     cx, cx
        call    putdec
        pop     dx
        pop     cx
        ret

puthex: push    ax                      ; AL as two digits
        push    cx
        mov     ah, al
        mov     cl, 4
        shr     al, cl
        call    .digit
        mov     al, ah
        and     al, 15
        call    .digit
        pop     cx
        pop     ax
        ret
.digit: add     al, '0'
        cmp     al, '9'
        jbe     .out
        add     al, 7
.out:   jmp     putc

; ---- input ---------------------------------------------------------------

; A line from standard input. SI = its first character that is not blank,
; ends with 0. ZF if the line is empty. A closed input reads as "q".
%ifndef LINEMAX
%define LINEMAX 78                      ; (a tool may want shorter lines)
%endif
getline:
%ifdef SCRIPT                           ; answers of the includer's: [script]
        mov     si, [script]            ; points at them, each ends with 0,
        or      si, si                  ; FFh after the last
        jz      .dos
        cmp     byte [si], 0xFF
        je      SCRIPT
        call    puts
        call    nl
.next:  lodsb
        or      al, al
        jnz     .next
        xchg    si, [script]
        jmp     short .blank
.dos:
%endif
        mov     ax, 0x4400              ; input from a file at its end: no
        xor     bx, bx                  ; line will come (DOS would wait for
        int     0x21                    ; one), so the end, as MS-DOS's
        test    dl, 0x80                ; LABEL does it (by EOFEXIT, if the
        jnz     .read                   ; includer defines it)
        mov     ax, 0x4406
        int     0x21
        or      al, al
        jnz     .read
        call    say
        db      'Unexpected End of File', 13, 10, 0
%ifdef EOFEXIT
        jmp     EOFEXIT
%else
        mov     ax, 0x4C01
        int     0x21
%endif
.read:  mov     dx, linebuf
        mov     byte [linebuf], LINEMAX
        mov     byte [linebuf + 1], 0
        mov     ah, 0x0A
        int     0x21
        call    nl
        mov     si, linebuf + 2
        mov     bl, [linebuf + 1]
        xor     bh, bh
        mov     byte [si + bx], 0
.blank: cmp     byte [si], ' '
        jne     .done
        inc     si
        jmp     .blank
.done:  cmp     byte [si], 0
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 32
.ret:   ret

; Decimal number at SI to DX:AX, SI moves past it. Carry if there is none or
; it is too big.
getdec: xor     ax, ax
        xor     dx, dx
        mov     cl, [si]
        sub     cl, '0'
        cmp     cl, 9
        ja      .none
.digit: mov     cl, [si]
        sub     cl, '0'
        cmp     cl, 9
        ja      .ok
        inc     si
        push    cx                      ; DX:AX * 10 + digit
        mov     cx, dx
        mov     bx, ax
        shl     ax, 1
        rcl     dx, 1
        jc      .over
        shl     ax, 1
        rcl     dx, 1
        jc      .over
        add     ax, bx
        adc     dx, cx
        jc      .over
        shl     ax, 1
        rcl     dx, 1
        jc      .over
        pop     cx
        xor     ch, ch
        add     ax, cx
        adc     dx, 0
        jc      .none
        jmp     .digit
.over:  pop     cx
.none:  stc
        ret
.ok:    clc
        ret

; Hexadecimal byte at SI to AL. Carry if there is none.
gethex: xor     ah, ah
        mov     cx, 2
.digit: mov     al, [si]
        call    upper
        sub     al, '0'
        cmp     al, 9
        jbe     .got
        sub     al, 7
        cmp     al, 10
        jb      .bad
        cmp     al, 15
        ja      .bad
.got:   inc     si
        shl     ah, 1
        shl     ah, 1
        shl     ah, 1
        shl     ah, 1
        or      ah, al
        loop    .digit
.bad:   cmp     cx, 2                   ; none at all?
        je      .none
        mov     al, ah
        cmp     byte [si], 0
        jne     .none
        clc
        ret
.none:  stc
        ret

; Y or N from the keyboard, with echo. ZF if Y.
; Y or N and Enter, as MS-DOS asks: ZF set for yes. Input that has ended
; (a file) is no.
yesno:  push    si
.ask:   call    getline
        mov     al, [si]
        call    upper
        cmp     al, 'Y'
        je      .done
        cmp     al, 'N'
        je      .no
        cmp     al, 'Q'                 ; getline's word for the end of input
        jne     .ask
.no:    or      al, al                  ; ZF clear
.done:  pop     si
        ret

%ifndef NO_SECTORS                      ; (a tool without disk sectors)
; ---- sectors -------------------------------------------------------------

; Choose which half of dmabufs DMA can reach without crossing 64 KB
dmainit:
        mov     ax, cs
        mov     cl, 4
        shl     ax, cl
        add     ax, dmabufs
        add     ax, 511
        mov     bx, dmabufs
        jnc     .first
        add     bx, 512
.first: mov     [dmabuf], bx
        ret

; Read ([s_cmd] = 2) or write (3) sector DX:AX of BIOS disk [disk] with the
; geometry [spt], [heads], through dmabuf. Carry on failure.
; Keeps all but AX.
sector: push    bx
        push    cx
        push    dx
        push    si
        mov     bx, [spt]
        call    divw                    ; BX = sector - 1
        inc     bx
        mov     cx, bx
        mov     bx, [heads]
        call    divw                    ; AX = cylinder, BX = head
        mov     dh, bl
        mov     ch, al
        ror     ah, 1
        ror     ah, 1
        or      cl, ah
        mov     dl, [disk]
        mov     si, 3
.try:   mov     ah, [s_cmd]
        mov     al, 1
        mov     bx, [dmabuf]
        push    cx
        push    dx
        int     0x13
        pop     dx
        pop     cx
        jnc     .ok
        xor     ah, ah
        int     0x13
        dec     si
        jnz     .try
        stc
.ok:    pop     si
        pop     dx
        pop     cx
        pop     bx
        ret

; Sector DX:AX to the 512 bytes at DI, or from those at SI. Carry on failure.
readsec:
        mov     byte [s_cmd], 2
        call    sector
        jc      .ret
        push    si
        push    di
        push    cx
        mov     si, [dmabuf]
        mov     cx, 256
        rep     movsw
        pop     cx
        pop     di
        pop     si
.ret:   ret

writesec:
        push    si
        push    di
        push    cx
        mov     di, [dmabuf]
        mov     cx, 256
        rep     movsw
        pop     cx
        pop     di
        pop     si
        mov     byte [s_cmd], 3
        jmp     sector
%endif
