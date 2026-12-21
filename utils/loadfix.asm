; SPDX-License-Identifier: GPL-3.0-only
; LOADFIX: run a program above the first 64 KB of memory.
;
;   LOADFIX [drive:][path]program [arguments]
;
; As MS-DOS 5's: the memory below 64 KB is kept for as long as the program
; runs, and COMMAND /C (COMSPEC) runs the rest of the line, so batch files
; and internal commands work too. Programs packed with an old EXEPACK say
; "Packed file corrupt" when they are loaded lower. The errorlevel is the
; program's (MS-DOS 5's COMMAND /C gives 0).
        cpu     8086
        org     0x100

start:  cld
        mov     sp, stack_top
        mov     si, 0x81
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        dec     si
        cmp     al, 13
        jne     .some
        mov     dx, m_noname
        mov     cx, m_noname_len
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        mov     ax, 0x4C01
        int     0x21
.some:  cmp     word [si], '/?'
        jne     .keep
        mov     al, [si + 2]
        cmp     al, ' '
        je      help
        cmp     al, 13
        je      help

.keep:  push    si
        mov     bx, cs                  ; our block ends at 64 KB
        mov     ax, 0x1000
        sub     ax, bx
        jbe     .least
        cmp     ax, NEED
        jae     .size
.least: mov     ax, NEED
.size:  mov     bx, ax
        mov     ah, 0x4A                ; (ES = our PSP)
        int     0x21
        mov     ah, 0x52                ; and every free block below it
        int     0x21
        mov     ax, [es:bx - 2]
.mcb:   cmp     ax, 0x1000
        jae     .shell
        mov     es, ax
        cmp     word [es:1], 0
        jne     .next
        mov     [es:1], cs
.next:  cmp     byte [es:0], 'Z'
        je      .shell
        add     ax, [es:3]
        inc     ax
        jmp     .mcb

.shell: mov     es, [0x2C]              ; COMSPEC= from the environment
        xor     di, di
        mov     ax, es                  ; (none at all: COMMAND.COM)
        or      ax, ax
        jz      .none
.var:   cmp     byte [es:di], 0
        je      .none
        mov     si, m_comspec
        mov     cx, 8
        repe    cmpsb
        je      .found
        dec     di                      ; (that one may be its end)
        xor     al, al
        mov     cx, 0xFFFF
        repne   scasb
        jmp     .var
.none:  push    ds
        pop     es
        mov     di, m_command
        jmp     short .tail
.found: push    ds                      ; COMSPEC's value to "shell"
        push    es
        pop     ds
        pop     es
        mov     si, di
        mov     di, shell
        mov     cx, 127                 ; (and a 0)
.copy:  lodsb
        stosb
        or      al, al
        loopnz  .copy
        jz      .ended                  ; (its 0 came)
        mov     byte [es:di], 0
.ended:
        push    es
        pop     ds
        mov     di, shell
.tail:  mov     [prog], di
        pop     si                      ; " /C " and the rest of our line
        mov     di, tail + 1
        mov     ax, ' /'
        stosw
        mov     ax, 'C '
        stosw
.line:  lodsb
        stosb
        cmp     al, 13
        jne     .line
        mov     ax, di
        sub     ax, tail + 2
        cmp     ax, 126                 ; DOS's most, and the CR
        jbe     .len
        mov     al, 126
        mov     byte [tail + 1 + 126], 13
.len:   mov     [tail], al
        mov     [block + 4], cs         ; the tail and the FCBs: ours
        mov     [block + 8], cs
        mov     [block + 12], cs
        mov     dx, [prog]
        mov     bx, block
        mov     ax, 0x4B00
        int     0x21
        mov     cx, cs                  ; (a stack of our own again)
        mov     ss, cx
        mov     sp, stack_top
        mov     ds, cx
        mov     es, cx
        jc      .cannot
        mov     ah, 0x4D
        int     0x21
        mov     ah, 0x4C
        int     0x21
.cannot:
        mov     dx, m_noshell
        mov     cx, m_noshell_len
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        mov     ax, 0x4C01
        int     0x21

help:   mov     dx, m_help
        mov     cx, m_help_len
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        mov     ax, 0x4C00
        int     0x21

block:  dw      0                       ; our environment
        dw      tail, 0
        dw      0x5C, 0
        dw      0x6C, 0
m_comspec:      db      'COMSPEC='
m_command:      db      '\COMMAND.COM', 0
m_noname:       db      'Error: No program name given', 13, 10
m_noname_len    equ     $ - m_noname
m_noshell:      db      'Cannot start COMMAND.COM', 13, 10
m_noshell_len   equ     $ - m_noshell
m_help: db      'Runs a program above the first 64 KB of memory.', 13, 10, 13, 10
        db      'LOADFIX [drive:][path]program [arguments]', 13, 10, 13, 10
        db      'For programs that say "Packed file corrupt" when loaded lower.', 13, 10
m_help_len      equ     $ - m_help

        absolute $
prog:   resw    1
tail:   resb    132
shell:  resb    128
        resb    256
stack_top:
NEED    equ     (stack_top - start + 0x100 + 15) >> 4
