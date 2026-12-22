; SPDX-License-Identifier: GPL-3.0-only
; Hands its command line to the primary shell through INT 2Eh, then shows
; AX and whether its own state came through: its DTA, a handle it opened,
; its PSP and its INT 23h. "INT2E *line": keeps all memory, COMMAND's
; transient part's too, so the shell must refuse.
        cpu     8086
        org     0x100

start:  mov     sp, stack_top
        cmp     byte [0x82], '*'
        jne     .shrink
        mov     byte [0x82], ' '
        jmp     short .kept
.shrink:
        mov     bx, (prog_end - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
.kept:  mov     dx, mydta
        mov     ah, 0x1A
        int     0x21
        mov     bx, 1                   ; a handle of our own: a copy of
        mov     ah, 0x45                ; standard output
        int     0x21
        mov     [handle], ax
        mov     dx, myint23
        mov     ax, 0x2523
        int     0x21

        mov     [savess], ss
        mov     [savesp], sp
        mov     si, 0x80                ; count, text, CR: our command tail
        int     0x2E
        cli
        mov     ss, [cs:savess]
        mov     sp, [cs:savesp]
        sti
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        mov     [result], ax

        mov     dx, m_ax
        call    puts
        mov     ax, [result]
        call    hex
        mov     ah, 0x2F
        int     0x21
        mov     dx, m_dta
        cmp     bx, mydta
        jne     .dta
        mov     ax, es
        mov     cx, cs
        cmp     ax, cx
        jne     .dta
        mov     dx, m_ok
.dta:   call    puts
        push    cs
        pop     es
        mov     dx, m_psp
        call    puts
        mov     ah, 0x51
        int     0x21
        mov     dx, m_ok
        mov     ax, cs
        cmp     bx, ax
        je      .psp
        mov     dx, m_bad
.psp:   call    puts
        mov     dx, m_int23
        call    puts
        mov     ax, 0x3523
        int     0x21
        mov     dx, m_ok
        cmp     bx, myint23
        jne     .bad23
        mov     ax, es
        mov     cx, cs
        cmp     ax, cx
        je      .int23
.bad23: mov     dx, m_bad
.int23: call    puts
        push    cs
        pop     es
        mov     dx, m_handle            ; written through our own handle
        mov     cx, m_handlelen
        mov     bx, [handle]
        mov     ah, 0x40
        int     0x21
        jnc     .written
        mov     dx, m_lost
        call    puts
.written:
        mov     ax, 0x4C00
        int     0x21

myint23:
        iret

puts:   mov     ah, 9
        int     0x21
        ret

hex:    mov     cx, 4                   ; AX as four digits and CR LF
.digit: push    cx
        mov     cl, 4
        rol     ax, cl
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 'A' - '0' - 10
.put:   mov     dl, al
        mov     ah, 2
        int     0x21
        pop     ax
        pop     cx
        loop    .digit
        mov     dx, m_crlf
        jmp     puts

m_ax:   db      'AX=$'
m_dta:  db      'DTA lost', 13, 10, '$'
m_psp:  db      'PSP $'
m_int23: db     'INT 23h $'
m_ok:   db      'kept', 13, 10, '$'
m_bad:  db      'changed', 13, 10, '$'
m_lost: db      'Handle lost', 13, 10, '$'
m_handle: db    'Handle kept', 13, 10
m_handlelen equ $ - m_handle
m_crlf: db      13, 10, '$'

savess: dw      0
savesp: dw      0
handle: dw      0
result: dw      0
mydta:  times   128 db 0
        times   256 db 0
stack_top:
prog_end:
