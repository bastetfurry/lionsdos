; SPDX-License-Identifier: GPL-3.0-only
; FAT chains, directories and path names.

; AX = cluster. Returns AX = its FAT entry, FFF8 or above at the end of the
; chain. Carry and AX on failure. Keeps all other registers.
getfat: push    bx
        push    cx
        push    dx
        push    di
        push    es
        mov     di, [dpb]
        cmp     ax, 2
        jb      .end
        cmp     ax, [di + DPB.maxclus]
        ja      .end
        xor     dx, dx
        mov     bx, ax
        cmp     word [di + DPB.maxclus], 4086
        jae     .fat16
        mov     cx, ax
        shr     ax, 1
        add     bx, ax                  ; byte offset = cluster * 1.5
        mov     al, bh
        xor     ah, ah
        shr     al, 1
        add     ax, [di + DPB.reserved]
        and     bx, 511
        push    ax
        call    getbuf
        pop     di
        jc      .out
        mov     dl, [es:bx]
        inc     bx
        cmp     bx, 512
        jb      .same
        lea     ax, [di + 1]            ; the entry straddles two sectors
        push    dx
        xor     dx, dx
        call    getbuf
        pop     dx
        jc      .out
        xor     bx, bx
.same:  mov     dh, [es:bx]
        mov     ax, dx
        shr     cx, 1
        jnc     .even
        mov     cl, 4
        shr     ax, cl
.even:  and     ah, 0x0F
        cmp     ax, 0x0FF7
        jb      .ok
        or      ah, 0xF0
        jmp     short .ok
.fat16: mov     al, ah
        xor     ah, ah
        add     ax, [di + DPB.reserved]
        call    getbuf
        jc      .out
        xor     bh, bh
        shl     bx, 1
        mov     ax, [es:bx]
.ok:    clc
        jmp     short .out
.end:   mov     ax, 0xFFFF              ; a broken chain ends here
        clc
.out:   pop     es
        pop     di
        pop     dx
        pop     cx
        pop     bx
        ret

; AX = cluster. Returns AX = the next one of its chain, FFF8 or above at the
; end. Carry and AX on failure, E_ACCESS (as MS-DOS) for a link to a cluster
; that cannot be (0, 1, bad, past the end). Keeps all other registers.
nextclus:
        call    getfat
        jc      .ret
        cmp     ax, 0xFFF8
        jae     .ret
        cmp     ax, 2
        jb      .bad
        push    di
        mov     di, [dpb]
        cmp     [di + DPB.maxclus], ax
        pop     di
        jae     .ret
.bad:   mov     ax, E_ACCESS
        stc
.ret:   ret

; AX = cluster. Returns DX:AX = its first sector. Keeps BX, SI, DI.
clus2sec:
        push    bx
        push    cx
        mov     bx, [dpb]
        sub     ax, 2
        xor     dx, dx
        mov     cl, [bx + DPB.shift]
        xor     ch, ch
        jcxz    .add
.shift: shl     ax, 1
        rcl     dx, 1
        loop    .shift
.add:   add     ax, [bx + DPB.data]
        adc     dx, 0
        pop     cx
        pop     bx
        ret

; ---- directories -------------------------------------------------------

; Start looking into the directory at cluster AX, 0 = root
dir_open:
        mov     [dirclus], ax
        mov     word [dircount], 0
        mov     word [da_rel], 0xFFFF
        ret

; Fetch entry [dircount] and step to the next one. Returns ES:DI = entry.
; Carry at the end (AX = E_NOMORE) or on failure. Keeps BX, CX, SI.
dir_next:
        push    bx
        push    cx
        mov     bx, [dpb]
        mov     ax, [dircount]
        mov     cl, 4
        cmp     word [dirclus], 0
        jne     .sub
        cmp     ax, [bx + DPB.rootents]
        jae     .end
        shr     ax, cl
        xor     dx, dx
        add     ax, [bx + DPB.root]
        jmp     short .fetch
.sub:   shr     ax, cl                  ; sector within the directory
        mov     dx, ax
        and     dl, [bx + DPB.spcmask]
        xor     dh, dh
        push    dx
        mov     cl, [bx + DPB.shift]
        shr     ax, cl                  ; cluster within the directory
        mov     cx, ax
        mov     ax, [da_clus]
        cmp     cx, [da_rel]
        je      .there
        sub     cx, [da_rel]
        jnc     .walk                   ; continue from the last position
        mov     ax, [dirclus]
        add     cx, [da_rel]
        jcxz    .set
.walk:  call    nextclus
        jc      .popfail
        cmp     ax, 0xFFF8
        jae     .popend
        loop    .walk
.set:   mov     [da_clus], ax
.there: pop     cx
        push    cx
        mov     cx, [dircount]          ; remember where this cluster is
        push    ax
        mov     ax, cx
        mov     cl, 4
        add     cl, [bx + DPB.shift]
        shr     ax, cl
        mov     [da_rel], ax
        pop     ax
        call    clus2sec
        pop     cx
        add     ax, cx
        adc     dx, 0
.fetch: mov     [dentsec], ax
        mov     [dentsec + 2], dx
        call    getbuf
        jc      .out
        mov     di, [dircount]
        and     di, 15
        mov     ax, di
        mov     [dentidx], al
        mov     cl, 5
        shl     di, cl
        inc     word [dircount]
        clc
        jmp     short .out
.popfail:
        pop     cx
        stc
        jmp     short .out
.popend:
        pop     cx
.end:   mov     ax, E_NOMORE
        stc
.out:   pop     cx
        pop     bx
        ret

; Find name11 (may hold ?) in the open directory, obeying the attributes in
; [srchattr]. Copies the entry to dentry. Carry and AX if there is none.
dir_find:
.next:  call    dir_next
        jc      .ret
        mov     al, [es:di]
        or      al, al                  ; never used: the directory ends
        jz      .end
        cmp     al, 0xE5
        je      .next
        mov     al, [es:di + 11]
        cmp     al, 0x0F                ; part of a long name, not a label
        je      .next
        mov     ah, [srchattr]
        cmp     ah, 8                   ; volume label only
        jne     .normal
        test    al, 8
        jz      .next
        jmp     short .attr_ok
.normal:
        not     ah
        and     ah, 0x1E                ; hidden, system, volume, directory
        test    al, ah
        jnz     .next
.attr_ok:
        mov     si, name11
        push    di
        mov     cx, 11
.cmp:   lodsb
        cmp     al, '?'
        je      .same
        cmp     al, [es:di]
        jne     .differ
.same:  inc     di
        loop    .cmp
        cmp     al, al                  ; INC changed ZF
.differ:
        pop     di
        jne     .next
        push    ds
        push    es
        pop     ds
        pop     es
        mov     si, di
        mov     di, dentry
        mov     cx, 16
        rep     movsw
        push    es
        pop     ds
        clc
.ret:   ret
.end:   mov     ax, E_NOMORE
        stc
        ret

; ---- names -------------------------------------------------------------

; AL to upper case. Characters above 127 follow code page 437.
toupper:
        cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .high
        sub     al, 0x20
.ret:   ret
.high:  cmp     al, 0x80
        jb      .ret
        push    bx
        mov     bx, upper437 - 0x80
        cs xlatb
        pop     bx
        ret
upcase: call    toupper                 ; far version for AH=38h
kretf:  retf                            ; LFN.KMD calls near routines here

; Country tables, for AH=65h: each with its size in front
upper_tab:                              ; 80h..FFh in upper case
        dw 128
upper437:
        db 0x80,0x9A,0x45,0x41,0x8E,0x41,0x8F,0x80,0x45,0x45,0x45,0x49,0x49,0x49,0x8E,0x8F
        db 0x90,0x92,0x92,0x4F,0x99,0x4F,0x55,0x55,0x59,0x99,0x9A,0x9B,0x9C,0x9D,0x9E,0x9F
        db 0x41,0x49,0x4F,0x55,0xA5,0xA5,0xA6,0xA7,0xA8,0xA9,0xAA,0xAB,0xAC,0xAD,0xAE,0xAF
        db 0xB0,0xB1,0xB2,0xB3,0xB4,0xB5,0xB6,0xB7,0xB8,0xB9,0xBA,0xBB,0xBC,0xBD,0xBE,0xBF
        db 0xC0,0xC1,0xC2,0xC3,0xC4,0xC5,0xC6,0xC7,0xC8,0xC9,0xCA,0xCB,0xCC,0xCD,0xCE,0xCF
        db 0xD0,0xD1,0xD2,0xD3,0xD4,0xD5,0xD6,0xD7,0xD8,0xD9,0xDA,0xDB,0xDC,0xDD,0xDE,0xDF
        db 0xE0,0xE1,0xE2,0xE3,0xE4,0xE5,0xE6,0xE7,0xE8,0xE9,0xEA,0xEB,0xEC,0xED,0xEE,0xEF
        db 0xF0,0xF1,0xF2,0xF3,0xF4,0xF5,0xF6,0xF7,0xF8,0xF9,0xFA,0xFB,0xFC,0xFD,0xFE,0xFF
fileterm:                               ; what ends a file name
        dw 22
        db 1, 0, 0xFF, 0, 0, 0x20, 2, 14, '."/\[]:|<>+=;,'
collate:                                ; the order of characters, as MS-DOS's
        dw 256
        db 0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,0x09,0x0A,0x0B,0x0C,0x0D,0x0E,0x0F
        db 0x10,0x11,0x12,0x13,0x14,0x15,0x16,0x17,0x18,0x19,0x1A,0x1B,0x1C,0x1D,0x1E,0x1F
        db 0x20,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x28,0x29,0x2A,0x2B,0x2C,0x2D,0x2E,0x2F
        db 0x30,0x31,0x32,0x33,0x34,0x35,0x36,0x37,0x38,0x39,0x3A,0x3B,0x3C,0x3D,0x3E,0x3F
        db 0x40,0x41,0x42,0x43,0x44,0x45,0x46,0x47,0x48,0x49,0x4A,0x4B,0x4C,0x4D,0x4E,0x4F
        db 0x50,0x51,0x52,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5A,0x5B,0x5C,0x5D,0x5E,0x5F
        db 0x60,0x41,0x42,0x43,0x44,0x45,0x46,0x47,0x48,0x49,0x4A,0x4B,0x4C,0x4D,0x4E,0x4F
        db 0x50,0x51,0x52,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5A,0x7B,0x7C,0x7D,0x7E,0x7F
        db 0x43,0x55,0x45,0x41,0x41,0x41,0x41,0x43,0x45,0x45,0x45,0x49,0x49,0x49,0x41,0x41
        db 0x45,0x41,0x41,0x4F,0x4F,0x4F,0x55,0x55,0x59,0x4F,0x55,0x24,0x24,0x24,0x24,0x24
        db 0x41,0x49,0x4F,0x55,0x4E,0x4E,0xA6,0xA7,0x3F,0xA9,0xAA,0xAB,0xAC,0x21,0x22,0x22
        db 0xB0,0xB1,0xB2,0xB3,0xB4,0xB5,0xB6,0xB7,0xB8,0xB9,0xBA,0xBB,0xBC,0xBD,0xBE,0xBF
        db 0xC0,0xC1,0xC2,0xC3,0xC4,0xC5,0xC6,0xC7,0xC8,0xC9,0xCA,0xCB,0xCC,0xCD,0xCE,0xCF
        db 0xD0,0xD1,0xD2,0xD3,0xD4,0xD5,0xD6,0xD7,0xD8,0xD9,0xDA,0xDB,0xDC,0xDD,0xDE,0xDF
        db 0xE0,0x53,0xE2,0xE3,0xE4,0xE5,0xE6,0xE7,0xE8,0xE9,0xEA,0xEB,0xEC,0xED,0xEE,0xEF
        db 0xF0,0xF1,0xF2,0xF3,0xF4,0xF5,0xF6,0xF7,0xF8,0xF9,0xFA,0xFB,0xFC,0xFD,0xFE,0xFF
dbcs:   dw 0, 0                         ; no double-byte characters

isslash:
        cmp     al, '\'
        je      .ret
        cmp     al, '/'
.ret:   ret

; Turn the path at ES:SI into "X:\DIR\NAME" in pathbuf: after ASSIGN and
; SUBST, the drive that holds it, a JOINed one not yet (see joined).
; [cdsdrv] = the drive whose current directory was used, [cur_cds] its CDS.
; On a redirector's drive ([netdrv]) the root is the CDS's own, such as
; "\\D.\A." for MSCDEX's: "\\D.\A.\DIR\NAME". Carry and AX on failure.
; A device with nothing but a drive or \DEV before it, as MS-DOS knows them:
; [baredev] = 1, [found_dev] and DX set, "X:\NAME" whatever the directory.
canon:  mov     byte [pathbuf], 0
        mov     byte [baredev], 0
        mov     al, [curdrive]
        cmp     byte [es:si], 0
        je      .nofile
        cmp     byte [es:si + 1], ':'
        jne     .drive
        mov     al, [es:si]
        call    toupper
        sub     al, 'A'
        add     si, 2
.drive: mov     [usrdrv], al
        call    logdrv                  ; only the tables are needed here, as
        jnc     .selected               ; in MS-DOS; walk reads the disk
.nopath:
        mov     ax, E_NOPATH
.fail:  stc
        ret
.nofile:
        mov     ax, E_NOFILE
        jmp     .fail
.selected:                              ; BX = the CDS: its root ends at
        mov     [cdsdrv], ah            ; rootofs ("C:\" or "C:\SUBST")
        mov     [cur_cds], bx
        mov     [cur_cds + 2], ds
        push    dx
        push    si
        push    bx
        mov     di, .dev
.prefix:
        mov     al, [es:si]             ; "/dev/" goes, too
        call    isslash
        jne     .letter
        mov     al, '\'
.letter:
        call    toupper
        cmp     al, [cs:di]
        jne     .nodev
        inc     si
        inc     di
        cmp     di, .dev_end
        jb      .prefix
        jmp     short .single
.nodev: pop     bx
        pop     si
        push    si
        push    bx
.single:
        push    si                      ; only one part? Its name to name11
        mov     bx, name11 + 11
.blank: dec     bx
        mov     byte [bx], ' '
        cmp     bx, name11
        jne     .blank
        mov     cx, 8
.char:  mov     al, [es:si]
        inc     si
        call    .isend
        je      .last
        cmp     al, '.'
        jne     .store
        xor     cx, cx
.store: jcxz    .char
        call    toupper
        mov     [bx], al
        inc     bx
        dec     cx
        jmp     .char
.last:  or      al, al
        jnz     .path                   ; a slash
        call    finddev
        jc      .path
        inc     byte [baredev]
        cmp     byte [netdrv], 0        ; (a redirector gets its own name)
        jne     .path
        pop     si
        pop     bx
        pop     dx
        pop     dx
        mov     cx, 3
        mov     di, pathbuf
        mov     word [pathroot], pathbuf + 3
        jmp     short .copy
.path:  pop     bx
        pop     bx
        pop     si
        pop     dx
        mov     cx, [bx + CDS.rootofs]
        cmp     byte [netdrv], 0        ; a redirector's: as it says
        jne     .long
        cmp     cx, 3
        jae     .long
        mov     cl, 3
.long:  mov     di, pathbuf
        add     cx, di
        mov     [pathroot], cx
        sub     cx, di
        mov     al, [es:si]
        call    isslash
        je      .root
        mov     cl, 67                  ; relative: the current directory
        jmp     short .copy
.root:  mov     al, [es:si + 1]         ; two of them: a network path
        call    isslash
        je      .nopath
.copy:  mov     al, [bx]
        or      al, al
        jz      .component
        mov     [di], al
        inc     bx
        inc     di
        loop    .copy

        ; DI = end of the path so far, without a trailing backslash unless
        ; it is the root
.component:
        mov     al, [es:si]
        call    isslash
        jne     .start
        inc     si
        jmp     .component
.start: or      al, al
        jz      .finish
        cmp     al, '.'
        jne     .name
        mov     al, [es:si + 1]
        call    .isend
        je      .dot
        cmp     al, '.'
        jne     .name
        mov     al, [es:si + 2]
        call    .isend
        jne     .name
        add     si, 2                   ; "..": drop the last part
        cmp     di, [pathroot]
        jbe     .nopath
.up:    dec     di
        cmp     byte [di], '\'
        jne     .up
        cmp     di, [pathroot]
        jae     .component
        mov     di, [pathroot]
        jmp     .component
.dot:   inc     si
        jmp     .component
.name:  cmp     byte [di - 1], '\'     ; right after the root's backslash
        je      .first
        mov     byte [di], '\'
        inc     di
.first: cmp     di, pathbuf + PATHMAX - 13  ; room for a name and NUL
        ja      .nopath
        mov     cx, 8
        call    .part
        call    .trim
        cmp     byte [di - 1], '\'    ; nothing before the dot (".A")
        je      .badname
        cmp     al, '.'
        jne     .next
        mov     byte [di], '.'
        inc     di
        mov     cx, 3
        inc     si
        call    .part
        call    .trim
        cmp     byte [di - 1], '.'      ; "NAME." is "NAME"
        jne     .ext
        dec     di
.ext:   mov     al, [es:si]
        cmp     al, '.'                 ; "A.B.C"
        je      .badname
.next:  call    .isend
        jne     .badname
        or      al, al
        jz      .finish
        inc     si
        push    si                      ; backslashes at the end are an
.more:  mov     al, [es:si]             ; error, more than one in between
        inc     si                      ; are not (as MS-DOS)
        call    isslash
        je      .more
        pop     si
        or      al, al
        jz      .nopath
        jmp     .component

; A name FAT does not allow: as MS-DOS, no such file in the last part of the
; path, no such path before it
.badname:
        mov     al, [es:si]
        or      al, al
        jz      .nofile
        inc     si
        call    isslash
        jne     .badname
        jmp     .nopath
.finish:
        mov     byte [di], 0
        clc
        ret

.isend: or      al, al
        jz      .yes
        jmp     isslash
.yes:   ret

; Copy up to CX characters of a name part, skip the rest. AL = stopper.
.part:  mov     al, [es:si]
        call    .isend
        je      .stop
        cmp     al, '.'
        je      .stop
        cmp     al, ' '                 ; a blank is a character as any
        jb      .stopbad                ; other, as in MS-DOS (WfW 3.11's
                                        ; Setup starts "DOSX.EXE ")
        push    cx
        push    di
        push    es
        push    cs
        pop     es
        mov     di, .illegal
        mov     cx, .illegal_end - .illegal
        repne   scasb
        pop     es
        pop     di
        pop     cx
        je      .stopbad
        cmp     al, '*'
        je      .star
        inc     si
        jcxz    .part
        dec     cx
        call    toupper
        mov     [di], al
        inc     di
        jmp     .part
.star:  mov     al, '?'
        jcxz    .skip
.fill:  mov     [di], al
        inc     di
        loop    .fill
.skip:  inc     si
        mov     al, [es:si]
        call    .isend
        je      .stop
        cmp     al, '.'
        jne     .skip
.stop:  ret
.stopbad:
        mov     al, 1                   ; neither end nor dot
        ret

; Drop the blanks at the end of the part just copied: padding in the
; directory, "A .B" is "A.B" (AL kept)
.trim:  cmp     byte [di - 1], ' '
        jne     .stop
        dec     di
        jmp     .trim
.illegal:
        db      '"+,;=[]|<>:'
.illegal_end:
.dev:   db      '\DEV\'
.dev_end:

cdsptr: push    ax                      ; AL = drive, returns BX = its CDS
        mov     ah, CDS_size
        mul     ah
        add     ax, [lol_cds]
        mov     bx, ax
        pop     ax
        ret

; Next part of the path at SI to name11, padded. SI moves on to the
; terminator. Destroys AX, CX, DI, sets ES.
part11: push    ds
        pop     es
        mov     di, name11
        mov     al, ' '
        mov     cx, 11
        rep     stosb
        mov     di, name11
.next:  mov     al, [si]
        cmp     al, '\'
        je      .ret
        or      al, al
        jz      .ret
        inc     si
        cmp     al, '.'
        je      .dot
        stosb
        jmp     .next
.dot:   mov     di, name11 + 8
        jmp     .next
.ret:   ret

; Walk pathbuf to the directory that holds its last part: opens that and
; leaves the last part in name11, or sets [isroot]. Carry and AX on failure.
walk:   call    joined
        push    si
        call    select
        pop     si
        jc      .ret
        mov     byte [isroot], 0
        xor     ax, ax
        call    dir_open
        cmp     byte [si], 0
        jne     .next
        mov     byte [isroot], 1
        ret
.next:  call    part11
        cmp     byte [si], 0
        je      .last
        mov     di, name11              ; no wildcards on the way
        mov     cx, 11
        mov     al, '?'
        repne   scasb
        je      .nopath
        push    si
        mov     byte [srchattr], 0x16
        call    dir_find
        pop     si
        jc      .fail
        test    byte [dentry + 11], 0x10
        jz      .nopath
        mov     ax, [dentry + 26]
        call    dir_open
        inc     si
        jmp     .next
.fail:  cmp     ax, E_NOMORE
        stc
        jne     .ret
.nopath:
        mov     ax, E_NOPATH
        stc
.ret:   ret
.last:  clc
        ret

; Where pathbuf starts: AL = the drive, SI = the path in its root. On a
; drive JOINed to a directory once that directory is reached. Keeps the rest.
joined: mov     si, pathbuf + 3
        cmp     byte [njoined], 0
        je      .own
        push    bx
        push    cx
        push    di
        xor     cx, cx
.drive: mov     al, cl
        call    cdsptr
        test    byte [bx + CDS.attr + 1], 0x20
        jz      .other
        mov     di, pathbuf
.same:  mov     al, [bx]
        or      al, al
        jz      .end
        cmp     al, [di]
        jne     .other
        inc     bx
        inc     di
        jmp     .same
.end:   cmp     [di], al                ; the directory itself
        je      .found
        cmp     byte [di], '\'          ; or something in it
        jne     .other
        inc     di
.found: mov     si, di
        mov     al, cl
        jmp     short .out
.other: inc     cx
        cmp     cl, [lastdrive]
        jb      .drive
        pop     di
        pop     cx
        pop     bx
.own:   mov     al, [pathbuf]
        sub     al, 'A'
        ret
.out:   pop     di
        pop     cx
        pop     bx
        ret

; Full lookup of the path at ES:SI. On success either [found_dev] and DX are
; the segment of a device header and [found_ofs] its offset, or [isroot] is set, or dentry
; holds the entry. Carry and AX on failure; AX = E_NET on a redirector's
; drive, with pathbuf ready for it (net.asm).
lookup: mov     word [found_dev], 0
        mov     byte [canbenew], 0
        call    canon
        jc      .ret
        cmp     byte [baredev], 0
        je      .file
        mov     dx, [found_dev]
        ret                             ; (no carry)
.file:  cmp     byte [netdrv], 0        ; any other name is the redirector's
        je      .local                  ; ("D:\NUL" too, as MS-DOS)
        mov     ax, E_NET
        stc
        ret
.local: mov     si, pathbuf + 3         ; a device in the root needs no disk:
        cmp     byte [si], 0            ; "B:NUL" must not ask for a diskette
        je      .walk
.slash: lodsb
        cmp     al, '\'
        je      .walk
        or      al, al
        jnz     .slash
        mov     si, pathbuf + 3
        call    part11
        call    finddev
        jnc     .ret
.walk:  call    walk
        jc      .ret
        cmp     byte [isroot], 0
        jne     .ok
        call    finddev
        jnc     .ret
        mov     si, name11              ; a wildcard names no single file
        mov     cx, 11
.wild:  cmp     byte [si], '?'
        je      .nofile
        inc     si
        loop    .wild
        mov     byte [srchattr], 0x16
        call    dir_find
        jnc     .ret
        cmp     ax, E_NOMORE
        jne     .fail
        mov     byte [canbenew], 1
.nofile:
        mov     ax, E_NOFILE
.fail:  stc
        ret
.ok:    clc
.ret:   ret

; Is name11 a character device? Sets [found_dev], [found_ofs], DX; carry if not.
finddev:
        push    es
        mov     dx, ds
        mov     bx, dev_nul
.next:  mov     es, dx
        test    byte [es:bx + 5], 0x80
        jz      .skip
        lea     di, [bx + 10]
        mov     si, name11
        mov     cx, 4
        repe    cmpsw
        je      .found
.skip:  mov     dx, [es:bx + 2]
        mov     bx, [es:bx]
        cmp     bx, 0xFFFF
        jne     .next
        pop     es
        stc
        ret
.found: mov     [found_dev], dx
        mov     [found_ofs], bx
        pop     es
        clc
        ret
