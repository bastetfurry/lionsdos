; SPDX-License-Identifier: GPL-3.0-only
; Whole tracks of a diskette through the BIOS, for DISKCOPY and DISKCOMP.
;
; The includer has, as words: spt, heads, cyls (the geometry), tsec (the
; sectors of a track to use), cyl, head; as bytes: op, status, n1, dptset;
; olddpt (2 words), dpt (11 bytes); and a desc at BX with the BIOS unit at
; D_UNIT. Buffers are at ES:0 and start on 512 bytes, so a 64 KB line
; never cuts through a sector.

; INT 13h [op] for AL sectors from sector CL of [cyl], [head], ES:0. Five
; tries, as MS-DOS makes, but not when the diskette is write-protected.
; Carry and [status] on failure. Keeps BX, CX, DI, ES.
bios:   mov     si, 5
.try:   push    ax
        push    cx
        mov     ah, [op]
        mov     ch, [cyl]
        mov     dh, [head]
        mov     dl, [bx + D_UNIT]
        push    bx
        xor     bx, bx
        int     0x13
        pop     bx
        pop     cx
        jnc     .ok
        mov     [status], ah
        xor     ax, ax                  ; reset, then again
        int     0x13
        pop     ax
        cmp     byte [status], 3
        je      .fail
        dec     si
        jnz     .try
.fail:  stc
        ret
.ok:    pop     ax
        ret

; [op] for the [tsec] sectors of the track at ES:0: in two calls when DMA
; would cross a 64 KB line. A read that fails is done again a sector at a
; time, so only the bad sectors are lost (what the controller read of them
; stays). Carry on failure. Keeps BX, ES.
track:  call    .all
        jnc     .ret
        cmp     byte [op], 2
        stc
        jne     .ret
        push    es
        push    di
        xor     di, di                  ; sectors that failed
        mov     cl, 1
.one:   mov     al, 1
        call    bios
        adc     di, 0
        mov     ax, es
        add     ax, 32
        mov     es, ax
        inc     cx
        cmp     cl, [tsec]
        jbe     .one
        neg     di                      ; carry if any
        pop     di
        pop     es
.ret:   ret

.all:   push    es
        mov     ax, es
        mov     cl, 4
        shl     ax, cl
        neg     ax
        mov     cl, 9
        shr     ax, cl                  ; sectors before the line (0: 128)
        jnz     .some
        mov     al, 128
.some:  mov     cl, 1
        cmp     al, [tsec]
        jae     .whole
        mov     [n1], al
        call    bios
        jc      .out
        mov     al, [n1]
        xor     ah, ah
        mov     cl, 5
        shl     ax, cl
        mov     dx, es
        add     dx, ax
        mov     es, dx
        mov     cl, [n1]
        inc     cx
        mov     al, [tsec]
        sub     al, [n1]
        jmp     short .call
.whole: mov     al, [tsec]
.call:  call    bios
.out:   pop     es
        ret

; Format [cyl], [head] with [spt] sectors of 512 bytes; the address
; fields are made at ES:0. Carry on failure.
format: xor     di, di
        mov     cx, [spt]
        mov     dl, 1
.field: mov     al, [cyl]
        stosb
        mov     al, [head]
        stosb
        mov     al, dl
        stosb
        mov     al, 2
        stosb
        inc     dx
        loop    .field
        mov     byte [op], 5
        mov     al, [spt]
        jmp     bios

; Diskette parameters for the geometry, for BIOS unit DL, with our sectors
; per track and gap. With AL not 0, to format: the BIOS's own for this
; media type (AT, AH=18h). Else, and on an XT, the table it had (reading,
; an AT's BIOS finds the media type itself). Carry if the drive cannot.
setdpt: push    es
        push    di
        push    ax
        xor     ax, ax
        mov     es, ax
        cmp     byte [dptset], 0
        jne     .saved
        mov     ax, [es:0x1E * 4]
        mov     [olddpt], ax
        mov     ax, [es:0x1E * 4 + 2]
        mov     [olddpt + 2], ax
        mov     byte [dptset], 1
.saved: pop     ax
        or      al, al
        jz      .own
        mov     ah, 0x18                ; set the media type
        mov     ch, [cyls]
        dec     ch
        mov     cl, [spt]
        int     0x13
        jnc     .known
        cmp     ah, 0x0C                ; not in this drive
        jne     .own
        pop     di
        pop     es
        stc
        ret
.known: or      ah, ah
        jnz     .own
        push    ds                      ; ES:DI = its table
        push    es
        pop     ds
        mov     si, di
        jmp     short .copy
.own:   push    ds
        lds     si, [olddpt]
.copy:  push    cs
        pop     es
        mov     di, dpt
        mov     cx, 11
        rep     movsb
        pop     ds
        mov     al, [spt]
        mov     [dpt + 4], al
        mov     ah, 0x50                ; gap for formatting: 360 and 720 KB
        cmp     al, 15
        jb      .gap
        mov     ah, 0x54                ; 1.2 MB
        je      .gap
        mov     ah, 0x6C                ; 1.44 MB
.gap:   mov     [dpt + 7], ah
        mov     byte [dpt + 8], 0xF6
        xor     ax, ax
        mov     es, ax
        cli
        mov     word [es:0x1E * 4], dpt
        mov     [es:0x1E * 4 + 2], cs
        sti
        pop     di
        pop     es
        ret

; The diskette parameters as they were
restore:
        cmp     byte [dptset], 0
        je      .ret
        push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [olddpt]
        mov     bx, [olddpt + 2]
        cli
        mov     [es:0x1E * 4], ax
        mov     [es:0x1E * 4 + 2], bx
        sti
        pop     es
        mov     byte [dptset], 0
.ret:   ret

; The geometry of the boot sector at ES:0 (and the FAT after it) to the
; three words at DI: sectors per track, heads, cylinders. Without a BIOS
; parameter block, the FAT's media byte says; one it does not know is read
; as 9 sectors, 1 side, as MS-DOS's DISKCOPY does, with carry.
geometry:
        cmp     word [es:11], 512
        jne     .media
        mov     ax, [es:24]
        dec     ax
        cmp     ax, 36
        jae     .media
        mov     cx, [es:26]
        dec     cx
        cmp     cx, 2
        jae     .media
        inc     ax
        inc     cx
        mov     [di], ax
        mov     [di + 2], cx
        mul     cl                      ; sectors per cylinder
        mov     cx, ax
        mov     ax, [es:19]
        xor     dx, dx
        div     cx
        or      ah, ah                  ; at most 255 cylinders
        jnz     .media
        or      al, al
        jz      .media
        mov     [di + 4], ax
        clc
        ret
.media: mov     al, [es:512]
        mov     cx, 0x0902              ; FD
        cmp     al, 0xFD
        je      .set
        mov     cx, 0x0801              ; FE
        cmp     al, 0xFE
        je      .set
        mov     cx, 0x0802              ; FF
        cmp     al, 0xFF
        je      .set
        mov     cx, 0x0901              ; FC
        cmp     al, 0xFC
        je      .set
        stc                             ; and the rest
.set:   pushf
        mov     al, ch
        cbw
        mov     [di], ax
        mov     al, cl
        mov     [di + 2], ax
        mov     word [di + 4], 40
        popf
        ret
