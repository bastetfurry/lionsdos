; SPDX-License-Identifier: GPL-3.0-only
; What INT 2Fh AX=1607h BX=0015h answers: Windows 3.0's DOS manager asks a
; DOS 5 so (MS-DOS 5 itself, DOSMGRTB.KMD for LionsDOS). One line a call,
; AX BX CX DX after it; for the first only what must hold on any DOS: DX,
; where DOS starts (0 = 70h), is not above the List of Lists, the table is
; in the List of Lists' segment, for DOS 5.00, its InDOS is AH=34h's, its
; seventh word (MS-DOS 5 on) the List of Lists' first upper memory block.
        cpu     8086
        org     0x100

%macro CALLOUT 3                        ; label, CX, DX
        mov     si, %%t
        mov     cx, %2
        mov     dx, %3
        call    callout
        jmp     short %%go
%%t:    db      %1, ': $'
%%go:
%endmacro

start:  mov     si, t_query
        xor     cx, cx
        xor     dx, dx
        call    callout.go              ; the table's checks below
        cmp     cx, 1
        jne     .rest
        mov     di, bx                  ; ES:DI = the table
        or      dx, dx
        jnz     .start
        mov     dx, 0x70
.start: push    es
        mov     ah, 0x52
        int     0x21
        mov     [lol], bx
        mov     ax, es
        pop     es
        cmp     dx, ax
        mov     dx, t_start
        call    puts
        mov     dx, t_no
        ja      .said
        mov     dx, t_yes
.said:  call    puts
        mov     dx, t_table
        call    puts
        mov     bx, es
        cmp     ax, bx
        call    yesno                   ; in the List of Lists' segment
        mov     ax, [es:di]
        call    hex                     ; 0005: DOS 5.00
        push    es
        mov     ah, 0x34
        int     0x21
        mov     ax, bx
        pop     es
        cmp     ax, [es:di + 6]
        call    yesno                   ; its InDOS
        mov     ax, [lol]
        add     ax, 0x66
        cmp     ax, [es:di + 12]
        call    yesno                   ; LoL+66h
.rest:  call    nl
        CALLOUT 'patches 0', 1, 0
        CALLOUT 'patches 1F', 1, 0x1F
        CALLOUT 'remove', 2, 0x1F
        CALLOUT 'size 1', 3, 1
        CALLOUT 'size 2', 3, 2
        CALLOUT 'function 4', 4, 0
        CALLOUT 'driver', 5, 0
        CALLOUT 'function 6', 6, 0
        mov     dx, t_other
        call    puts
        mov     ax, 0x1607              ; another device: nobody answers
        mov     bx, 0x0014
        xor     cx, cx
        xor     dx, dx
        int     0x2F
        call    regs
        mov     ax, 0x4C00
        int     0x21

callout:
        push    dx
        mov     dx, si
        call    puts
        pop     dx
        mov     ax, 0x1607
        mov     bx, 0x0015
        xor     di, di
        mov     es, di
        int     0x2F
        jmp     regs
.go:    push    dx
        mov     dx, si
        call    puts
        pop     dx
        mov     ax, 0x1607
        mov     bx, 0x0015
        int     0x2F
        push    ax
        call    hex
        mov     ax, cx
        call    hex
        pop     ax
        ret

regs:   push    dx                      ; AX BX CX DX, a new line
        push    cx
        push    bx
        call    hex
        pop     ax
        call    hex
        pop     ax
        call    hex
        pop     ax
        call    hex
        jmp     nl

yesno:  mov     dx, t_no                ; after a compare: yes if equal
        jne     .say
        mov     dx, t_yes
.say:   jmp     puts

hex:    push    cx                      ; AX and a blank
        push    dx
        mov     cx, 4
.digit: rol     ax, 1
        rol     ax, 1
        rol     ax, 1
        rol     ax, 1
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   mov     dl, al
        call    putc
        pop     ax
        loop    .digit
        mov     dl, ' '
        call    putc
        pop     dx
        pop     cx
        ret

nl:     mov     dl, 13
        call    putc
        mov     dl, 10
putc:   push    ax
        mov     ah, 2
        int     0x21
        pop     ax
        ret

puts:   push    ax
        mov     ah, 9
        int     0x21
        pop     ax
        ret

t_query:        db 'query: $'
t_start:        db 'start: $'
t_table:        db 'table: $'
t_yes:          db 'yes $'
t_no:           db 'no $'
lol:            dw 0
t_other:        db 'device 14h: $'
