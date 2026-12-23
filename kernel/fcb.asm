; SPDX-License-Identifier: GPL-3.0-only
; File control blocks, the file calls DOS 1 took over from CP/M.
;
; An FCB belongs to the program: it may be copied, dropped without closing or
; reused at will. So nothing about it is kept in the kernel. The reserved
; bytes hold what is needed to fill in a file table entry, "fcbsft", for the
; length of one call.

struc FCB
.drive:     resb 1
.name:      resb 11
.block:     resw 1              ; current block of 128 records
.recsize:   resw 1
.size:      resd 1
.date:      resw 1
.time:      resw 1
.info:      resb 1              ; reserved bytes from here: low byte of SFT.info
.diridx:    resb 1              ; a device: header offset, segment
.start:     resw 1
.dirsec:    resb 3
.sig:       resb 1              ; FCB_OPEN if the rest is valid
.rec:       resb 1              ; current record in the block
.random:    resd 1
endstruc
; while searching, as in MS-DOS 5:
F_ATTR      equ 12
F_COUNT     equ 13              ; next directory entry
F_DRIVE     equ 21
FCB_OPEN    equ 0xC5
FCB_RO      equ 0xC6            ; file is read-only

; The caller's FCB at ES:DX. Returns ES:DI = FCB without its extension, also
; kept in [fcbp]. Sets [fcbattr], [fcbext].
fcb_get:
        mov     di, dx
        mov     word [fcbattr], 0       ; and fcbext
        cmp     byte [es:di], 0xFF
        jne     .plain
        mov     al, [es:di + 6]
        mov     ah, 1
        mov     [fcbattr], ax
        add     di, 7
.plain: mov     [fcbp], di
        mov     [fcbp + 2], es
        ret

; Open the directory the FCB ES:DI refers to, put its name in name11 and look
; for a device of that name: [found_dev], DX. Carry and AX on failure.
fcb_dir:
        mov     word [found_dev], 0
        mov     al, [es:di]
        call    drvnum
        push    ax
        call    select
        pop     bx
        jc      .ret
        mov     al, bh                  ; its current directory
        call    cdsptr
        mov     si, bx
        push    ds
        pop     es
        mov     di, pathbuf
        cmp     byte [fcbattr], 8       ; the label: always in the root
        jne     .path
        movsw
        movsb
        jmp     short .slash
.path:  lodsb
        stosb
        or      al, al
        jnz     .path
        dec     di
        mov     al, '\'
        cmp     [di - 1], al
        je      .slash
        stosb
.slash: mov     ax, 'X'                 ; walk() stops before the last part
        stosw
        call    walk
        jc      .ret
        mov     bx, FCB.name
        call    fcb_name
        mov     al, [fcbattr]
        mov     [srchattr], al
        mov     byte [isroot], 0
        call    finddev
        clc
.ret:   ret

; Name at offset BX of the FCB to name11, in upper case
fcb_name:
        les     si, [fcbp]
        add     si, bx
        mov     di, name11
        mov     cx, 11
.next:  mov     al, [es:si]
        inc     si
        call    toupper
        mov     [di], al
        inc     di
        loop    .next
        ret

fcb_fail:                               ; AX = error for AH=59h
        mov     [errcode], ax
        mov     byte [bp + R.ax], 0xFF
        ret
fcb_ok: mov     byte [bp + R.ax], 0
        ret

; ---- open, create, close -----------------------------------------------

fcb_open:                               ; 0F
        call    fcb_get
        call    fcb_dir
        jc      fcb_fail
        cmp     word [found_dev], 0
        jne     fcb_fill
        and     byte [srchattr], 0x06   ; hidden ones only if asked for
        call    dir_find
        jc      fcb_fail

; Fill in the FCB from dentry or device [found_dev], DX
fcb_fill:
        les     di, [fcbp]
        xor     ax, ax
        mov     [es:di + FCB.block], ax
        mov     word [es:di + FCB.recsize], 128
        mov     bx, [found_ofs]
        cmp     word [found_dev], 0
        jne     .device
        mov     al, [dentry + 11]
        mov     ah, FCB_OPEN
        test    al, 1
        jz      .sig
        mov     ah, FCB_RO
.sig:   mov     [es:di + FCB.sig], ah
        mov     bx, [dpb]
        mov     al, [bx + DPB.drive]
        inc     ax
        mov     [es:di], al
        mov     ax, [dentry + 28]
        mov     [es:di + FCB.size], ax
        mov     ax, [dentry + 30]
        mov     [es:di + FCB.size + 2], ax
        mov     ax, [dentry + 24]
        mov     [es:di + FCB.date], ax
        mov     ax, [dentry + 22]
        mov     [es:di + FCB.time], ax
        mov     ax, [dentry + 26]
        mov     [es:di + FCB.start], ax
        mov     ax, [dentsec]
        mov     [es:di + FCB.dirsec], ax
        mov     al, [dentsec + 2]
        mov     [es:di + FCB.dirsec + 2], al
        mov     byte [es:di + FCB.info], 0x40   ; not written to
        mov     al, [dentidx]
        mov     [es:di + FCB.diridx], al
        jmp     fcb_ok
.device:
        mov     [es:di + FCB.size], ax
        mov     [es:di + FCB.size + 2], ax
        mov     [es:di + FCB.start], bx
        mov     [es:di + FCB.dirsec], dx
        mov     byte [es:di + FCB.sig], FCB_OPEN
        push    es
        push    di
        call    timestamp
        pop     di
        pop     es
        mov     [es:di + FCB.time], ax
        mov     [es:di + FCB.date], dx
        push    es
        mov     es, [es:di + FCB.dirsec]
        mov     al, [es:bx + 4]
        pop     es
        and     al, 0x1F
        or      al, 0xC0
        mov     [es:di + FCB.info], al
        jmp     fcb_ok

fcb_create:                             ; 16
        call    fcb_get
        call    fcb_dir
        jc      .fail
        cmp     word [found_dev], 0
        jne     fcb_fill
        mov     cx, 11                  ; no wildcards
        mov     di, name11
        push    ds
        pop     es
        mov     al, '?'
        repne   scasb
        mov     ax, E_ACCESS
        je      .fail
        cmp     byte [name11], ' '
        je      .fail
        test    byte [fcbattr], 8
        jnz     .label
        mov     byte [srchattr], 0x16
        call    .find
        jc      .new
        mov     bl, [fcbattr]           ; a hidden file must be meant
        not     bl
        and     bl, [dentry + 11]
        test    bl, 0x06
        mov     ax, E_ACCESS
        jnz     .fail
        clc
.new:   mov     cl, [fcbattr]
        mov     byte [newonly], 0
        call    createat
        jc      .fail
.made:  call    flushall
        jc      .fail
        jmp     fcb_fill
.fail:  jmp     fcb_fail
.label: ; a volume label, kept in the root directory
        xor     ax, ax
        call    dir_open
        mov     byte [srchattr], 8
        mov     di, name11              ; only one is allowed
        mov     cx, 11
        mov     al, '?'
        rep     stosb
        call    .find
        mov     bx, FCB.name
        jnc     .exists
        or      ax, ax
        jnz     .fail
        call    fcb_name
        call    freeentry
        jc      .fail
        mov     al, 0x28
        call    blankentry
        call    storeentry
        jc      .fail
        jmp     .made
.exists:
        mov     ax, E_ACCESS
        jmp     .fail
.find:  call    dir_find                ; carry and AX = 0: not there
        jnc     .ret
        cmp     ax, E_NOMORE
        jne     .err
        xor     ax, ax
.err:   stc
.ret:   ret

fcb_close:                              ; 10
        call    fcb_get
        call    fcb_load
        jc      .fail
        call    updatesft
        jc      .fail
        call    flushall
        jc      .fail
        les     di, [fcbp]
        mov     al, [fcbsft + SFT.info]
        mov     [es:di + FCB.info], al
        jmp     fcb_ok
.fail:  jmp     fcb_fail

; File table entry for the open FCB [fcbp]: SI = fcbsft. Carry and AX on
; failure.
fcb_load:
        les     di, [fcbp]
        mov     al, [es:di + FCB.sig]
        mov     [fcbsig], al
        cmp     al, FCB_OPEN
        je      .open
        cmp     al, FCB_RO
        mov     ax, E_HANDLE
        je      .open
.fail:  stc
        ret
.open:  mov     si, fcbsft
        mov     byte [si + SFT.mode], 2
        mov     al, [es:di + FCB.info]
        xor     ah, ah
        mov     [si + SFT.info], ax
        test    al, 0x80
        jnz     .device
        mov     al, [es:di]             ; opening put the disk's own drive
        dec     ax                      ; there: not through JOIN or ASSIGN
        jns     .drive                  ; again
        inc     ax
        call    drvnum
.drive: push    es
        push    di
        call    select
        pop     di
        pop     es
        jc      .fail
        mov     bx, [dpb]
        mov     ax, [es:di + FCB.start]
        cmp     bx, [si + SFT.dev]      ; the same file as last time: go on
        jne     .other                  ; from the cluster used last
        cmp     ax, [si + SFT.start]
        je      .same
.other: mov     [si + SFT.dev], bx
        mov     [si + SFT.start], ax
        mov     [si + SFT.absclus], ax
        mov     word [si + SFT.relclus], 0
.same:  mov     ax, [es:di + FCB.size]
        mov     [si + SFT.size], ax
        mov     ax, [es:di + FCB.size + 2]
        mov     [si + SFT.size + 2], ax
        mov     ax, [es:di + FCB.dirsec]
        mov     [si + SFT.dirsec], ax
        mov     al, [es:di + FCB.dirsec + 2]
        xor     ah, ah
        mov     [si + SFT.dirsec + 2], ax
        mov     al, [es:di + FCB.diridx]
        mov     [si + SFT.diridx], al
        clc
        ret
.device:
        mov     ax, [es:di + FCB.start]
        mov     [si + SFT.dev], ax
        mov     ax, [es:di + FCB.dirsec]
        mov     [si + SFT.dev + 2], ax
        mov     word [si + SFT.start], 0        ; forget the file
        clc
        ret

; ---- search, delete, rename --------------------------------------------

fcb_first:                              ; 11
        call    fcb_get
        mov     word [fcbcount], 0
        mov     al, [es:di]
        call    drvnum
        cmp     byte [netdrv], 0
        je      fcb_search
        jmp     netfcbfirst             ; a redirector's drive
fcb_next:                               ; 12
        call    fcb_get
        cmp     byte [es:di + F_DRIVE], 0
        mov     ax, E_NOMORE
        je      fcb_search.fail
        test    byte [es:di + F_DRIVE], 0x80
        jz      .local
        jmp     netfcbnext
.local: mov     ax, [es:di + F_COUNT]
        mov     [fcbcount], ax
fcb_search:
        call    fcb_dir
        jc      .fail
        mov     ax, [fcbcount]
        cmp     word [found_dev], 0
        je      .file
        or      ax, ax                  ; a device is found once
        mov     ax, E_NOMORE
        jnz     .fail
        mov     al, 0x40
        call    blankentry
        mov     word [dircount], 1
        jmp     short .found
.file:  mov     [dircount], ax
        call    dir_find
        jc      .fail
.found: les     di, [fcbp]
        mov     ax, [dircount]
        mov     [es:di + F_COUNT], ax
        mov     al, [fcbattr]
        mov     [es:di + F_ATTR], al
        mov     bx, [dpb]
        mov     al, [bx + DPB.drive]
        inc     ax
        mov     [es:di + F_DRIVE], al
        les     di, [dta]
        cmp     byte [fcbext], 0
        je      .plain
        mov     al, 0xFF
        stosb
        xor     ax, ax
        stosw
        stosw
        stosb
        mov     al, [fcbattr]
        stosb
.plain: mov     bx, [dpb]
        mov     al, [bx + DPB.drive]
        inc     ax
        stosb
        mov     si, dentry
        mov     cx, 16
        rep     movsw
        jmp     fcb_ok
.fail:  jmp     fcb_fail

fcb_delete:                             ; 13
        call    fcb_get
        mov     word [fcbcount], 0      ; here: files deleted
        call    fcb_dir
        jc      .fail
        cmp     word [found_dev], 0
        mov     ax, E_ACCESS
        jne     .fail
        and     byte [srchattr], ~0x10
.next:  call    dir_find
        jc      .end
        test    byte [dentry + 11], 1
        jnz     .next
        call    editentry
        jc      .fail
        mov     byte [es:di], 0xE5
        test    byte [dentry + 11], 8
        jnz     .count
        mov     ax, [dentry + 26]
        call    freechain
        jc      .fail
.count: inc     word [fcbcount]
        jmp     .next
.end:   cmp     ax, E_NOMORE
        jne     .fail
        mov     ax, E_NOFILE
        cmp     word [fcbcount], 0
        je      .fail
        call    flushall
        jc      .fail
        jmp     fcb_ok
.fail:  jmp     fcb_fail

fcb_rename:                             ; 17: new name at offset 17
        call    fcb_get
        mov     word [fcbcount], 0
        call    fcb_dir
        jc      .fail
        cmp     word [found_dev], 0
        mov     ax, E_ACCESS
        jne     .fail
.next:  mov     bx, FCB.name            ; finding the duplicate changed it
        call    fcb_name
        mov     al, [fcbattr]
        mov     [srchattr], al
        call    dir_find
        jc      .end
        push    ds
        pop     es
        mov     si, dentry              ; remember the entry
        mov     di, rn_entry
        mov     cx, 16
        rep     movsw
        mov     ax, [dentsec]
        mov     [rn_sec], ax
        mov     ax, [dentsec + 2]
        mov     [rn_sec + 2], ax
        mov     al, [dentidx]
        mov     [rn_idx], al
        mov     bx, FCB.name + 16
        call    fcb_name
        mov     di, name11              ; ? keeps the old character
        mov     si, rn_entry
        mov     cx, 11
.char:  lodsb
        cmp     byte [di], '?'
        jne     .keep
        mov     [di], al
.keep:  inc     di
        loop    .char
        mov     ax, E_ACCESS
        cmp     byte [name11], ' '      ; not to no name, nor to a device's
        je      .fail                   ; (MS-DOS)
        call    finddev
        mov     word [found_dev], 0
        mov     ax, E_ACCESS
        jnc     .fail
        push    word [dircount]
        mov     ax, [dirclus]
        call    dir_open
        mov     byte [srchattr], 0x16
        call    dir_find
        pop     bx
        mov     cx, ax
        mov     ax, E_ACCESS
        jnc     .fail                   ; the new name is taken
        cmp     cx, E_NOMORE
        mov     ax, cx
        jne     .fail
        mov     word [da_rel], 0xFFFF
        mov     [dircount], bx
        call    fn_rename.old
        call    editentry
        jc      .fail
        mov     si, name11
        mov     cx, 11
        rep     movsb
        inc     word [fcbcount]
        jmp     .next
.end:   cmp     ax, E_NOMORE
        jne     .fail
        mov     ax, E_NOFILE
        cmp     word [fcbcount], 0
        je      .fail
        call    flushall
        jc      .fail
        jmp     fcb_ok
.fail:  jmp     fcb_fail

; ---- reading and writing -----------------------------------------------

fcb_seqread:                            ; 14
        mov     al, 0
        jmp     short fcb_seq
fcb_seqwrite:                           ; 15
        mov     al, 1
fcb_seq:
        mov     [fcbwrite], al
        call    fcb_get
        call    fcb_current
        mov     cx, 1
        call    fcb_io
        cmp     byte [bp + R.ax], 1     ; nothing done: stay here
        je      .ret
        cmp     byte [bp + R.ax], 2
        jne     fcb_setcurrent
.ret:   ret

fcb_ranread:                            ; 21
        mov     al, 0
        jmp     short fcb_ran
fcb_ranwrite:                           ; 22
        mov     al, 1
fcb_ran:
        mov     [fcbwrite], al
        call    fcb_get
        call    fcb_random
        push    ax
        push    dx
        call    fcb_setcurrent
        pop     dx
        pop     ax
        mov     cx, 1
        jmp     fcb_io

fcb_blkread:                            ; 27
        mov     al, 0
        jmp     short fcb_blk
fcb_blkwrite:                           ; 28
        mov     al, 1
fcb_blk:
        mov     [fcbwrite], al
        mov     cx, [bp + R.cx]
        call    fcb_get
        call    fcb_random
        call    fcb_io
        mov     [bp + R.cx], cx
        push    ax
        push    dx
        call    fcb_setcurrent
        pop     dx
        pop     ax
        jmp     fcb_setrandom

fcb_filesize:                           ; 23
        call    fcb_get
        call    fcb_dir
        jc      .fail
        and     byte [srchattr], 0x06   ; hidden ones only if asked for
        call    dir_find
        jc      .fail
        call    fcb_recsize
        mov     ax, [dentry + 30]       ; records, rounded up
        xor     dx, dx
        div     bx
        mov     cx, ax
        mov     ax, [dentry + 28]
        div     bx
        or      dx, dx
        mov     dx, cx
        jz      .even
        add     ax, 1
        adc     dx, 0
.even:  call    fcb_setrandom
        jmp     fcb_ok
.fail:  jmp     fcb_fail

fcb_setran:                             ; 24
        call    fcb_get
        call    fcb_current
fcb_setrandom:                          ; random record = DX:AX
        les     di, [fcbp]
        mov     [es:di + FCB.random], ax
        mov     [es:di + FCB.random + 2], dl
        cmp     word [es:di + FCB.recsize], 64
        jae     .ret                    ; only three bytes then
        mov     [es:di + FCB.random + 3], dh
.ret:   ret

fcb_recsize:                            ; BX = record size
        les     di, [fcbp]
        mov     bx, [es:di + FCB.recsize]
        or      bx, bx
        jnz     .ret
        mov     bx, 128
.ret:   ret

fcb_current:                            ; DX:AX = current block and record
        mov     ax, [es:di + FCB.block]
        mov     dx, 128
        mul     dx
        add     al, [es:di + FCB.rec]
        adc     ah, 0
        adc     dx, 0
        ret
fcb_setcurrent:                         ; and back
        les     di, [fcbp]
        mov     cl, al
        and     cl, 127
        mov     [es:di + FCB.rec], cl
        shl     ax, 1
        rcl     dx, 1
        mov     al, ah
        mov     ah, dl
        mov     [es:di + FCB.block], ax
        ret
fcb_random:
        mov     ax, [es:di + FCB.random]
        mov     dx, [es:di + FCB.random + 2]
        cmp     word [es:di + FCB.recsize], 64
        jb      .ret
        xor     dh, dh
.ret:   ret

; Read or write CX records from record DX:AX at the DTA. The result goes to
; the caller's AL. Returns CX = records done, DX:AX = the record after them.
fcb_io: mov     [fcbrec], ax
        mov     [fcbrec + 2], dx
        mov     byte [bp + R.ax], 0
        push    cx
        call    fcb_load
        pop     cx
        jc      .none
        cmp     byte [fcbwrite], 0
        je      .writable
        cmp     byte [fcbsig], FCB_RO
        je      .none
.writable:
        call    fcb_recsize
        mov     ax, [fcbrec]            ; position = record * size
        mul     bx
        mov     [si + SFT.pos], ax
        mov     [si + SFT.pos + 2], dx
        mov     ax, [fcbrec + 2]
        mul     bx
        add     [si + SFT.pos + 2], ax
        mov     ax, cx                  ; does it fit behind the DTA?
        mul     bx
        mov     di, [dta]
        or      dx, dx
        jnz     .wrap
        add     ax, di
        jnc     .fits
        jz      .fits                   ; exactly up to the end
.wrap:  mov     byte [bp + R.ax], 2
        mov     ax, di
        neg     ax                      ; bytes there are
        jnz     .room
        dec     ax                      ; 64 KB do not fit in CX
.room:
        xor     dx, dx
        div     bx
        mov     cx, ax
        or      ax, ax
        jz      .nothing
.fits:  mov     ax, cx
        mul     bx
        mov     cx, ax                  ; bytes
        mov     es, [dta + 2]
        cmp     byte [fcbwrite], 0
        jne     .write
        push    cx
        call    file_read
        pop     dx
        jc      .none
        cmp     cx, dx
        je      .all
        mov     byte [bp + R.ax], 1     ; end of file
        mov     ax, cx
        xor     dx, dx
        call    fcb_recsize
        div     bx
        mov     cx, ax
        or      dx, dx
        jz      .done
        mov     byte [bp + R.ax], 3     ; part of a record: fill it up
        inc     cx
        push    cx
        mov     ax, cx
        push    dx
        mul     bx
        pop     dx
        mov     cx, bx
        sub     cx, dx
        mov     di, ax
        sub     di, cx
        add     di, [dta]
        mov     es, [dta + 2]
        xor     al, al
        rep     stosb
        pop     cx
        jmp     short .done
.write: push    cx
        call    file_write
        pop     dx
        pushf
        push    cx
        push    dx
        test    byte [si + SFT.info], 0x80
        jnz     .device
        les     di, [fcbp]              ; what the file looks like now
        mov     ax, [si + SFT.size]
        mov     [es:di + FCB.size], ax
        mov     ax, [si + SFT.size + 2]
        mov     [es:di + FCB.size + 2], ax
        mov     ax, [si + SFT.start]
        mov     [es:di + FCB.start], ax
        mov     al, [si + SFT.info]
        mov     [es:di + FCB.info], al
        push    es
        push    di
        call    timestamp
        pop     di
        pop     es
        mov     [es:di + FCB.time], ax
        mov     [es:di + FCB.date], dx
.device:
        pop     dx
        pop     cx
        popf
        jc      .none
        cmp     cx, dx
        je      .all
        mov     byte [bp + R.ax], 1     ; disk full
.all:   call    fcb_recsize
        mov     ax, cx
        xor     dx, dx
        div     bx
        mov     cx, ax
.done:  mov     ax, [fcbrec]
        mov     dx, [fcbrec + 2]
        add     ax, cx
        adc     dx, 0
        ret
.none:  mov     byte [bp + R.ax], 1
.nothing:
        xor     cx, cx
        jmp     .done
