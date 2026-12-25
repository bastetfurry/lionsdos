; SPDX-License-Identifier: GPL-3.0-only
; VCPITEST.COM: a VCPI client as a DOS extender is one. Each call of INT 67h
; AH=DEh with what it returns; then into protected mode with tables of its
; own, the calls of the far entry there, a page it got written and read
; through its own page table, and back. "XMS" lines: KB free, before, with
; pages and after. VCPITEST X takes a page and leaves without giving it back.
        cpu     386
        org     0x100

        mov     ax, 0x4310
        int     0x2F
        mov     [xms], bx
        mov     [xms + 2], es
        push    cs
        pop     es
        cmp     byte [0x80], 2          ; (behind its end is an older one)
        jb      .all
        cmp     byte [0x82], 'x'
        jne     .all
        mov     ax, 0xDE04
        call    v67
        db      '04 kept $'
        jmp     exit
.all:   call    xfree

        mov     ax, 0xDE00
        call    v67
        db      '00 version $'
        jnz     exit
        mov     eax, ebx
        call    hex4
        call    crlf

        mov     ax, cs                  ; tables on a 4 KB boundary: the page
        movzx   eax, ax                 ; directory, page tables 0 and 1
        shl     eax, 4
        mov     [lin], eax
        lea     ebx, [eax + tables + 4095]
        and     bx, 0xF000
        mov     [pdlin], ebx
        sub     ebx, eax
        mov     [pd], bx
        mov     di, bx
        mov     cx, 3 * 2048
        xor     ax, ax
        rep     stosw
        lea     di, [bx + 4096]
        shr     di, 4                   ; ES:DI on a segment of its own
        mov     ax, cs
        add     ax, di
        mov     es, ax
        xor     di, di
        mov     si, gdt_srv
        mov     ax, 0xDE01
        call    v67
        db      '01 interface $'
        mov     [entry], ebx
        cmp     di, 272 * 4             ; the first MB, the HMA, and the
        mov     al, 'n'                 ; server's
        jbe     .few
        mov     al, 'y'
.few:   call    chr
        mov     eax, [es:0x50 * 4]      ; page 50h is where it is
        and     eax, 0xFFFFFF07
        call    hex8
        push    cs
        pop     es
        call    crlf

        mov     ax, 0xDE02
        call    v67
        db      '02 highest page $'
        mov     [top], edx
        mov     al, 'n'
        test    dx, 4095
        jnz     .t2
        mov     al, 'y'
.t2:    call    chr
        call    crlf
        mov     ax, 0xDE03
        call    v67
        db      '03 free pages $'
        mov     [free], edx
        call    crlf

        mov     di, pages               ; 04: eight pages, each another one
        mov     cx, 8
.get:   push    cx
        mov     ax, 0xDE04
        int     0x67
        pop     cx
        or      ah, ah
        jnz     .noget
        mov     [di], edx
        add     di, 4
        cmp     edx, [top]
        ja      .noget
        test    dx, 4095
        jnz     .noget
        loop    .get
.noget: mov     al, cl
        mov     dx, m_got
        call    sayb                    ; 00: got all
        call    distinct
        mov     ax, 0xDE03
        call    v67
        db      '03 fewer: $'
        mov     eax, [free]
        sub     eax, edx
        call    hex4
        call    crlf
        call    xfree

        mov     ax, 0xDE06
        mov     cx, 0x50
        call    v67
        db      '06 page 50 $'
        mov     eax, edx
        call    hex8
        call    crlf
        mov     ax, 0xDE06
        mov     cx, 0x100
        call    v67
        db      '06 page 100 $'
        call    crlf
        mov     ax, 0xDE07
        call    v67
        db      '07 CR0 $'
        mov     eax, ebx
        and     eax, 0x80000001
        call    hex8
        call    crlf
        mov     di, dregs
        mov     ax, 0xDE08
        call    v67
        db      '08 debug registers $'
        call    crlf
        mov     dword [dregs], 0x12345678
        mov     di, dregs
        mov     ax, 0xDE09
        int     0x67
        mov     dword [dregs], 0
        mov     ax, 0xDE08
        call    v67
        db      '09 DR0 $'
        mov     eax, [dregs]
        call    hex8
        call    crlf
        mov     dword [dregs], 0
        mov     ax, 0xDE09
        int     0x67
        mov     ax, 0xDE0A
        call    v67
        db      '0A vectors $'
        mov     al, bl
        call    hex2
        mov     al, cl
        call    hex2
        call    crlf
        mov     ax, 0xDE0B              ; (what they are)
        call    v67
        db      '0B $'
        call    crlf
        mov     ax, 0xDE0D
        call    v67
        db      '0D $'
        call    crlf
        mov     ax, 0xDE05
        mov     edx, 0x100000           ; not one of ours
        call    v67
        db      '05 not given out $'
        call    crlf

        ; protected mode: page table 0 is the server's, 1 shows page 0 of
        ; ours at 400000h
        mov     bx, [pd]
        mov     eax, [pdlin]
        add     eax, 4096
        call    phys
        or      al, 7
        mov     [bx], eax
        mov     eax, [pdlin]
        add     eax, 8192
        call    phys
        or      al, 7
        mov     [bx + 4], eax
        mov     eax, [pages]
        or      al, 7
        mov     [bx + 8192], eax
        mov     eax, [pdlin]
        call    phys
        mov     [cr3v], eax
        mov     eax, [lin]
        mov     ebx, gdt_code           ; bases
        call    base
        mov     ebx, gdt_data
        call    base
        mov     ebx, gdt_tss
        push    eax
        add     eax, tss
        call    base
        pop     eax
        lea     ecx, [eax + gdt]
        mov     [gdtr + 2], ecx
        lea     ecx, [eax + idt]
        mov     [idtr + 2], ecx
        lea     ecx, [eax + gdtr]
        mov     [gdtp], ecx
        lea     ecx, [eax + idtr]
        mov     [idtp], ecx
        mov     cx, 100                 ; there and back, a hundred times
trip:   push    cx
        cli
        mov     [ssave], ss
        mov     [spsave], sp
        mov     esi, [lin]
        add     esi, switch
        mov     ax, 0xDE0C
        mov     ebp, 0x11223344
        int     0x67
        jmp     exit                    ; (never)
v86:    sti
        cmp     ebp, 0x11223344         ; it keeps the registers
        jne     .bad
        pop     cx
        inc     word [trips]
        loop    trip
.bad:
after:  mov     dx, m_pm
        mov     ah, 9
        int     0x21
        mov     ax, [trips]
        call    hex4
        mov     al, ' '
        call    chr
        mov     al, [res]               ; AH of 03, 04, 05, 0D there
        call    hex2
        mov     al, [res + 1]
        call    hex2
        mov     al, [res + 2]
        call    hex2
        mov     al, [res + 3]
        call    hex2
        mov     eax, [seen]             ; what the page kept
        call    hex8
        call    crlf

        mov     si, pages + 4           ; 05: all back, not in order
        mov     cx, 7
.put:   mov     edx, [si]
        add     si, 4
        mov     ax, 0xDE05
        int     0x67
        or      ah, ah
        jnz     .noput
        loop    .put
        mov     edx, [pages]
        mov     ax, 0xDE05
        int     0x67
.noput: mov     al, cl
        add     al, ah
        mov     dx, m_put
        call    sayb
        call    crlf
        mov     edx, [pages]
        mov     ax, 0xDE05
        call    v67
        db      '05 twice $'
        call    crlf
        mov     ax, 0xDE03
        call    v67
        db      '03 as before: $'
        mov     eax, [free]
        sub     eax, edx
        call    hex4
        call    crlf
        call    xfree

        xor     cx, cx                  ; all there are, and all back
.all:   mov     ax, 0xDE04
        int     0x67
        or      ah, ah
        jnz     .full
        inc     cx
        jmp     .all
.full:  mov     dx, m_all
        mov     al, ah
        call    sayb
        mov     al, 'y'
        cmp     cx, [free]
        je      .same
        mov     al, 'n'
.same:  call    chr
        call    crlf
        call    xfree
        mov     edx, [top]              ; each page there can be, downwards
.down:  push    edx
        mov     ax, 0xDE05
        int     0x67
        pop     edx
        sub     edx, 4096
        cmp     edx, 0x100000
        jae     .down
        mov     ax, 0xDE03
        call    v67
        db      '03 as before: $'
        mov     eax, [free]
        sub     eax, edx
        call    hex4
        call    crlf
        call    xfree
exit:   mov     ax, 0x4C00
        int     0x21

; INT 67h, then the text after the call and AH; ZF if AH = 0. Keeps what the
; call returned.
v67:    int     0x67
        mov     [ahv], ah
        pop     bp
        push    ax
        push    edx
        mov     dx, bp
        mov     ah, 9
        int     0x21
.end:   inc     bp
        cmp     byte [cs:bp - 1], '$'
        jne     .end
        mov     al, [cs:ahv]
        call    hex2
        pop     edx
        pop     ax
        cmp     byte [cs:ahv], 0
        jmp     bp

; DX = a text, AL in hex
sayb:   push    ax
        mov     ah, 9
        int     0x21
        pop     ax
        jmp     hex2

; the pages in [pages]: all different?
distinct:
        mov     si, pages
        mov     cx, 7
.one:   lea     di, [si + 4]
        push    cx
.other: mov     eax, [si]
        cmp     eax, [di]
        je      .same
        add     di, 4
        loop    .other
        pop     cx
        add     si, 4
        loop    .one
        mov     al, 'y'
        call    chr
        jmp     crlf
.same:  pop     cx
        mov     al, 'n'
        call    chr
        jmp     crlf

xfree:  mov     ah, 8
        call    far [xms]
        push    dx
        mov     dx, m_xms
        mov     ah, 9
        int     0x21
        pop     ax
        mov     cx, [xfirst]
        or      cx, cx
        jnz     .diff
        mov     [xfirst], ax
        mov     cx, ax
.diff:  sub     cx, ax
        mov     ax, cx
        call    hex4
        jmp     crlf

; EAX = a linear address below 1 MB: where it is
phys:   push    ebx
        push    ecx
        shr     eax, 12
        mov     cx, ax
        mov     ax, 0xDE06
        int     0x67
        mov     eax, edx
        pop     ecx
        pop     ebx
        ret

; the descriptor at EBX gets base EAX
base:   push    eax
        mov     [bx + 2], ax
        shr     eax, 16
        mov     [bx + 4], al
        mov     [bx + 7], ah
        pop     eax
        ret

hex8:   push    eax
        shr     eax, 16
        call    hexw
        pop     eax
hex4:   call    hexw
        mov     al, ' '
        jmp     chr
hexw:   push    ax
        mov     al, ah
        call    hexb
        pop     ax
        jmp     hexb
hex2:   call    hexb
        mov     al, ' '
        jmp     chr
hexb:   push    ax
        shr     al, 4
        call    .n
        pop     ax
.n:     and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     chr
        add     al, 7
chr:    push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
crlf:   mov     al, 13
        call    chr
        mov     al, 10
        jmp     chr

        bits    32
pm:     mov     ax, gdt_data - gdt
        mov     ds, ax
        mov     ss, ax
        movzx   esp, word [spsave]
        mov     ax, gdt_flat - gdt
        mov     es, ax
        mov     ebx, res
        mov     ax, 0xDE03
        call    far dword [far_entry]
        mov     [res], ah
        mov     ax, 0xDE04
        call    far dword [far_entry]
        mov     [res + 1], ah
        mov     ax, 0xDE05
        call    far dword [far_entry]
        mov     [res + 2], ah
        mov     ax, 0xDE0D
        call    far dword [far_entry]
        mov     [res + 3], ah
        mov     dword [es:0x400000], 0xCAFEF00D
        mov     eax, [es:0x400000]
        mov     [seen], eax
        movzx   eax, word [ssave]
        movzx   ecx, word [spsave]
        push    eax                     ; GS, FS, DS, ES: all CS = SS
        push    eax
        push    eax
        push    eax
        push    eax                     ; SS
        push    ecx                     ; ESP
        push    ecx                     ; (the flags)
        push    eax                     ; CS
        push    dword v86
        mov     ax, gdt_flat - gdt
        mov     ds, ax
        mov     ax, 0xDE0C
        call    far dword [ss:far_entry]
        bits    16

        align   8, db 0
gdt:    dq      0
gdt_code: dw    0xFFFF, 0, 0x9A00, 0x0040
gdt_data: dw    0xFFFF, 0, 0x9200, 0x0040
gdt_tss: dw     0x67, 0, 0x8900, 0
gdt_flat: dw    0xFFFF, 0, 0x9200, 0x00CF
gdt_srv: times 3 dq 0
gdtr:   dw      $ - gdt - 1
        dd      0
idtr:   dw      7
        dd      0
idt:    dq      0
tss:    times 26 dd 0
switch:
cr3v:   dd      0
gdtp:   dd      0
idtp:   dd      0
        dw      0, gdt_tss - gdt
        dd      pm
        dw      gdt_code - gdt
far_entry:
entry:  dd      0
        dw      gdt_srv - gdt
m_got:  db      '04 eight pages $'
m_put:  db      '05 eight pages $'
m_all:  db      '04 all pages $'
m_pm:   db      '0C trips $'
m_xms:  db      'XMS less by $'
xms:    dd      0
xfirst: dw      0
lin:    dd      0
pdlin:  dd      0
pd:     dw      0
top:    dd      0
free:   dd      0
seen:   dd      0
trips:  dw      0
ssave:  dw      0
spsave: dw      0
ahv:    db      0
res:    times 4 db 0xFF
dregs:  times 8 dd 0
pages:  times 8 dd 0
tables:
