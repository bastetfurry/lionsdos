; SPDX-License-Identifier: GPL-3.0-only
; Upper memory as a program sees it, for comparing with MS-DOS 5: the link
; state and strategy calls (AH=58h), where a block lands with each strategy
; linked and unlinked (L below 640 KB, H above it, or the error), and the
; memory control blocks from the top of conventional memory on. Segments
; differ between systems below 640 KB, so only those above it are shown.
        cpu     8086
        org     0x100

start:  mov     sp, stack_top
        mov     ax, [0x82]              ; /W: where it is, and the settings
        and     ah, 0xDF
        cmp     ax, '/W'
        je      where
        mov     bx, (prog_end - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     dx, m_link              ; as it is after the start
        mov     ax, 0x5802
        int     0x21
        call    result
        mov     dx, m_strat
        mov     ax, 0x5800
        int     0x21
        call    resultw
        mov     dx, m_set               ; which values are taken
        call    say
        mov     si, strategies
        mov     cx, NSTRAT + 3
.set:   lodsb
        mov     bl, al
        xor     bh, bh
        call    hexb
        mov     al, '='
        call    putc
        mov     ax, 0x5801
        int     0x21
        call    short0
        loop    .set
        call    crlf
        mov     dx, m_link2             ; link state 2: not a value
        mov     ax, 0x5803
        mov     bx, 2
        int     0x21
        call    resultw
        mov     bp, 0                   ; unlinked, then linked
.links: mov     dx, m_linkto
        call    say
        mov     ax, bp
        add     al, '0'
        call    putc
        mov     al, ' '
        call    putc
        mov     ax, 0x5803
        mov     bx, bp
        int     0x21
        call    resultw0
        mov     ax, 0x5802
        int     0x21
        mov     dx, m_link
        call    result
        mov     dx, m_alloc
        call    say
        mov     si, strategies
        mov     cx, NSTRAT
.alloc: lodsb
        call    hexb
        xor     ah, ah
        mov     bx, ax
        mov     ax, 0x5801
        int     0x21
        mov     bx, 0x10
        mov     ah, 0x48
        int     0x21
        jc      .fail
        mov     es, ax
        mov     al, 'L'
        mov     dx, es
        cmp     dx, 0xA000
        jb      .low
        mov     al, 'H'
.low:   call    putc
        mov     al, ' '
        call    putc
        mov     ah, 0x49
        int     0x21
        jmp     short .next
.fail:  push    ax
        mov     al, 'E'
        call    putc
        pop     ax
        call    hexb
        mov     al, ' '
        call    putc
.next:  loop    .alloc
        call    crlf
        mov     ax, 0x5801
        xor     bx, bx
        int     0x21
        inc     bp
        cmp     bp, 2
        jb      .links
        call    chain                   ; still linked, if it could be
        mov     ax, 0x5803
        xor     bx, bx
        int     0x21
        mov     ax, 0x4C00
        int     0x21

where:  mov     dx, m_psp
        call    say
        mov     ax, cs
        call    place
        mov     ax, [0x2C]
        call    place
        mov     ax, cs                  ; its block's size: how much it got,
        cmp     ax, 0xA000              ; above 640 KB (below it differs)
        jb      .low
        dec     ax
        mov     es, ax
        mov     ax, [es:3]
        call    hexw
        jmp     short .sized
.low:   mov     dx, m_low
        call    say
.sized:
        mov     dx, m_link
        call    say
        mov     ax, 0x5802
        int     0x21
        call    hexb
        mov     dx, m_strat
        call    say
        mov     ax, 0x5800
        int     0x21
        call    hexw
        call    crlf
        mov     ax, 0x4C00
        int     0x21
place:  mov     dl, 'L'                 ; segment AX: below 640 KB or not
        cmp     ax, 0xA000
        jb      .put
        mov     dl, 'H'
.put:   mov     ah, 2
        int     0x21
        mov     dl, ' '
        int     0x21
        ret

; The blocks from the last one below 640 KB on
chain:  mov     ah, 0x52
        int     0x21
        mov     ax, [es:bx - 2]
.walk:  mov     es, ax
        mov     dx, ax
        add     dx, [es:3]
        inc     dx                      ; DX = the next one
        cmp     dx, 0xA000
        jb      .skip
        mov     ax, es
        cmp     ax, 0xA000
        jae     .seg
        mov     al, '-'                 ; the last one below: no segment
        call    putc
        call    putc
        call    putc
        call    putc
        jmp     short .type
.seg:   call    hexw
.type:  mov     al, ' '
        call    putc
        mov     al, [es:0]
        call    putc
        mov     al, ' '
        call    putc
        mov     ax, [es:1]              ; owner: 0, 8, or a program
        cmp     ax, 8
        jbe     .owner
        mov     ax, 0xFFFF
.owner: call    hexw
        mov     al, ' '
        call    putc
        mov     ax, es
        cmp     ax, 0xA000
        jb      .name
        mov     ax, [es:3]
        call    hexw
.name:  mov     al, ' '
        call    putc
        mov     al, [es:8]
        call    printable
        mov     al, [es:9]
        call    printable
        call    crlf
.skip:  cmp     byte [es:0], 'M'
        jne     .ret
        mov     ax, dx
        jmp     .walk
.ret:   ret

printable:
        cmp     al, ' '
        jb      .dot
        cmp     al, 0x7F
        jb      putc
.dot:   mov     al, '.'
        jmp     putc

result: jc      resultw                 ; AL, or the error
        call    say
        call    hexb
        jmp     crlf
short0: jnc     .ok                     ; the error, or "ok", and a blank
        push    ax
        mov     al, 'E'
        call    putc
        pop     ax
        call    hexb
        jmp     short .end
.ok:    mov     al, 'o'
        call    putc
        mov     al, 'k'
        call    putc
.end:   mov     al, ' '
        jmp     putc
resultw:
        pushf
        call    say
        popf
resultw0:
        jnc     .ok
        push    ax
        mov     al, 'E'
        call    putc
        pop     ax
.ok:    call    hexw
        jmp     crlf

say:    push    ax
        push    si
        mov     si, dx
.char:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .char
.end:   pop     si
        pop     ax
        ret

hexw:   push    ax
        mov     al, ah
        call    hexb
        pop     ax
hexb:   push    ax
        push    cx
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     cx
        pop     ax
        push    ax
        and     al, 15
        call    .digit
        pop     ax
        ret
.digit: add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
crlf:   push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret

NSTRAT  equ     9
strategies:
        db      0x00, 0x01, 0x02, 0x40, 0x41, 0x42, 0x80, 0x81, 0x82
        db      0x03, 0x43, 0xC0                ; not taken?
m_link:         db ' link ', 0
m_low:          db '----', 0
m_psp:          db 'program, environment, size: ', 0
m_strat:        db ' strategy ', 0
m_set:          db 'set ', 0
m_link2:        db 'link 2: ', 0
m_linkto:       db 'link to ', 0
m_alloc:        db 'alloc ', 0

        align   2
        times   256 db 0
stack_top:
prog_end:
