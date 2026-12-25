; SPDX-License-Identifier: GPL-3.0-only
; WINIMP.COM file: what Windows in 386 enhanced mode does with a memory
; manager as it starts and ends, without Windows: INT 2Fh AX=1605h, the
; address of the EMM import structure (IOCTL of EMMXXXX0), V86 mode off and
; on again through the callback, AX=1606h. WINIMP file S: as standard mode
; (DX bit 0); WINIMP file 3: as Windows 3.0. Prints what came back, and writes the structure to the file.
;
; modes: CR0's bit 0 before, in between, after. "device": EMMXXXX0 is there
; before, while Windows would run, after. "instances", with startup info:
; the List of Lists' first upper memory block is among the instance data (y),
; and a piece of it lies in DOS's swappable data area (n), which Windows
; knows itself: overlapping pieces make its VMM forget others.
        cpu     386
        org     0x100

        call    device
        mov     [dev0], al
        smsw    ax
        and     al, 1
        mov     [pe0], al
        cmp     byte [0x80], 0
        je      quit
        mov     si, 0x82                ; the file's name; S behind it
.name:  lodsb
        cmp     al, ' '
        je      .std
        cmp     al, 13
        jne     .name
        jmp     .end
.std:   lodsb                           ; (a blank is left before a ">", too)
        dec     si
        or      al, 0x20
        cmp     al, '3'                 ; (has that bit)
        jne     .s
        mov     word [winver], 0x0300
        jmp     .end
.s:     cmp     al, 's'
        jne     .end
        mov     byte [flag], 1
.end:   mov     byte [si - 1], 0

        push    ds
        push    es
        xor     bx, bx
        mov     es, bx
        mov     ds, bx
        xor     si, si
        xor     cx, cx
        mov     dx, [cs:flag]
        mov     di, [cs:winver]
        mov     ax, 0x1605
        int     0x2F
        mov     [cs:back], si
        mov     [cs:back + 2], ds
        mov     [cs:info], bx
        mov     [cs:info + 2], es
        mov     [cs:refuse], cx
        pop     es
        pop     ds
        call    device
        mov     [dev1], al
        mov     dx, name
        mov     ax, 0x3D00
        int     0x21
        jc      .noioctl
        mov     bx, ax
        mov     dx, buf
        mov     cx, 6
        mov     byte [buf], 1
        mov     ax, 0x4402
        int     0x21
        jc      .close
        mov     eax, [buf]
        mov     [addr], eax
        mov     ax, [buf + 4]
        mov     [ver], ax
.close: mov     ah, 0x3E
        int     0x21
.noioctl:
        cmp     dword [back], 0
        je      .noback
        cli
        mov     ax, 0
        call    switch
        setc    [cf]
        smsw    ax
        and     al, 1
        mov     [pe1], al
        mov     ax, 1
        call    switch
        sti
.noback:
        smsw    ax
        and     al, 1
        mov     [pe2], al
        push    ds
        push    es
        mov     dx, [flag]
        mov     ax, 0x1606
        int     0x2F
        pop     es
        pop     ds
        call    device
        mov     [dev2], al

        mov     eax, [addr]             ; the structure, 4 KB of it
        or      eax, eax
        jz      .show
        mov     [gdt + 0x12], ax
        shr     eax, 16
        mov     [gdt + 0x14], al
        mov     [gdt + 0x17], ah
        xor     eax, eax
        mov     ax, cs
        shl     eax, 4
        add     eax, buf
        mov     [gdt + 0x1A], ax
        shr     eax, 16
        mov     [gdt + 0x1C], al
        mov     si, gdt
        mov     cx, 2048
        mov     ah, 0x87
        int     0x15
        mov     dx, 0x82
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jc      .show
        mov     bx, ax
        mov     dx, buf
        mov     cx, [buf + 2]
        mov     ah, 0x40
        int     0x21
        mov     ah, 0x3E
        int     0x21
.show:  mov     si, m_ref
        mov     ax, [refuse]
        call    line
        mov     si, m_back
        mov     al, [back + 2]
        or      al, [back + 3]
        call    flag1
        mov     si, m_info
        mov     al, [info + 2]
        or      al, [info + 3]
        call    flag1
        mov     si, m_ver
        mov     ax, [ver]
        call    line
        mov     si, m_dev
        call    text
        mov     al, [dev0]
        call    digit
        mov     al, [dev1]
        call    digit
        mov     al, [dev2]
        call    digit
        mov     si, m_mode
        call    text
        mov     al, [pe0]
        call    digit
        mov     al, [pe1]
        call    digit
        mov     al, [pe2]
        call    digit
        mov     al, [cf]
        call    digit
        les     di, [info]              ; the startup structure: version, the
        mov     ax, es                  ; VxD's name
        or      ax, ax
        jz      .crlf
        mov     si, m_vxd
        call    text
        mov     ax, [es:di]
        call    hex
        lds     si, [es:di + 6]
        mov     ax, ds
        or      ax, ax
        jz      .none
        call    text
.none:  push    cs
        pop     ds
        mov     si, m_inst
        call    text
        mov     ah, 0x52
        int     0x21
        mov     bp, es                  ; DOS's segment
        lea     dx, [bx + 0x66]
        les     di, [info]
        les     di, [es:di + 14]
        mov     ax, es
        or      ax, di
        jz      .inst
.piece: cmp     dword [es:di], 0
        je      .inst
        cmp     [es:di + 2], bp
        jne     .next
        mov     ax, [es:di]
        mov     bx, ax
        add     bx, [es:di + 4]         ; AX to BX: a piece
        cmp     dx, ax
        jb      .sda
        cmp     dx, bx
        jae     .sda
        mov     byte [i_umb], 1
.sda:   cmp     bx, 0x320               ; the SDA, the part at each INT 21h
        jbe     .next
        cmp     ax, 0x320 + 0x73A
        jae     .next
        mov     byte [i_sda], 1
.next:  add     di, 6
        jmp     .piece
.inst:  mov     al, [i_umb]
        call    flag2
        mov     al, [i_sda]
        call    flag2
.crlf:  mov     si, m_crlf
        call    text
quit:   mov     ax, 0x4C00
        int     0x21

switch: push    ds
        push    es
        push    di
        push    si
        push    bp
        call    far [back]
        pop     bp
        pop     si
        pop     di
        pop     es
        pop     ds
        ret

; AL = 1: EMMXXXX0 is there
device: mov     dx, name
        mov     ax, 0x3D00
        int     0x21
        mov     cl, 0
        jc      .no
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        mov     cl, 1
.no:    mov     al, cl
        ret

line:   push    ax
        call    text
        pop     ax
hex:    mov     cx, 4
.d:     rol     ax, 4
        push    ax
        and     al, 15
        cmp     al, 10
        sbb     al, 0x69
        das
        call    chr
        pop     ax
        loop    .d
        ret
flag1:  push    ax
        call    text
        pop     ax
        or      al, al
        mov     al, 'n'
        jz      chr
        mov     al, 'y'
        jmp     chr
flag2:  or      al, al
        mov     al, 'n'
        jz      chr
        mov     al, 'y'
        jmp     chr
digit:  add     al, '0'
chr:    mov     dl, al
        mov     ah, 2
        int     0x21
        ret
text:   lodsb                           ; DS:SI up to a zero
        or      al, al
        jz      .ret
        call    chr
        jmp     text
.ret:   ret

m_ref:  db      'refused ', 0
m_back: db      13, 10, 'callback ', 0
m_info: db      13, 10, 'startup info ', 0
m_ver:  db      13, 10, 'import version ', 0
m_dev:  db      13, 10, 'device ', 0
m_mode: db      13, 10, 'modes ', 0
m_vxd:  db      13, 10, 'vxd ', 0
m_inst: db      13, 10, 'instances ', 0
i_umb:  db      0
i_sda:  db      0
m_crlf: db      13, 10, 0
name:   db      'EMMXXXX0', 0
flag:   dw      0
winver: dw      0x030B
back:   dd      0
info:   dd      0
refuse: dw      0
addr:   dd      0
ver:    dw      0
dev0:   db      0
dev1:   db      0
dev2:   db      0
pe0:    db      0
pe1:    db      0
pe2:    db      0
cf:     db      0
gdt:    times 16 db 0
        dw      0xFFFF, 0, 0x9300, 0
        dw      0xFFFF, 0, 0x9300, 0
        times 16 db 0
buf:
