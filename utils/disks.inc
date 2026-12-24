; SPDX-License-Identifier: GPL-3.0-only
; Whole disks, for LSBLK and DISKCOPY: every disk the BIOS and the CD-ROM
; extensions know, numbered as LSBLK shows them: #0, #1, ... the diskette
; drives, then the hard disks, then the CD-ROM drives (in the order of
; their letters, as MSCDEX or CDEX.KMD gives them); their sectors, read and
; written; their partitions.
;
; The includer puts DISKS_BSS in its data and sets [dk_bseg] to a buffer
; at offset 0 that holds a transfer (2048 bytes at least) and does not
; cross 64 KB (DMA). DS = CS.

K_FLOPPY        equ 0
K_HARD          equ 1
K_CD            equ 2
DK_MAX          equ 16

struc DK
.kind:          resb 1
.unit:          resb 1                  ; BIOS unit; a CD's drive (0 = A:)
.lba:           resb 1                  ; INT 13h's extensions there
.type:          resb 1                  ; a diskette drive's (AH=08h's BL)
.spt:           resw 1
.heads:         resw 1
.size:          resd 1                  ; sectors (a CD's of 2048 bytes);
endstruc                                ; 0 not known

%macro DISKS_BSS 0
dk_tab:         resb DK_MAX * DK_size
dk_n:           resw 1
dk_bseg:        resw 1
dk_op:          resb 1                  ; 2 read, 3 write
dk_count:       resb 1                  ; (AH=08h's drives)
dk_dap:         resb 16                 ; INT 13h AH=42h's packet
dk_params:      resb 30                 ; AH=48h's answer
dk_letters:     resb 26                 ; the CD drives
dk_ext:         resd 1                  ; dk_parts: the extended one's start,
dk_this:        resd 1                  ;   the table read
dk_pstart:      resd 1                  ;   for dk_cb: a partition's start,
dk_psize:       resd 1                  ;   its size,
dk_pnum:        resb 1                  ;   number (1-4, 5 on: logical),
dk_ptype:       resb 1                  ;   type
dk_i:           resb 1
dk_left:        resb 1
dk_cb:          resw 1
%endmacro

; Fill dk_tab, dk_n. Destroys all but BP.
dk_scan:
        mov     word [dk_n], 0
        mov     di, dk_tab
        int     0x11                    ; diskette drives
        test    al, 1
        jz      .hard
        rol     al, 1
        rol     al, 1
        and     al, 3
        inc     ax
        mov     cl, al
        xor     dl, dl
.floppy:
        mov     al, K_FLOPPY
        call    dk_new
        jc      .ret
        call    dk_geo
        add     di, DK_size
        inc     dl
        cmp     dl, cl
        jb      .floppy
.hard:  mov     dl, 0x80                ; hard disks
        mov     al, K_HARD
        call    dk_new
        jc      .ret
        call    dk_geo
        jc      .cds
        mov     cl, [dk_count]
.disk:  call    dk_lba
        add     di, DK_size
        inc     dl
        mov     al, dl
        and     al, 0x7F
        cmp     al, cl
        jae     .cds
        mov     al, K_HARD
        call    dk_new
        jc      .ret
        call    dk_geo
        jnc     .disk
.cds:   mov     ax, 0x1500              ; CD-ROM drives
        xor     bx, bx
        int     0x2F
        mov     cx, bx
        jcxz    .ret
        mov     ax, 0x150D
        mov     bx, dk_letters
        int     0x2F
        mov     si, dk_letters
.cd:    lodsb
        mov     dl, al
        mov     al, K_CD
        call    dk_new
        jc      .ret
        push    si
        push    cx
        mov     si, di
        call    dk_cdsize
        pop     cx
        pop     si
        add     di, DK_size
        loop    .cd
.ret:   ret

; A new entry at DI, of kind AL and unit DL, counted. Carry if full.
dk_new: cmp     word [dk_n], DK_MAX
        cmc
        jc      .ret
        push    di
        push    cx
        push    ax
        xor     ax, ax
        mov     cx, DK_size
        rep     stosb
        pop     ax
        pop     cx
        pop     di
        mov     [di + DK.kind], al
        mov     [di + DK.unit], dl
        inc     word [dk_n]
.ret:   ret

; INT 13h AH=08h on the entry at DI: its geometry and size; [dk_count] =
; the drives of its kind. Carry if the BIOS has none such; the entry is
; then taken back. Keeps CX, DX, SI, DI.
dk_geo: push    cx
        push    dx
        push    si
        push    es
        push    di
        mov     ah, 8
        int     0x13
        pop     di
        pop     es
        jc      .none
        mov     [dk_count], dl
        mov     [di + DK.type], bl
        mov     bl, cl                  ; sectors a track
        and     bx, 63
        jz      .none
        mov     [di + DK.spt], bx
        mov     al, ch                  ; cylinders
        mov     ah, cl
        rol     ah, 1
        rol     ah, 1
        and     ah, 3
        inc     ax
        mov     si, ax
        mov     al, dh
        xor     ah, ah
        inc     ax
        mov     [di + DK.heads], ax
        mul     bx
        mul     si
        mov     [di + DK.size], ax
        mov     [di + DK.size + 2], dx
        clc
        jmp     short .ret
.none:  cmp     byte [di + DK.kind], K_FLOPPY
        je      .keep                   ; an XT's: a drive, no AH=08h
        dec     word [dk_n]
        stc
        jmp     short .ret
.keep:  clc
.ret:   pop     si
        pop     dx
        pop     cx
        ret

; INT 13h's extensions for the hard disk at DI: then its size from them.
; Keeps CX, DX, SI, DI.
dk_lba: push    cx
        push    dx
        push    si
%ifdef NOLBA                            ; (a test's: CHS on any BIOS)
        jmp     .ret
%endif
        mov     dl, [di + DK.unit]
        mov     ah, 0x41
        mov     bx, 0x55AA
        int     0x13
        jc      .ret
        cmp     bx, 0xAA55
        jne     .ret
        test    cl, 1
        jz      .ret
        mov     byte [di + DK.lba], 1
        mov     si, dk_params
        mov     word [si], 26
        mov     ah, 0x48
        int     0x13
        jc      .ret
        mov     ax, [dk_params + 16]
        mov     dx, [dk_params + 18]
        mov     cx, [dk_params + 20]
        or      cx, [dk_params + 22]
        jz      .fits
        mov     ax, 0xFFFF              ; (more than 2 TB)
        mov     dx, ax
.fits:  mov     cx, ax
        or      cx, dx
        jz      .ret                    ; none said: the geometry's
        mov     [di + DK.size], ax
        mov     [di + DK.size + 2], dx
.ret:   pop     si
        pop     dx
        pop     cx
        ret

; The size of the disc in the CD drive at SI, from its volume descriptor
; (ISO 9660 or High Sierra); 0 without one. Destroys AX, BX, CX, DX.
dk_cdsize:
        push    es
        mov     ax, 16
        xor     dx, dx
        mov     cx, 1
        xor     bx, bx
        mov     byte [dk_op], 2
        call    dk_io
        jc      .ret
        mov     es, [dk_bseg]
        mov     bx, 80
        cmp     word [es:1], 'CD'
        jne     .hs
        cmp     word [es:3], '00'
        jne     .hs
        cmp     byte [es:5], '1'
        je      .got
.hs:    mov     bx, 88
        cmp     word [es:9], 'CD'
        jne     .ret
        cmp     word [es:11], 'RO'
        jne     .ret
.got:   mov     ax, [es:bx]
        mov     [si + DK.size], ax
        mov     ax, [es:bx + 2]
        mov     [si + DK.size + 2], ax
.ret:   pop     es
        ret

; DX:AX / BX: quotient DX:AX, remainder BX
dk_div: push    cx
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

; Read ([dk_op] = 2) or write (3) CX sectors from sector DX:AX on of the
; disk at SI, to or from dk_bseg:BX. Carry on failure. Keeps all but AX.
dk_io:  push    bp
        push    bx
        push    cx
        push    dx
        push    di
        push    es
        mov     es, [dk_bseg]
        cmp     byte [si + DK.kind], K_CD
        je      .cd
        mov     di, 3                   ; tries
        cmp     byte [si + DK.lba], 0
        je      .chs
        mov     word [dk_dap], 16
        mov     [dk_dap + 2], cx
        mov     [dk_dap + 4], bx
        mov     [dk_dap + 6], es
        mov     [dk_dap + 8], ax
        mov     [dk_dap + 10], dx
        xor     ax, ax
        mov     [dk_dap + 12], ax
        mov     [dk_dap + 14], ax
.ext:   push    si
        mov     dl, [si + DK.unit]
        mov     ah, [dk_op]
        add     ah, 0x40
        mov     al, 0
        mov     si, dk_dap
        int     0x13
        pop     si
        jnc     .ret
        call    .reset
        jnz     .ext
        jmp     .fail
.chs:   jcxz    .chsok
        push    cx                      ; the sectors left
        push    ax
        push    dx
        push    bx
        mov     bx, [si + DK.spt]
        call    dk_div                  ; BX = sector - 1
        mov     cx, [si + DK.spt]
        sub     cx, bx                  ; what is left of the track
        inc     bx
        push    cx
        mov     cx, bx
        mov     bx, [si + DK.heads]
        call    dk_div                  ; AX = cylinder, BX = head
        mov     dh, bl
        mov     ch, al
        ror     ah, 1
        ror     ah, 1
        and     ah, 0xC0
        or      cl, ah
        pop     ax                      ; AL = sectors: what the track has
        mov     bp, sp
        cmp     ax, [bp + 6]
        jb      .part
        mov     ax, [bp + 6]            ; or what is left
.part:  pop     bx
        mov     dl, [si + DK.unit]
.try:   mov     ah, [dk_op]
        push    ax
        int     0x13
        pop     ax
        jnc     .done
        push    ax
        call    .reset
        pop     ax
        jnz     .try
        pop     dx
        pop     ax
        pop     cx
        jmp     short .fail
.done:  mov     di, 3
        xor     ah, ah
        pop     dx
        mov     bp, ax                  ; the next ones
        pop     ax
        add     ax, bp
        adc     dx, 0
        pop     cx
        sub     cx, bp
        push    cx
        mov     cl, 9
        shl     bp, cl
        pop     cx
        add     bx, bp
        jmp     .chs
.chsok: jmp     .ok
.cd:    cmp     byte [dk_op], 2
        jne     .fail
        push    si
        mov     di, ax
        mov     al, [si + DK.unit]
        mov     si, dx
        mov     dx, cx
        mov     cl, al
        xor     ch, ch
        mov     ax, 0x1508
        int     0x2F
        pop     si
        jmp     short .ret
.ok:    clc
        jmp     short .ret
.fail:  stc
.ret:   pop     es
        pop     di
        pop     dx
        pop     cx
        pop     bx
        pop     bp
        ret
.reset: push    dx                      ; ZF when no tries are left
        mov     dl, [si + DK.unit]
        xor     ah, ah
        int     0x13
        pop     dx
        dec     di
        ret

; Each partition of the hard disk at SI: [dk_cb] is called with dk_pnum,
; dk_ptype, dk_pstart, dk_psize; it keeps SI. Carry if the first table
; cannot be read. Destroys all but SI, BP.
dk_parts:
        xor     ax, ax
        mov     [dk_ext], ax
        mov     [dk_ext + 2], ax
        mov     [dk_this], ax
        mov     [dk_this + 2], ax
        mov     byte [dk_left], 64      ; a chain may go round in circles
        call    .read
        jc      .ret
        mov     byte [dk_i], 0
.prim:  mov     al, [dk_i]
        inc     ax
        mov     [dk_pnum], al
        call    .entry
        jz      .pnext
        call    .isext
        jne     .call
        mov     ax, [dk_pstart]
        mov     [dk_ext], ax
        mov     ax, [dk_pstart + 2]
        mov     [dk_ext + 2], ax
.call:  call    [dk_cb]
        call    .read                   ; (the callback may have read)
.pnext: inc     byte [dk_i]
        cmp     byte [dk_i], 4
        jb      .prim
        mov     ax, [dk_ext]
        mov     dx, [dk_ext + 2]
        mov     cx, ax
        or      cx, dx
        jz      .done
        mov     byte [dk_pnum], 5
.logical:
        mov     [dk_this], ax
        mov     [dk_this + 2], dx
        call    .read
        jc      .done
        mov     byte [dk_i], 0
        call    .entry
        jz      .link
        call    .isext
        je      .link
        call    [dk_cb]
        inc     byte [dk_pnum]
        call    .read
        jc      .done
.link:  mov     byte [dk_i], 1
        call    .entry
        jz      .done
        call    .isext
        jne     .done
        dec     byte [dk_left]
        jz      .done
        mov     ax, [es:bx + 8]         ; the next: from the extended start
        mov     dx, [es:bx + 10]
        add     ax, [dk_ext]
        adc     dx, [dk_ext + 2]
        jmp     .logical
.done:  clc
.ret:   ret

.read:  mov     ax, [dk_this]           ; the table at dk_this
        mov     dx, [dk_this + 2]
        mov     cx, 1
        xor     bx, bx
        mov     byte [dk_op], 2
        call    dk_io
        jc      .rret
        mov     es, [dk_bseg]
        cmp     word [es:510], 0xAA55
        je      .rret
        stc
.rret:  ret

.entry: mov     al, [dk_i]              ; entry dk_i: ES:BX, its type, start
        mov     ah, 16                  ; and size; ZF if unused
        mul     ah
        add     ax, 446
        mov     bx, ax
        mov     es, [dk_bseg]
        mov     al, [es:bx + 4]
        mov     [dk_ptype], al
        mov     ax, [es:bx + 8]
        mov     dx, [es:bx + 10]
        add     ax, [dk_this]
        adc     dx, [dk_this + 2]
        mov     [dk_pstart], ax
        mov     [dk_pstart + 2], dx
        mov     ax, [es:bx + 12]
        mov     [dk_psize], ax
        mov     ax, [es:bx + 14]
        mov     [dk_psize + 2], ax
        cmp     byte [dk_ptype], 0
        ret

.isext: mov     al, [dk_ptype]          ; ZF for an extended partition
        cmp     al, 5
        je      .iret
        cmp     al, 0x0F
        je      .iret
        cmp     al, 0x85
.iret:  ret
