; SPDX-License-Identifier: GPL-3.0-only
; VDSTEST.COM: every call of the Virtual DMA Services (INT 4Bh AH=81h) and
; what comes back, a line each: "name dx: ok" or the error, then the
; descriptor: size, buffer (0, or b if it has a number), and the physical
; address: "same" as the linear one, or "other" with its place in the page.
; Memory: low (the program's own), an upper memory block, and the page
; border before it, where physical memory is not in one piece.
        cpu     386
        org     0x100

%macro line 2-3 0               ; the text, AX; DX
        mov     si, %%t
        mov     ax, %2
        mov     dx, %3
        call    call_
        jmp     %%on
%%t:    db      %1, 0
%%on:
%endmacro
%macro region 2                 ; linear address, size
        mov     eax, %1
        mov     [dds + 4], eax
        mov     dword [dds], %2
        mov     dword [dds + 8], 0
        mov     dword [dds + 12], 0x55555555
%endmacro

start:  mov     ah, 0x4A
        mov     bx, 0x1000
        int     0x21
        xor     ax, ax
        mov     es, ax
        mov     al, [es:0x47B]
        and     al, 0x20
        mov     si, t_bit
        call    puts
        call    hex2
        call    crlf
        test    al, 0x20
        jnz     .there
        mov     ax, 0x4C01
        int     0x21
.there: push    cs
        pop     es
        mov     eax, 0
        mov     ax, cs
        shl     eax, 4
        mov     [me], eax
        mov     ax, 0x5803              ; an upper block, high only
        mov     bx, 1
        int     0x21
        mov     ax, 0x5801
        mov     bx, 0x40
        int     0x21
        mov     ah, 0x48
        mov     bx, 0x200
        int     0x21
        jc      .noumb
        cmp     ax, 0xA000
        jb      .noumb
        mov     bx, ax
        movzx   eax, ax
        shl     eax, 4
        mov     [umb], eax
        push    ds                      ; some text in it
        push    cs
        pop     ds
        mov     es, bx
        xor     di, di
        mov     cx, 0x2000
        mov     al, 'u'
        rep     stosb
        pop     ds
        push    cs
        pop     es
        mov     eax, [umb]              ; the first page border from C000h on
        mov     eax, 0xC0000            ; where memory is in two pieces:
.edge:  add     eax, 0x1000             ; asked of the lock call
        cmp     eax, 0xF0000
        jae     .noumb
        mov     [edge], eax
        push    eax
        lea     ebx, [eax - 0x800]
        region  ebx, 0x1000
        mov     ax, 0x8103
        mov     dx, 4
        mov     di, dds
        int     0x4B
        pop     eax
        jnc     .edge
        jmp     short .umbdone
.noumb: mov     si, t_noumb
        call    puts
        call    crlf
.umbdone:
        mov     ax, 0x5801
        xor     bx, bx
        int     0x21
        mov     ax, 0x5803
        xor     bx, bx
        int     0x21

        mov     bx, 0x1234              ; ---- the version
        mov     cx, bx
        mov     si, bx
        mov     di, bx
        mov     dx, 0
        mov     ax, 0x8102
        int     0x4B
        pushf
        push    dx
        push    di
        push    si
        push    ax
        mov     si, t_ver
        call    puts
        pop     ax
        call    hex4
        call    blank
        pop     ax
        call    hex4
        pop     ax
        call    hex4
        call    blank
        pop     ax
        call    hex4
        popf
        call    cy
        call    crlf
        line    "02 reserved", 0x8102, 1

        mov     eax, [me]               ; ---- lock and unlock
        add     eax, 0x8010
        region  eax, 0x1000
        line    "03 low", 0x8103
        line    "04 low", 0x8104
        line    "04 again", 0x8104
        line    "03 low, no buffer", 0x8103, 0x0C
        line    "03 reserved 1", 0x8103, 1
        line    "03 reserved 40", 0x8103, 0x40
        line    "04 reserved 1", 0x8104, 1
        line    "04 reserved 4", 0x8104, 4
        mov     word [dds + 10], 7
        line    "04 no such buffer", 0x8104
        region  0, 0x1000
        mov     word [dds + 8], cs
        mov     dword [dds + 4], 0x8010
        line    "03 segment", 0x8103
        region  0, 0x100                ; an offset beyond 64 KB
        mov     word [dds + 8], 0x1000
        mov     dword [dds + 4], 0x20000
        line    "03 far offset", 0x8103
        region  0x4FF00, 0x200          ; ---- 64 KB, 128 KB borders
        line    "03 border", 0x8103, 4
        line    "03 border 64", 0x8103, 0x14
        region  0x4FF00, 0x200
        line    "03 border 128", 0x8103, 0x24
        region  0x5FF00, 0x200
        line    "03 border 128 there", 0x8103, 0x24
        region  0x4FF00, 0x200
        line    "03 border 64, buffer", 0x8103, 0x10
        line    "04 it", 0x8104
        region  0x4FF00, 0x8000
        line    "03 border 64, large", 0x8103, 0x10
        region  0x1000, 0
        line    "03 nothing", 0x8103
        region  0x200000, 0x1000        ; extended memory
        line    "03 extended", 0x8103
        region  0x200000, 0x20000
        line    "03 extended, large", 0x8103, 4
        region  0xFFFF0, 0x20
        line    "03 1 MB border", 0x8103, 4

        cmp     dword [umb], 0          ; ---- upper memory
        je      .noup
        region  [umb], 0x800
        line    "03 upper", 0x8103, 4
        mov     ebx, [edge]
        sub     ebx, 0x800
        region  ebx, 0x1000
        line    "03 edge, no buffer", 0x8103, 4
        region  ebx, 0x1000
        line    "03 edge", 0x8103
        call    save
        region  ebx, 0x1000
        line    "03 edge again", 0x8103
        region  ebx, 0x1000
        line    "07 meanwhile", 0x8107
        region  ebx, 0x1000
        line    "04 without number", 0x8104
        call    restore
        mov     dword [dds + 12], 0x1234
        line    "04 another address", 0x8104
        call    restore
        line    "04 edge", 0x8104
        line    "04 edge again", 0x8104
        region  ebx, 0x5000
        line    "03 edge, large", 0x8103
        region  ebx, 0x5000             ; ---- scatter and gather
        mov     dword [dds + 12], 8
        line    "05 regions", 0x8105
        call    list
        line    "06 regions", 0x8106
        region  ebx, 0x5000
        mov     dword [dds + 12], 1
        line    "05 one entry", 0x8105
        call    used
        region  ebx, 0x2000
        mov     dword [dds + 12], 8
        line    "05 pages", 0x8105, 0x40
        call    pages
        line    "06 pages", 0x8106, 0x40
        region  ebx, 0x2000
        mov     dword [dds + 12], 2
        line    "05 pages, few", 0x8105, 0x40
        call    used
        region  ebx, 0x2000
        mov     dword [dds + 12], 8
        line    "05 pages, present", 0x8105, 0xC0
        call    used
.noup:  mov     eax, [me]
        add     eax, 0x8010
        region  eax, 0x3000
        mov     dword [dds + 12], 8
        line    "05 low", 0x8105
        call    list
        mov     eax, [dds + 4]
        region  eax, 0
        mov     dword [dds + 12], 8
        line    "05 nothing", 0x8105
        call    used
        mov     eax, [dds + 4]
        region  eax, 0x1000
        mov     dword [dds + 12], 0
        line    "05 no entries", 0x8105
        call    used
        line    "05 reserved", 0x8105, 2
        line    "06 reserved", 0x8106, 2

        mov     eax, [me]               ; ---- the buffer
        add     eax, text
        region  eax, 16
        line    "07 with copy", 0x8107, 2
        call    save
        line    "07 twice", 0x8107
        line    "03 low meanwhile", 0x8103
        call    restore
        mov     eax, [me]
        add     eax, back
        mov     [dds + 4], eax
        mov     dword [dds], 16
        xor     bx, bx
        xor     cx, cx
        line    "0A out", 0x810A
        call    show
        mov     cx, 0x3FF8
        line    "0A too far", 0x810A
        mov     cx, 0x3FF0
        line    "0A the end", 0x810A
        mov     bx, 1
        xor     cx, cx
        line    "0A 64 KB on", 0x810A
        xor     bx, bx
        mov     eax, [me]
        add     eax, text + 1
        mov     [dds + 4], eax
        mov     dword [dds], 15
        mov     cx, 1
        line    "09 in", 0x8109
        line    "09 reserved", 0x8109, 2
        line    "0A reserved", 0x810A, 2
        mov     eax, [me]
        add     eax, back
        mov     [dds + 4], eax
        mov     dword [dds], 16
        mov     dword [dds + 4], 0x600FF8 ; to extended memory and back,
        xor     cx, cx                  ; over a page's border
        line    "0A to extended", 0x810A
        mov     cx, 0x20
        line    "09 from extended", 0x8109
        mov     eax, [me]
        add     eax, back
        mov     [dds + 4], eax
        line    "0A out again", 0x810A
        call    show
        xor     cx, cx
        line    "08 with copy", 0x8108, 2
        call    show
        line    "08 again", 0x8108
        line    "0A none", 0x810A
        line    "09 none", 0x8109
        region  0, 0x4001
        line    "07 too large", 0x8107
        region  0, 0x4000
        line    "07 all", 0x8107
        line    "08 all", 0x8108
        region  0, 0
        line    "07 nothing", 0x8107
        line    "08 nothing", 0x8108
        line    "07 reserved", 0x8107, 1
        line    "08 reserved", 0x8108, 1

        mov     bx, 8                   ; ---- translation
        line    "0B channel 8", 0x810B
        line    "0C channel 8", 0x810C
        mov     bx, 1
        line    "0C not off", 0x810C
        line    "0B off", 0x810B
        line    "0B off", 0x810B
        line    "0C on", 0x810C
        line    "0C on", 0x810C
        line    "0C on", 0x810C
        line    "0B reserved", 0x810B, 1
        line    "0C reserved", 0x810C, 1
        mov     bp, 0                   ; how often
.off:   mov     ax, 0x810B
        mov     bx, 1
        xor     dx, dx
        int     0x4B
        jc      .over
        inc     bp
        cmp     bp, 0x1000
        jb      .off
.over:  mov     si, t_count
        call    puts
        push    ax
        mov     ax, bp
        call    hex4
        call    blank
        pop     ax
        call    hex2
        call    crlf
.on:    or      bp, bp
        jz      .rest
        mov     ax, 0x810C
        mov     bx, 1
        xor     dx, dx
        int     0x4B
        dec     bp
        jmp     .on
.rest:  line    "00", 0x8100
        line    "01", 0x8101
        line    "0D", 0x810D
        line    "FF", 0x81FF
        mov     ax, 0x4C00
        int     0x21

; the call, and what comes of it. Keeps BX, CX, EAX
call_:  push    eax
        push    ebx
        push    ecx
        call    puts
        push    ax
        mov     al, ' '
        call    putc
        mov     ax, dx
        call    hex2
        mov     al, ':'
        call    putc
        call    blank
        pop     ax
        push    ax
        mov     di, dds
        push    cs
        pop     es
        push    ax
        or      al, 1                   ; ZF clear before
        pop     ax
        int     0x4B
        pushf
        jnc     .ok
        push    ax
        mov     si, t_err
        call    puts
        pop     ax
        call    hex2
        jmp     short .which
.ok:    mov     si, t_ok
        call    puts
.which: popf
        pop     bx
        jnz     .nz
        cmp     bl, 0x0C
        jne     .nz
        mov     si, t_zero
        call    puts
.nz:    cmp     bl, 3
        je      .dds
        cmp     bl, 4
        je      .dds
        cmp     bl, 7
        je      .dds
        cmp     bl, 8
        je      .dds
        cmp     bl, 5
        je      .size
.end:   call    crlf
        pop     ecx
        pop     ebx
        pop     eax
        ret
.size:  call    blank
        mov     eax, [dds]
        call    hex8
        jmp     .end
.dds:   call    blank
        mov     eax, [dds]
        call    hex8
        call    blank
        mov     al, '0'
        cmp     word [dds + 10], 0
        je      .none
        mov     al, 'b'
.none:  call    putc
        call    blank
        mov     eax, [dds + 12]
        call    phys
        jmp     .end

; the descriptor put aside, and back
save:   pushad
        mov     si, dds
        mov     di, kept
        jmp     short restore.copy
restore:
        pushad
        mov     si, kept
        mov     di, dds
.copy:  mov     cx, 8
        rep     movsw
        popad
        ret

; EAX = a physical address
phys:   push    ebx
        cmp     eax, 0x55555555
        mov     si, t_unset
        je      .say
        movzx   ebx, word [dds + 8]
        shl     ebx, 4
        add     ebx, [dds + 4]
        cmp     eax, ebx
        mov     si, t_same
        je      .say
        mov     si, t_other
        call    puts
        and     ax, 0xFFF
        call    hex4
        pop     ebx
        ret
.say:   call    puts
        pop     ebx
        ret

used:   mov     si, t_used
        call    puts
        mov     ax, [dds + 14]
        call    hex4
        jmp     crlf
; the regions: sizes, the sum of what lies as it seems
list:   pushad
        call    used
        mov     cx, [dds + 14]
        mov     ebx, [dds + 4]
        mov     di, dds + 16
.each:  jcxz    .end
        mov     si, t_same
        cmp     [di], ebx
        je      .say
        mov     si, t_other
.say:   call    blank
        call    puts
        call    blank
        mov     eax, [di + 4]
        add     ebx, eax
        call    hex8
        add     di, 8
        dec     cx
        jmp     .each
.end:   call    crlf
        popad
        ret
; the page-table entries: "same" ones, and their low bits
pages:  pushad
        push    bx
        call    used
        pop     ax
        call    blank
        mov     ebx, [dds + 4]
        and     ebx, ~0xFFF
        mov     cx, [dds + 14]
        mov     di, dds + 16
.each:  jcxz    .end
        mov     eax, [di]
        and     eax, ~0xFFF
        mov     si, t_same
        cmp     eax, ebx
        je      .say
        mov     si, t_other
.say:   call    puts
        call    blank
        mov     ax, [di]
        and     ax, 0xFFF
        call    hex4
        call    blank
        add     ebx, 0x1000
        add     di, 4
        dec     cx
        jmp     .each
.end:   call    crlf
        popad
        ret

show:   pushad
        mov     si, back
        mov     cx, 16
.c:     lodsb
        call    putc
        loop    .c
        call    crlf
        mov     di, back
        mov     cx, 16
        mov     al, '.'
        rep     stosb
        popad
        ret

cy:     mov     al, 'n'
        jnc     .put
        mov     al, 'y'
.put:   push    ax
        call    blank
        pop     ax
        jmp     putc

blank:  push    ax
        mov     al, ' '
        call    putc
        pop     ax
        ret
crlf:   push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret
puts:   push    ax
.next:  lodsb
        or      al, al
        jz      .ret
        call    putc
        jmp     .next
.ret:   pop     ax
        ret
putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
hex8:   push    eax
        shr     eax, 16
        call    hex4
        pop     eax
hex4:   push    ax
        mov     al, ah
        call    hex2
        pop     ax
hex2:   push    ax
        shr     al, 4
        call    .digit
        pop     ax
        push    ax
        and     al, 15
        call    .digit
        pop     ax
        ret
.digit: cmp     al, 10
        jb      .d
        add     al, 7
.d:     add     al, '0'
        jmp     putc

t_bit:  db      '40:7B bit 5 ', 0
t_noumb: db     'no upper memory', 0
t_ver:  db      '02 version ', 0
t_count: db     '0B off at most ', 0
t_ok:   db      'ok', 0
t_err:  db      'error ', 0
t_zero: db      ' zero', 0
t_unset: db     '-', 0
t_same: db      'same', 0
t_other: db     'other ', 0
t_used: db      '   used ', 0
text:   db      'sixteen letters!'
back:   times 16 db '.'
me:     dd      0
umb:    dd      0
edge:   dd      0
kept:   times 4 dd 0
        align   4
dds:    times 256 db 0
