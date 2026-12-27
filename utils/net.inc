; SPDX-License-Identifier: GPL-3.0-only
; What the network tools share: output, their arguments, TCPIP.KMD.
; The includer has "tcpip: resd 1" and "argp: resw 1" in its data.

        %include "kmd.inc"

; ---- output -----------------------------------------------------------------

%ifdef STDERR                           ; (the output is the program's data)
putc:   push    ax                      ; AL, to the standard error
        push    bx
        push    cx
        push    dx
        push    ax
        mov     dx, sp
        mov     bx, 2
        mov     cx, 1
        mov     ah, 0x40
        push    ds
        push    ss
        pop     ds
        int     0x21
        pop     ds
        pop     ax
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret
%else
putc:   push    ax                      ; AL
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
%endif

puts:   push    ax                      ; SI, ends with 0; keeps SI
        push    si
.next:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .next
.end:   pop     si
        pop     ax
        ret

say:    push    ax                      ; the text after the CALL; keeps all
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

nl:     call    say
        db      13, 10, 0
        ret

; DX:AX / BX: DX:AX, remainder BX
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

; DX:AX in decimal; keeps all
putdec: push    ax
        push    bx
        push    cx
        push    dx
        xor     cx, cx
.digit: mov     bx, 10
        call    divw
        push    bx
        inc     cx
        mov     bx, ax
        or      bx, dx
        jnz     .digit
.put:   pop     ax
        add     al, '0'
        call    putc
        loop    .put
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

putdecw:                                ; AX
        push    dx
        xor     dx, dx
        call    putdec
        pop     dx
        ret

        %include "ipaddr.inc"

; ---- arguments --------------------------------------------------------------

; SI = the next word of the command line, ends with 0 now; carry if there
; is none. [argp] = 0 for the first. A word in quotes may have blanks
nextarg:
        mov     si, [argp]
        or      si, si
        jnz     .skip
        mov     si, 0x81
.skip:  lodsb
        cmp     al, ' '
        je      .skip
        cmp     al, 9
        je      .skip
        cmp     al, 13
        je      .none
        or      al, al
        jz      .none
        cmp     al, '"'
        je      .quote
        dec     si
        push    si
.end:   lodsb
        cmp     al, ' '
        je      .cut
        cmp     al, 9
        je      .cut
        cmp     al, 13
        je      .last
        or      al, al
        jnz     .end
.last:  dec     si                      ; the next call finds the end
        mov     byte [si], 0
        jmp     short .keep
.cut:   mov     byte [si - 1], 0
.keep:  mov     [argp], si
        pop     si
        clc
        ret
.none:  dec     si
        mov     [argp], si
        stc
        ret
.quote: push    si
.in:    lodsb
        cmp     al, '"'
        je      .cut
        cmp     al, 13
        je      .last
        or      al, al
        jnz     .in
        jmp     .last

; The decimal number at SI: AX; carry if it is none, or too big
getnum: xor     ax, ax
        xor     cx, cx
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .end
        mov     bh, 0
        mov     dx, 10
        mul     dx
        jc      .bad
        add     ax, bx
        jc      .bad
        inc     si
        inc     cx
        jmp     .digit
.end:   cmp     byte [si], 0
        jne     .bad
        jcxz    .bad
        clc
        ret
.bad:   stc
        ret

; ---- TCPIP.KMD --------------------------------------------------------------

; [tcpip] = its entry; carry if it is not loaded
tcpfind:
        push    es
        mov     ax, 0x4C44
        mov     bx, KM_LIST
        push    ds
        pop     es
        mov     di, .none               ; (MS-DOS leaves ES:DI)
        int     0x2F
        les     bx, [es:di]
.next:  mov     ax, es
        or      ax, bx
        jz      .no
        mov     si, .name
        lea     di, [bx + KMD.name]
        mov     cx, 4
        repe    cmpsw
        je      .yes
        les     bx, [es:bx + KMD.next]
        jmp     .next
.yes:   mov     word [tcpip], TCPIP_ENTRY
        mov     [tcpip + 2], es
        pop     es
        clc
        ret
.no:    pop     es
        call    say
        db      'TCPIP.KMD is not loaded', 13, 10, 0
        stc
        ret
.none:  dd      0
.name:  db      'TCPIP   '

; What error AX means
neterr: push    si
        push    ax
        push    cx
        mov     si, errs
        xchg    ax, cx
        dec     cx
        cmp     cx, TE_NOTCONN
        jb      .find
        xor     cx, cx
.find:  jcxz    .put
.skip:  lodsb
        or      al, al
        jnz     .skip
        loop    .skip
.put:   call    puts
        pop     cx
        pop     ax
        pop     si
        ret

errs:   db      'bad function', 0
        db      'bad handle', 0
        db      'no free socket', 0
        db      'nothing came', 0
        db      'no answer', 0
        db      'no route to the host', 0
        db      'name not known', 0
        db      'no address yet: IPCONFIG /RENEW', 0
        db      'too long', 0
        db      'the packet driver failed', 0
        db      'closed by the other side', 0
        db      'connection refused', 0
        db      'not connected', 0
