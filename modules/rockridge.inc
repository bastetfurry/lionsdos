; SPDX-License-Identifier: GPL-3.0-only
; Rock Ridge (RRIP, on SUSP, the System Use Sharing Protocol), for
; CDEX.KMD: the POSIX names Linux's tools write, in "NM" entries of the
; System Use area at the end of the primary tree's own records (no second
; tree as Joliet's), perhaps continued in a sector of their own ("CE"). The
; disc has them if its root's "." record begins its area with "SP" (check
; bytes BEh EFh, and how many bytes each area skips). The names are bytes,
; in UTF-8 as Linux writes them; up to 255.

rrlen:  dw      0                       ; the name's bytes so far, in jm
rrcnt:  dw      0                       ; characters the request may take
rrce_blk: dd    0                       ; a continuation: its sector,
rrce_off: dw    0                       ; where in it, how long
rrce_len: dw    0
rrnm:   db      0                       ; an NM entry seen
rrce:   db      0                       ; and a CE
rrhops: db      0                       ; CEs followed
rrbad:  db      '\/:*?"<>|', 0          ; not in a Windows name: "_"

; Has the disc of drv Rock Ridge? D.rr, D.rrskip. Reads its root to buf
rrcheck:
        mov     bx, [drv]
        cmp     byte [bx + D.hs], 0
        jne     .ret
        mov     ax, [bx + D.root]
        mov     dx, [bx + D.root + 2]
        call    readsec
        jc      .ret
        cmp     byte [buf + 32], 1      ; ".": a name of one byte, so its
        jne     .ret                    ; area at 34
        cmp     word [buf + 34], 'SP'
        jne     .ret
        cmp     word [buf + 38], 0xEFBE
        jne     .ret
        mov     al, [buf + 40]
        mov     bx, [drv]
        mov     [bx + D.rrskip], al
        mov     byte [bx + D.rr], 1
.ret:   ret

; The Rock Ridge name of record SI (in buf) to the request's name, in
; Unicode. Carry if it has none.
rrname: xor     ax, ax
        mov     [rrlen], ax
        mov     [rrnm], ax              ; and rrce
        mov     [rrhops], al
        mov     cl, [si + 32]           ; the area: after the name, padded
        xor     ch, ch                  ; to an even offset, and the skip
        mov     di, 33
        add     di, cx
        test    cl, 1
        jnz     .odd
        inc     di
.odd:   mov     bx, [drv]
        mov     al, [bx + D.rrskip]
        xor     ah, ah
        add     di, ax
        mov     cl, [si]                ; up to the record's end
        sub     cx, di
        jbe     .none
        add     si, di
        call    rrarea
.more:  cmp     byte [rrce], 0
        je      .end
        mov     byte [rrce], 0
        inc     byte [rrhops]
        cmp     byte [rrhops], 4        ; (a disc that goes round)
        ja      .end
        mov     ax, [rrce_blk]
        mov     dx, [rrce_blk + 2]
        call    readj
        jc      .end
        mov     si, [rrce_off]
        mov     cx, 2048
        sub     cx, si
        jbe     .end
        cmp     cx, [rrce_len]
        jbe     .len
        mov     cx, [rrce_len]
.len:   add     si, jbuf
        call    rrarea
        jmp     .more
.end:   cmp     byte [rrnm], 0
        je      .none
        jmp     utf8
.none:  stc
        ret

; The entries at SI, CX bytes: NM's names to jm, a CE to rrce_
rrarea:
.next:  cmp     cx, 4
        jb      .ret
        mov     al, [si + 2]            ; the entry's length
        xor     ah, ah
        cmp     ax, 4
        jb      .ret
        cmp     ax, cx
        ja      .ret
        cmp     word [si], 'NM'
        jne     .ce
        test    byte [si + 4], 6        ; "." or "..": none of ours
        jnz     .skip
        mov     byte [rrnm], 1
        push    si
        push    cx
        push    ax
        mov     cx, ax
        sub     cx, 5
        jbe     .added
        add     si, 5
        mov     di, [rrlen]
        mov     ax, 256
        sub     ax, di
        cmp     cx, ax
        jbe     .fits
        mov     cx, ax
.fits:  add     [rrlen], cx
        add     di, jm
        push    cs
        pop     es
        rep     movsb
.added: pop     ax
        pop     cx
        pop     si
        jmp     short .skip
.ce:    cmp     word [si], 'CE'
        jne     .st
        mov     byte [rrce], 1
        push    ax
        mov     ax, [si + 4]            ; each both-endian: the first half
        mov     [rrce_blk], ax
        mov     ax, [si + 6]
        mov     [rrce_blk + 2], ax
        mov     ax, [si + 12]
        mov     [rrce_off], ax
        mov     ax, [si + 20]
        mov     [rrce_len], ax
        pop     ax
        jmp     short .skip
.st:    cmp     word [si], 'ST'         ; the area ends
        je      .ret
.skip:  add     si, ax
        sub     cx, ax
        jmp     .next
.ret:   ret

; jm's rrlen bytes of UTF-8 to the request's name in Unicode, 0 at the end:
; U+FFFD for what is not UTF-8 or is beyond 16 bits (LFN.KMD shows it as a
; diamond), "_" for what a Windows name may not have. Clears carry.
utf8:   les     di, [rqp]
        add     di, FSQ.name
        mov     si, jm
        mov     cx, [rrlen]
        mov     word [rrcnt], 255
.char:  or      cx, cx
        jz      .end
        cmp     word [rrcnt], 0
        je      .end
        lodsb
        dec     cx
        xor     ah, ah
        cmp     al, 0x80
        jb      .ascii
        cmp     al, 0xC0
        jb      .bad                    ; a stray continuation
        mov     bl, 1                   ; BL = bytes to follow
        and     al, 0x1F
        mov     dl, [si - 1]
        cmp     dl, 0xE0
        jb      .cont
        mov     bl, 2
        and     al, 0x0F
        cmp     dl, 0xF0
        jb      .cont
.four:  jcxz    .bad                    ; four bytes: past 16 bits
        mov     al, [si]
        and     al, 0xC0
        cmp     al, 0x80
        jne     .bad
        inc     si
        dec     cx
        jmp     .four
.cont:  mov     dx, ax                  ; DX = the bits so far
.byte:  jcxz    .bad
        mov     al, [si]
        mov     ah, al
        and     ah, 0xC0
        cmp     ah, 0x80
        jne     .bad
        inc     si
        dec     cx
        and     al, 0x3F
        push    cx
        mov     cl, 6
        shl     dx, cl
        pop     cx
        or      dl, al
        dec     bl
        jnz     .byte
        mov     ax, dx
        jmp     short .put
.ascii: cmp     al, ' '
        jb      .forbid
        push    si
        mov     si, rrbad
.look:  mov     ah, [si]
        inc     si
        or      ah, ah
        jz      .good
        cmp     al, ah
        jne     .look
        pop     si
.forbid:
        mov     ax, '_'
        jmp     short .put
.good:  pop     si
        xor     ah, ah
        jmp     short .put
.bad:   mov     ax, 0xFFFD
.put:   stosw
        dec     word [rrcnt]
        jmp     .char
.end:   xor     ax, ax
        stosw
        clc
        ret
