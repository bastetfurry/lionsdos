; SPDX-License-Identifier: GPL-3.0-only
; CONFIG.SYS. Part of the start-up code: DS = ES = CS = SS here.
;
; The file is read once and gone through three times:
;   1   settings, because the tables they size lie below everything else
;   2   DEVICE=, with the final tables in place
;   3   INSTALL=, when all drivers are there

CFGMAX  equ     8192                    ; what lies behind this is ignored
MAXLINE equ     250

; Read the file to i_cfg. Carry if there is none.
i_readcfg:
        mov     byte [i_cfg], 0         ; none: what RAM holds is no CONFIG.SYS
        mov     dx, i_cfgname
        mov     ax, 0x3D00
        int     0x21
        jc      .ret
        mov     bx, ax
        mov     cx, CFGMAX
        mov     dx, i_cfg
        mov     ah, 0x3F
        int     0x21
        jnc     .read
        xor     ax, ax
.read:  mov     di, i_cfg
        add     di, ax
        mov     byte [di], 0
        mov     ah, 0x3E
        int     0x21
        mov     di, i_cfg               ; Ctrl-Z ends it as well
.scan:  cmp     byte [di], 0
        je      .ok
        inc     di
        cmp     byte [di - 1], 0x1A
        jne     .scan
        mov     byte [di - 1], 0
.ok:    clc
.ret:   ret

; Pass AL over all lines
i_parse:
        mov     [i_pass], al
        mov     word [i_lineno], 0
        mov     si, i_cfg
.line:  cmp     byte [si], 0
        je      .ret
        inc     word [i_lineno]
        mov     di, i_text
.copy:  lodsb
        or      al, al
        jz      .last
        cmp     al, 10
        je      .got
        cmp     al, 13
        je      .copy
        call    i_upper
        cmp     di, i_text + MAXLINE
        jae     .copy
        stosb
        jmp     .copy
.last:  dec     si
.got:   mov     ax, 0x0A0D              ; drivers get it this way
        stosw
        push    si
        call    i_command
        pop     si
        jmp     .line
.ret:   ret

; One line in i_text
i_command:
        mov     si, i_text
        call    i_skip
        cmp     al, 13
        je      .ret
        cmp     al, ';'
        je      .ret
        mov     di, i_words
.word:  mov     bx, si
.char:  mov     al, [di]
        inc     di
        or      al, al
        jz      .end
        cmp     al, [bx]
        jne     .not
        inc     bx
        jmp     .char
.not:   mov     al, [di]                ; to the end of this word
        inc     di
        or      al, al
        jnz     .not
.other: inc     di
        inc     di
        cmp     byte [di], 0
        jne     .word
        mov     dx, i_munknown
        cmp     byte [i_pass], 2
        je      i_error
        ret
.end:   mov     al, [bx]
        call    i_isdelim
        jne     .other
        mov     si, bx
        call    i_skip                  ; SI = value, AL = its first character
        mov     bl, [i_pass]
        call    [di]
        cmp     byte [i_pass], 2        ; a driver may have brought upper
        je      i_umbs                  ; memory
.ret:   ret

; SI to the first character that is not a delimiter, also in AL
i_skip: lodsb
        cmp     al, 13
        je      .found
        cmp     al, ';'
        je      .found
        call    i_isdelim
        je      i_skip
.found: dec     si
        ret

i_isdelim:                              ; ZF set if AL separates words
        cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, '='
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, ';'
        je      .ret
        cmp     al, 13
.ret:   ret

i_upper:
        cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 0x20
.ret:   ret

; Say what is wrong with this line, DX = text. Keeps nothing but SI.
i_error:
        push    si
        push    dx
        mov     dx, i_mline
        mov     ah, 9
        int     0x21
        mov     ax, [i_lineno]
        mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.digit: pop     dx
        add     dl, '0'
        mov     ah, 2
        int     0x21
        loop    .digit
        mov     dx, i_mcolon
        mov     ah, 9
        int     0x21
        pop     dx
        int     0x21
        mov     dx, i_mcrlf
        int     0x21
        pop     si
i_ignore:
        ret

; Number at SI to AX. Carry if there is none or it is above 255.
i_number:
        xor     ax, ax
        xor     cx, cx
.next:  mov     cl, [si]
        sub     cl, '0'
        jb      .end
        cmp     cl, 9
        ja      .end
        inc     si
        inc     ch
        mov     bl, 10
        mul     bl
        add     al, cl
        adc     ah, 0
        jz      .next
.bad:   stc
        ret
.end:   or      ch, ch
        jz      .bad
        clc
        ret

; ---- settings ----------------------------------------------------------
i_dofiles:
        cmp     bl, 3
        je      i_ignore
        call    i_number
        jc      i_badvalue
        cmp     al, 8
        jb      i_badvalue
        cmp     al, NFILES
        jae     .set
        mov     al, NFILES
.set:   mov     [i_files], al
        ret
i_badvalue:                             ; said in pass 2, with all other errors
        mov     dx, i_mvalue
i_fail: cmp     byte [i_pass], 2
        jne     i_ignore
        jmp     i_error

; BUFFERS=n[,m][,HMA]: n of 1-99; m, read-ahead, 0-8 and ignored. HMA (ours):
; all but two in the HMA, see i_farbufs
i_dobuffers:
        cmp     bl, 3
        je      i_ignore
        call    i_number
        jc      i_badvalue
        dec     al
        cmp     al, 99
        jae     i_badvalue
        inc     al
        mov     [i_buffers], al
        mov     byte [i_bufhma], 0
        call    .blank
        cmp     al, ','
        jne     .end
        inc     si
        call    .blank
        cmp     al, ','                 ; n,,HMA
        je      .third
        cmp     al, 13                  ; n,
        je      .ret
        call    i_number
        jc      i_badvalue
        cmp     al, 8
        ja      i_badvalue
        call    .blank
        cmp     al, ','
        jne     .end
.third: inc     si
        call    .blank
        cmp     word [si], 'HM'
        jne     i_badvalue
        cmp     byte [si + 2], 'A'
        jne     i_badvalue
        add     si, 3
        mov     byte [i_bufhma], 1
        call    .blank
.end:   cmp     al, 13
        je      .ret
        cmp     al, ';'
        jne     i_badvalue
.ret:   ret
.blank: mov     al, [si]                ; AL = the next one that is no blank
        cmp     al, ' '
        je      .skip
        cmp     al, 9
        jne     .ret
.skip:  inc     si
        jmp     .blank

i_dolastdrive:
        cmp     bl, 3
        je      i_ignore
        sub     al, 'A' - 1
        jbe     i_badvalue
        cmp     al, 26
        ja      i_badvalue
        mov     [i_lastdrive], al
        ret

i_dobreak:
        cmp     bl, 3
        je      i_ignore
        mov     dl, 1
        cmp     word [si], 'ON'
        je      .set
        dec     dx
        cmp     word [si], 'OF'
        jne     i_badvalue
.set:   mov     ax, 0x3301
        int     0x21
        ret

i_dolater:
        mov     dx, i_mlater
        cmp     bl, 2
        je      i_error
        ret

i_doshell:
        cmp     bl, 1
        jne     i_ignore
        mov     byte [i_hasshell], 1
        mov     di, i_shell
        call    i_getpath
.blank: mov     al, [si]
        inc     si
        cmp     al, ' '
        je      .blank
        dec     si
        mov     di, i_stail
        jmp     i_gettail

; File name at SI to DI, zero-terminated
i_getpath:
        mov     cx, 127
.next:  mov     al, [si]
        cmp     al, '/'
        je      .end
        call    i_isdelim
        je      .end
        inc     si
        stosb
        loop    .next
.end:   mov     byte [di], 0
        ret

; The rest of the line at SI to DI as a command tail
i_gettail:
        mov     bx, di
        inc     di
        xor     cx, cx
.next:  lodsb
        stosb
        cmp     al, 13
        je      .end
        inc     cx
        cmp     cl, 126
        jb      .next
        mov     byte [di], 13
.end:   mov     [bx], cl
        ret

; ---- programs ----------------------------------------------------------
i_doinstall:
        cmp     bl, 3
        jne     i_ignore
        mov     di, i_path
        call    i_getpath
        mov     di, i_tail
        call    i_gettail
        push    ds
        mov     ds, [cs:i_psp]
        mov     ax, ds
        add     ax, SHELLENV
        pop     ds
        mov     bx, i_parm
        mov     [bx], ax
        mov     word [bx + 2], i_tail
        mov     [bx + 4], cs
        mov     ax, [i_psp]
        mov     [bx + 8], ax
        mov     [bx + 12], ax
        mov     dx, i_path
        mov     ax, 0x4B00
        int     0x21
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        jc      i_missing
        ret
i_missing:
        mov     dx, i_mmissing
        jmp     i_error

; ---- drivers -----------------------------------------------------------
i_dodevhigh:
        mov     byte [i_hi], 1
        jmp     short i_dodevice.dev
i_dodevice:
        mov     byte [i_hi], 0
.dev:   cmp     bl, 2
        je      .go
        ret
.go:    cmp     word [si], 'SI'         ; DEVICEHIGH SIZE=n file
        jne     .file
        cmp     word [si + 2], 'ZE'
        jne     .file
        cmp     byte [si + 4], '='
        jne     .file
        add     si, 5
.size:  lodsb
        call    i_isdelim
        jne     .size
        dec     si
        call    i_skip
.file:  mov     [i_drvline], si
        mov     di, i_path
        call    i_getpath
        mov     dx, i_path              ; how big is it?
        mov     ax, 0x3D00
        int     0x21
        jc      i_missing
        mov     bx, ax
        xor     cx, cx
        xor     dx, dx
        mov     ax, 0x4202
        int     0x21
        push    ax
        push    dx
        mov     ah, 0x3E
        int     0x21
        pop     dx
        pop     ax
        add     ax, 15
        adc     dx, 0
        mov     cx, 4
.paras: shr     dx, 1
        rcr     ax, 1
        loop    .paras
        or      ax, ax
        jz      i_missing
        mov     [i_fparas], ax
        inc     ax
        mov     cx, ax                  ; load it into the largest block,
        call    i_high                  ; in upper memory if it fits there
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        cmp     bx, cx
        jae     .room
        call    i_low
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        mov     dx, i_mmemory
        cmp     bx, cx
        jb      i_error
.room:  mov     [i_size], bx
        mov     ah, 0x48
        int     0x21
        call    i_low
        inc     ax                      ; a paragraph for its name, see below
        dec     word [i_size]
        mov     [i_start], ax
        mov     [i_end], ax
        mov     [i_hdr + 2], ax
        mov     word [i_hdr], 0
        mov     bx, i_parm
        mov     [bx], ax
        mov     [bx + 2], ax
        mov     dx, i_path
        mov     ax, 0x4B03
        int     0x21
        jnc     .loaded
        call    .free
        jmp     i_missing
.loaded:
        call    i_himem
        jmp     short .header
.free:  mov     ax, [i_start]
        dec     ax
        mov     es, ax
        mov     ah, 0x49
        int     0x21
        push    cs
        pop     es
        ret

.header:                                ; one file may hold several drivers
        call    i_initdrv
        les     di, [i_hdr]
        mov     bx, [es:di]             ; linking overwrites this
        push    bx
        jc      .skip
        call    i_linkdrv
.skip:  push    cs
        pop     es
        pop     bx
        mov     [i_hdr], bx
        cmp     bx, 0xFFFF
        jne     .header

        mov     dx, [i_start]           ; keep what they asked for
        mov     bx, [i_end]
        sub     bx, dx
        jz      .free
        dec     dx
        mov     es, dx
        push    bx
        inc     bx
        mov     ah, 0x4A
        int     0x21
        pop     bx
        ; The block belongs to DOS now. As in MS-DOS, its name is SD and the
        ; driver has a control block of its own inside: D, segment, size, name.
        mov     ax, dx
        dec     ax
        mov     es, ax
        mov     word [es:1], 8
        mov     word [es:8], 'SD'
        mov     es, dx
        inc     dx
        mov     byte [es:0], 'D'
        mov     [es:1], dx
        mov     [es:3], bx
        mov     si, i_path              ; under its file name
        mov     bx, si
.name:  lodsb
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        jne     .char
.part:  mov     bx, si
.char:  or      al, al
        jnz     .name
        mov     si, bx
        mov     di, 8
        mov     cx, 8
.store: lodsb
        cmp     al, '.'
        je      .pad
        or      al, al
        jz      .pad
        stosb
        loop    .store
        jmp     short .done
.pad:   xor     al, al
        rep     stosb
.done:  push    cs
        pop     es
        ret

; HIMEM.SYS (2.77 of MS-DOS 5, 3.07 of Windows for Workgroups 3.11) loaded
; below 40 KB copies its code up to there, to the segment 40 KB less its own
; size above where it was loaded, and moves it down by that many paragraphs
; later. When that is less than the code, the two places overlap, and HIMEM
; reads its own segment from the moved code and writes a word to [that:8]:
; anywhere, into DOS too. MS-DOS is too big to leave room for HIMEM there.
; Such a driver goes further up in its block then, past the overlap, by moving
; it before it starts: the block ends where HIMEM's code does in any case, so
; no memory is lost.
HM_PARAS        equ 0x100               ; more than the code it moves
i_himem:
        push    ds
        cld
        mov     es, [i_hdr + 2]
        mov     cx, [i_fparas]          ; look in its first 32 KB for the code
        cmp     cx, 0x800
        jb      .size
        mov     cx, 0x800
.size:  shl     cx, 1
        shl     cx, 1
        shl     cx, 1
        shl     cx, 1
        sub     cx, .sig_end - .sig + 5
        jbe     .ret
        xor     bx, bx
.look:  cmp     word [es:bx], 0xC88C    ; MOV AX,CS / MOV CX,size / the rest
        jne     .next
        cmp     byte [es:bx + 2], 0xB9
        jne     .next
        lea     di, [bx + 5]
        mov     si, .sig
        push    cx
        mov     cx, .sig_end - .sig
        repe    cmpsb
        pop     cx
        je      .found
.next:  inc     bx
        loop    .look
.ret:   pop     ds
        push    cs
        pop     es
        ret
.found: mov     ax, [es:bx + 3]         ; its size: AX = paragraphs above
        add     ax, 15
        shr     ax, 1
        shr     ax, 1
        shr     ax, 1
        shr     ax, 1
        add     ax, [i_hdr + 2]
        sub     ax, 0xA00
        jbe     .ret                    ; at 40 KB or below: it stays there
        cmp     ax, HM_PARAS
        jae     .ret                    ; far enough
        neg     ax
        add     ax, HM_PARAS            ; AX = paragraphs to go up
        mov     dx, [i_fparas]
        add     dx, ax
        mov     cx, [i_hdr + 2]
        sub     cx, [i_start]
        add     dx, cx
        cmp     dx, [i_size]
        ja      .ret                    ; no room for it
        mov     bx, [i_fparas]          ; a paragraph at a time, from the end
        mov     dx, [i_hdr + 2]
        add     dx, bx
        std
.move:  dec     dx
        mov     ds, dx
        add     dx, ax
        mov     es, dx
        sub     dx, ax
        mov     si, 14
        mov     di, si
        mov     cx, 8
        rep     movsw
        dec     bx
        jnz     .move
        cld
        pop     ds
        add     [i_hdr + 2], ax
        mov     ax, [i_hdr + 2]
        mov     [i_end], ax
        push    cs
        pop     es
        ret
.sig:   db      0x83, 0xC1, 0x0F, 0xD1, 0xE9, 0xD1, 0xE9, 0xD1, 0xE9, 0xD1, 0xE9
        db      0x03, 0xC1, 0x3D, 0x00, 0x0A
.sig_end:

; Let the driver at [i_hdr] start up. Carry if it does not want to stay.
i_initdrv:
        mov     bx, i_req
        mov     di, bx
        mov     cx, 13
        xor     ax, ax
        rep     stosw
        mov     byte [bx + REQ.len], 24
        mov     ax, [i_start]           ; end of the memory it could have
        add     ax, [i_size]
        mov     [bx + 16], ax
        mov     ax, [i_drvline]
        mov     [bx + 18], ax
        mov     [bx + 20], cs
        call    i_freeslot
        mov     [bx + 22], al
        les     di, [i_hdr]
        mov     ax, [es:di + 6]
        mov     [i_call], ax
        mov     [i_call + 2], es
        mov     ax, [es:di + 8]
        mov     [i_call2], ax
        mov     [i_call2 + 2], es
        push    cs
        pop     es
        push    bp
        call    far [i_call]
        push    cs
        pop     ds
        push    cs
        pop     es
        mov     bx, i_req
        call    far [i_call2]
        pop     bp
        sti
        cld
        push    cs
        pop     ds
        push    cs
        pop     es
        mov     bx, i_req
        test    byte [bx + REQ.status + 1], 0x80
        jnz     .no
        mov     ax, [bx + 14]           ; first byte it does not need
        add     ax, 15
        rcr     ax, 1
        mov     cl, 3
        shr     ax, cl
        add     ax, [bx + 16]
        cmp     ax, [i_start]
        jbe     .no
        mov     cx, [i_start]
        add     cx, [i_size]
        cmp     ax, cx
        jbe     .fits
        mov     ax, cx
.fits:  les     di, [i_hdr]             ; a disk driver without disks goes
        test    byte [es:di + 5], 0x80
        push    cs
        pop     es
        jnz     .stay
        cmp     byte [bx + 13], 0
        je      .no
.stay:  cmp     ax, [i_end]             ; the most any driver of the file
        jbe     .kept                   ; keeps
        mov     [i_end], ax
.kept:  clc
        ret
.no:    stc
        ret

; First drive letter for a driver: C: or behind all others. AL = 0 for A:.
i_freeslot:
        push    cx
        push    di
        push    ds
        mov     ax, DOSSEG
        mov     ds, ax
        mov     al, [slots]
        mov     cx, ax
        mov     ah, UNIT_size
        mul     ah
        mov     di, ax
        add     di, [units]
        sub     di, UNIT_size
        mov     al, cl
.next:  cmp     byte [di + UNIT.bios], 0xFF
        jne     .found
        sub     di, UNIT_size
        dec     al
        cmp     al, 2
        ja      .next
.found: pop     ds
        pop     di
        pop     cx
        ret

; Make the driver at [i_hdr] part of the system
i_linkdrv:
        les     di, [i_hdr]
        mov     ax, DOSSEG
        mov     ds, ax
        mov     ax, [dev_nul]           ; right behind NUL: found first
        mov     [es:di], ax
        mov     ax, [dev_nul + 2]
        mov     [es:di + 2], ax
        mov     [dev_nul], di
        mov     [dev_nul + 2], es
        mov     ax, [es:di + 4]
        or      ax, ax
        jns     .disks
        test    al, 3
        jz      .nocon
        mov     [lol_con], di
        mov     [lol_con + 2], es
.nocon: test    al, 8
        jz      .ret
        mov     [lol_clock], di
        mov     [lol_clock + 2], es
.ret:   push    cs
        pop     ds
        ret

.disks: mov     cl, [cs:i_req + 13]
        mov     [es:di + 10], cl
        xor     ch, ch
        xor     bx, bx                  ; BX = its unit
.unit:  push    cx
        call    i_freeslot
        mov     dx, i_mletters
        cmp     al, [slots]
        jae     .error
        les     si, [cs:i_req + 18]     ; table of pointers to the parameters
        add     si, bx
        add     si, bx
        mov     si, [es:si]             ; ES:SI = parameters
        mov     dx, i_msectors
        cmp     word [es:si], 512
        jne     .error
        mov     dl, al
        mov     ah, UNIT_size
        mul     ah
        mov     di, ax
        add     di, [units]
        mov     byte [di + UNIT.bios], FOREIGN
        mov     al, dl
        push    bx
        call    i_dpb                   ; BX = DPB
        mov     di, bx
        pop     bx
        mov     [di + DPB.unit], bl
        mov     ax, [es:si + 3]
        mov     [di + DPB.reserved], ax
        mov     al, [es:si + 10]
        mov     [di + DPB.media], al
        mov     ax, [cs:i_hdr]
        mov     [di + DPB.dev], ax
        mov     ax, [cs:i_hdr + 2]
        mov     [di + DPB.dev + 2], ax
        mov     al, dl
        call    i_cds
        inc     dl
        cmp     [lastdrive], dl
        jae     .last
        mov     [lastdrive], dl
.last:  inc     byte [nblock]
        mov     word [di + DPB.next], 0xFFFF
        mov     word [di + DPB.next + 2], 0xFFFF
        mov     si, lol_dpb             ; all DPBs are in our segment
.walk:  cmp     word [si], 0xFFFF
        je      .append
        mov     si, [si]
        add     si, DPB.next
        jmp     .walk
.append:
        mov     [si], di
        mov     [si + 2], ds
.more:  inc     bx
        pop     cx
        dec     cx
        jz      .ret
        jmp     .unit
.error: push    bx
        push    ds
        push    cs
        pop     ds
        call    i_error
        pop     ds
        pop     bx
        jmp     .more

; ---- kernel modules (docs/MODULES.md) ---------------------------------------
; MODULE=file [arguments]. As LOADMOD does it, but into the memory that
; DEVICE= drivers get: no hole is left below.
i_domodule:
        cmp     bl, 2
        je      .go
        ret
.go:    mov     di, i_path
        call    i_getpath
        mov     di, i_tail              ; the rest: its arguments, end with 0
.arg:   lodsb
        cmp     al, 13
        je      .end
        stosb
        cmp     di, i_tail + 127
        jb      .arg
.end:   mov     byte [di], 0
        mov     dx, i_path
        mov     ax, 0x3D00
        int     0x21
        jc      i_missing
        mov     bx, ax
        mov     dx, i_khdr
        mov     cx, KMD_size
        mov     ah, 0x3F
        int     0x21
        jc      .bad
        cmp     ax, cx
        jne     .bad
        cmp     word [i_khdr], 'KM'
        jne     .bad
        cmp     word [i_khdr + 2], 'D' + 256 * KMD_VERSION
        jne     .bad
        xor     cx, cx                  ; its size: within the memory it
        xor     dx, dx                  ; asks for, and 64 KB
        mov     ax, 0x4202
        int     0x21
        or      dx, dx
        jnz     .bad
        mov     [i_size], ax
        add     ax, 15
        rcr     ax, 1
        mov     cl, 3
        shr     ax, cl
        cmp     ax, [i_khdr + KMD.paras]
        ja      .bad
        cmp     word [i_khdr + KMD.paras], 0x1000
        ja      .bad
        xor     cx, cx
        xor     dx, dx
        mov     ax, 0x4200
        int     0x21
        push    bx
        mov     bx, [i_khdr + KMD.paras]
        mov     byte [i_hi], 1          ; in upper memory if it fits there
        call    i_alloc
        pop     bx
        jc      .nomem
        mov     [i_start], ax
        mov     cx, [i_size]
        push    ds
        mov     ds, ax
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        pushf
        mov     ah, 0x3E
        int     0x21
        popf
        jc      .badfree
        mov     ax, [i_start]           ; its block: its own, named
        dec     ax
        mov     es, ax
        inc     ax
        mov     [es:1], ax
        mov     si, i_khdr + KMD.name
        mov     di, 8
        mov     cx, 4
        rep     movsw
        mov     [i_call + 2], ax        ; its init, far
        mov     ax, [i_khdr + KMD.init]
        mov     [i_call], ax
        push    cs
        pop     es
        mov     si, i_tail
        mov     di, i_path              ; where it comes from
        push    ds
        mov     ds, [i_call + 2]
        call    far [cs:i_call]
        pop     ds
        cld
        mov     es, [i_start]
        jc      .refused
        or      ax, ax                  ; what it keeps
        jz      .all
        add     ax, 15
        rcr     ax, 1
        mov     cl, 3
        shr     ax, cl
        cmp     ax, 2                   ; (its header at least)
        jae     .shrink
        mov     ax, 2
.shrink:
        cmp     ax, [i_khdr + KMD.paras]
        jae     .all
        mov     bx, ax
        mov     ah, 0x4A
        int     0x21
.all:   mov     ax, es                  ; its size now, from its MCB
        dec     ax
        push    ds
        mov     ds, ax
        mov     ax, [3]
        pop     ds
        mov     [es:KMD.keep], ax
        mov     di, [es:KMD.dev]        ; its device
        or      di, di
        jz      .list
        mov     dx, es
        call    kl_link
        mov     es, [i_start]
.list:  push    ds                      ; first in the list
        mov     ax, DOSSEG
        mov     ds, ax
        mov     ax, [mod_head]
        mov     [es:KMD.next], ax
        mov     ax, [mod_head + 2]
        mov     [es:KMD.next + 2], ax
        mov     word [mod_head], 0
        mov     [mod_head + 2], es
        pop     ds
        push    cs
        pop     es
        ret
.refused:                               ; its message, DX in its segment
        mov     si, dx
        mov     di, i_tail
        push    cs
        pop     es
        push    ds
        mov     ds, [cs:i_start]
        or      si, si
        jz      .copied
.copy:  lodsb
        or      al, al
        jz      .copied
        stosb
        cmp     di, i_tail + 120
        jb      .copy
.copied:
        pop     ds
        mov     al, '$'
        stosb
        call    .free
        mov     dx, i_tail
        cmp     di, i_tail + 1
        jne     .error
        mov     dx, i_mrefused
.error: jmp     i_error
.nomem: mov     ah, 0x3E
        int     0x21
        mov     dx, i_mmemory
        jmp     i_error
.badfree:
        call    .free
        jmp     short .notkmd
.bad:   mov     ah, 0x3E
        int     0x21
.notkmd:
        mov     dx, i_mnotkmd
        jmp     i_error
.free:  mov     es, [i_start]
        mov     ah, 0x49
        int     0x21
        push    cs
        pop     es
        ret

kl_lol: dw      lol, DOSSEG
        %include "kmdlink.inc"

; ---- upper memory ------------------------------------------------------
; DOS=[HIGH|LOW][,UMB|,NOUMB]: read in both passes, errors said in pass 2
i_dodos:
        cmp     bl, 3
        je      i_ignore
.word:  call    i_skip
        cmp     al, 13
        je      i_ignore
        mov     di, i_doswords
.try:   mov     bx, si
.char:  mov     al, [di]
        inc     di
        or      al, al
        jz      .end
        cmp     al, [bx]
        jne     .not
        inc     bx
        jmp     .char
.not:   mov     al, [di]                ; to the end of this word
        inc     di
        or      al, al
        jnz     .not
        inc     di
        cmp     byte [di], 0
        jne     .try
        jmp     i_badvalue
.end:   mov     al, [bx]
        call    i_isdelim
        jne     .not
        mov     si, bx
        mov     al, [di]
        mov     ah, al
        and     al, 1
        test    ah, 2
        jnz     .high
        mov     [i_umb], al
        jmp     .word
.high:  mov     [i_dhigh], al
        jmp     .word

; Upper memory from XMS (DOS=UMB): linked into the chain as MS-DOS 5 does
; it, once there is some. The last paragraph below 640 KB becomes a block
; of DOS's, SC, that reaches to the first upper block; another SC fills the
; gap between two of them, in the last paragraph of the lower one.
i_umbs: cmp     byte [i_umb], 0
        je      .ret
        mov     ax, DOSSEG
        mov     es, ax
        cmp     word [es:umb_head], 0xFFFF
        jne     .out
        mov     cl, [i_numb]            ; UMB= gave some
        xor     ch, ch
        or      cx, cx
        jnz     .chain
        mov     ax, 0x4300
        int     0x2F
        cmp     al, 0x80
        jne     .out
        mov     ax, 0x4310
        int     0x2F
        mov     [i_xms], bx
        mov     [i_xms + 2], es
        xor     cx, cx                  ; CX = how many in i_umbtab
.ask:   cmp     cx, I_UMBS
        jae     .got
        mov     ah, 0x10                ; the largest left
        mov     dx, 0xFFFF
        call    far [i_xms]
        cmp     bl, 0xB0
        jne     .got
        mov     ah, 0x10
        call    far [i_xms]
        cmp     ax, 1
        jne     .got
        call    i_umbput
        jmp     .ask
.got:   or      cx, cx
        jnz     .chain
        jmp     .out
.chain: mov     ax, cs                  ; this code's block ends one sooner
        dec     ax                      ; (where it ends now: EMM386 may
        mov     es, ax                  ; have moved the BIOS's data away
        add     ax, [es:3]              ; and given us that too)
        cmp     [i_umbtab], ax          ; UMB= below that: not upper memory
        ja      .below
        jmp     .out
.below: dec     word [es:3]
        mov     byte [es:0], 'M'
        push    ds
        mov     dx, DOSSEG
        mov     ds, dx
        mov     [umb_head], ax
        pop     ds
        mov     si, i_umbtab
.each:  mov     es, ax                  ; ES = the SC block in front
        mov     dx, [si]
        mov     byte [es:0], 'M'
        mov     word [es:1], 8
        sub     dx, ax
        dec     dx
        mov     [es:3], dx
        mov     word [es:8], 'SC'
        xor     ax, ax
        mov     di, 10
        push    cx
        mov     cx, 3
        rep     stosw
        pop     cx
        mov     es, [si]                ; the upper block, free
        mov     ax, [si + 2]
        dec     ax
        mov     bx, es
        cmp     bx, [i_kcode]
        jne     .free
        mov     byte [es:0], 'M'        ; DOS=HIGH: our code first
        mov     word [es:1], 8
        mov     word [es:3], I_KPARAS
        mov     word [es:8], 'LI'
        mov     word [es:10], 'ON'
        mov     word [es:12], 'SD'
        mov     word [es:14], 'OS'
        add     bx, I_KPARAS + 1
        mov     es, bx
        sub     ax, I_KPARAS + 1
.free:  mov     byte [es:0], 'Z'
        mov     word [es:1], 0
        mov     [es:3], ax
        add     si, 4
        loop    .more
        jmp     short .done
.more:  dec     word [es:3]             ; its last paragraph: the next SC
        mov     byte [es:0], 'M'
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        jmp     .each
.done:  mov     ax, DOSSEG              ; not linked in, as in MS-DOS
        mov     es, ax
        mov     es, [es:umb_head]
        mov     byte [es:0], 'Z'
.out:   push    cs
        pop     es
.ret:   ret

; DOS=HIGH, after pass 1: the code into the first upper block of UMB= that
; has room for it, before any driver can take a vector. Else it waits at the
; end of memory for the HMA, which HIMEM may bring (i_unpark). Either way the
; tables go where it was. Pass 2 finds the upper blocks again.
I_KPARAS        equ (code_end - code_begin + 15) / 16
i_tohigh:
        mov     cl, [i_numb]
        mov     byte [i_numb], 0
        xor     ch, ch
        cmp     byte [i_dhigh], 0
        jne     .high
        ret
.high:  mov     si, i_umbtab
        jcxz    .park
.find:  mov     ax, [si + 2]
        sub     ax, I_KPARAS + 1        ; and a block after it
        jb      .next
        cmp     ax, 2
        jae     .fit
.next:  add     si, 4
        loop    .find
.park:  push    es
        mov     ax, DOSSEG              ; HIMEM may ask for room behind it
        mov     es, ax
        mov     word [es:hma_next], (code_end - code_begin + CODE_ORG + 15) & 0xFFF0
        pop     es
        mov     ax, cs                  ; under this code's block
        sub     ax, I_KPARAS + 2
        mov     [i_park], ax
        jmp     short .move
.fit:   mov     ax, [si]
        mov     [i_kcode], ax
.move:  inc     ax                      ; AX = the code's first paragraph
        mov     bx, [i_code]
        add     bx, CODE_ORG / 16
        mov     [i_tables], bx
        sub     ax, CODE_ORG / 16
i_move:                                 ; the code to segment AX
        push    ds
        push    es
        mov     es, ax
        mov     ds, [i_code]
        mov     si, code_begin
        mov     di, si
        mov     cx, code_end - code_begin
        rep     movsb
        pop     es
        pop     ds
        mov     dx, ax
        jmp     i_codeseg
.ret:   ret

; After pass 2: the code that waits at the end of memory into the HMA if
; HIMEM gives it to us, else into upper memory, else low after the drivers.
; Its block there is DOS's, named LIONSDOS for MEM.
i_unpark:
        mov     dx, [i_park]
        or      dx, dx
        jz      .ret
        mov     ax, 0x4300
        int     0x2F
        cmp     al, 0x80
        jne     .block
        mov     ax, 0x4310
        int     0x2F
        mov     [i_xms], bx
        mov     [i_xms + 2], es
        push    cs
        pop     es
        mov     ah, 1                   ; the HMA, all of it
        mov     dx, 0xFFFF
        call    far [i_xms]
        cmp     ax, 1
        jne     .block
        mov     ah, 5                   ; and A20 on: a local enable, as
                                        ; MS-DOS's (Windows' WIN386 counts
                                        ; them with function 6)
        call    far [i_xms]
        cmp     ax, 1
        je      .hma
        mov     ah, 2
        call    far [i_xms]
.block: push    es
        mov     ax, DOSSEG              ; no HMA after all
        mov     es, ax
        mov     word [es:hma_next], 0
        pop     es
        mov     byte [i_hi], 1
        mov     bx, I_KPARAS
        call    i_alloc
        jc      .ret                    ; then it stays where it is
        dec     ax
        mov     es, ax
        mov     word [es:1], 8
        mov     word [es:8], 'LI'
        mov     word [es:10], 'ON'
        mov     word [es:12], 'SD'
        mov     word [es:14], 'OS'
        push    cs
        pop     es
        inc     ax
        sub     ax, CODE_ORG / 16
        jmp     short .move
.hma:   mov     ax, DOSSEG
        mov     es, ax
        mov     byte [es:in_hma], 0x10
        push    cs
        pop     es
        mov     ax, 0xFFFF
.move:  call    i_move
        mov     ax, [i_park]            ; its old block is free
        mov     es, ax
        mov     word [es:1], 0
        call    i_a20stub
        push    cs
        pop     es
.ret:   ret

; In the HMA, DOS needs A20 on. A program may switch it off (XMS local
; disable), and MS-DOS switches it on again when INT 21h comes: here INT 21h
; and 2Fh go through a20stub first, below 1 MB in DOS's own memory, which
; i_layout keeps for it while the code waits for the HMA.
A20_PARAS       equ (a20stub_end - a20stub + 15) / 16
i_a20stub:
        mov     ax, [i_a20seg]
        or      ax, ax
        jz      .ret
        push    ds
        mov     dx, DOSSEG
        mov     ds, dx
        cmp     byte [in_hma], 0
        pop     ds
        je      .ret
        mov     es, ax
        xor     di, di
        mov     si, a20stub
        mov     cx, a20stub_end - a20stub
        rep     movsb
        mov     ax, [i_xms]
        mov     [es:a20stub.xms - a20stub], ax
        mov     ax, [i_xms + 2]
        mov     [es:a20stub.xms - a20stub + 2], ax
        push    ds
        mov     ds, dx
        mov     si, s_int21_entry + 1
        mov     di, a20stub.t21 - a20stub
        mov     ax, a20stub.h21 - a20stub
        call    .via
        mov     si, s_int2f_entry + 1
        mov     di, a20stub.t2f - a20stub
        mov     ax, a20stub.h2f - a20stub
        call    .via
        pop     ds
.ret:   ret
.via:   movsw                           ; where the stub went, then here
        movsw
        mov     [si - 4], ax
        mov     [si - 2], es
        ret

a20stub:
.h21:   call    .chk
        db      0xEA
.t21:   dd      0
.h2f:   call    .chk
        db      0xEA
.t2f:   dd      0
.chk:   push    ds
        push    es
        push    ax
        xor     ax, ax
        mov     ds, ax
        dec     ax
        mov     es, ax
        mov     ax, [0]                 ; 0:0 and FFFF:10 the same: A20
        cmp     ax, [es:0x10]           ; may be off, XMS knows
        jne     .on
        push    bx
        mov     ah, 7
        call    far [cs:.xms - a20stub]
        or      ax, ax
        jnz     .back
        mov     ah, 5
        call    far [cs:.xms - a20stub]
.back:  pop     bx
.on:    pop     ax
        pop     es
        pop     ds
        ret
.xms:   dd      0
a20stub_end:

; BUFFERS=n,,HMA, after i_unpark: i_layout made two of them, the rest go into
; the HMA behind DOS, as many as fit. Without the HMA into a block of DOS's
; of their own, in upper memory if it fits there, named as MS-DOS names its
; tables: SD, and B for buffers inside. No room at all: two it is.
i_farbufs:
        push    es
        mov     ax, DOSSEG
        mov     es, ax
        mov     al, [i_buffers]
        xor     ah, ah
        sub     ax, [es:lol_bufs]       ; AX = how many more
        jbe     .ret
        cmp     byte [es:in_hma], 0
        je      .block
        mov     di, [es:hma_next]
        or      di, di
        jz      .block
        mov     bx, di                  ; how many fit
        neg     bx
        mov     cl, 9
        shr     bx, cl
        cmp     ax, bx
        jbe     .fit
        mov     ax, bx
.fit:   or      ax, ax
        jz      .block
        mov     [es:far_off], di
        mov     word [es:far_seg], 0xFFFF
        mov     byte [es:far_hma], 1
        mov     bx, ax
        mov     cl, 9
        shl     bx, cl
        add     [es:hma_next], bx       ; at the very end: 0, none left
        jmp     short .set
.block: push    ax
        mov     cl, 5
        shl     ax, cl
        inc     ax                      ; and the header inside
        xchg    ax, bx
        mov     al, [i_hi]
        push    ax
        mov     byte [i_hi], 1
        call    i_alloc
        pop     bx
        mov     [i_hi], bl
        pop     cx
        jc      .ret
        mov     bx, DOSSEG
        mov     es, bx
        mov     bx, ax
        inc     bx
        mov     [es:far_seg], bx
        mov     word [es:far_off], 0
        dec     ax
        mov     es, ax
        mov     word [es:1], 8
        mov     word [es:8], 'SD'
        xor     bx, bx
        mov     [es:10], bx
        mov     [es:12], bx
        mov     [es:14], bx
        inc     ax
        mov     es, ax
        mov     byte [es:0], 'B'
        inc     ax
        mov     [es:1], ax
        mov     ax, cx
        mov     cl, 5
        shl     ax, cl
        mov     [es:3], ax
        shr     ax, cl                  ; AX = how many
        mov     cx, DOSSEG
        mov     es, cx
.set:   mov     [es:far_n], ax
        add     [es:lol_bufs], ax
        mov     cl, 3
        shl     ax, cl
        add     [es:bufs_end], ax
.ret:   pop     es
        ret

; Upper block BX, DX paragraphs, into i_umbtab, which holds CX of them, in
; the order of their segments. CX one more.
i_umbput:
        mov     di, cx
        shl     di, 1
        shl     di, 1
        add     di, i_umbtab
.sort:  cmp     di, i_umbtab
        je      .put
        cmp     bx, [di - 4]
        jae     .put
        mov     ax, [di - 4]
        mov     [di], ax
        mov     ax, [di - 2]
        mov     [di + 2], ax
        sub     di, 4
        jmp     .sort
.put:   mov     [di], bx
        mov     [di + 2], dx
        inc     cx
        ret

; UMB=C800-EFFF,...: upper memory where XMS has none to give, as on an XT
; with memory on a card above 640 KB. Each range as far as it is RAM, which
; is tried in steps of 2 KB. Means DOS=UMB too. (LionsDOS)
i_doumb:
        cmp     bl, 3                   ; pass 1 for DOS=HIGH, 2 for the
        je      .ret                    ; messages: i_tohigh starts again
        mov     byte [i_umb], 1
.range: cmp     al, 13
        je      .ret
        cmp     al, ';'
        je      .ret
        call    i_hex
        jc      .bad
        mov     bx, ax
        cmp     byte [si], '-'
        jne     .bad
        inc     si
        call    i_hex
        jc      .bad
        sub     ax, bx                  ; AX = paragraphs - 1
        jbe     .bad
        cmp     bx, 0xA000
        jb      .bad
        push    si
        mov     si, ax
        inc     si                      ; SI = paragraphs not yet tried
        xor     dx, dx                  ; DX = paragraphs that are RAM
.try:   mov     ax, bx
        add     ax, dx
        mov     es, ax
        cli                             ; (DOS=HIGH: our code may be there)
        mov     ax, [es:0]
        mov     cx, [es:2]
        mov     word [es:0], 0xAA55     ; (two words: a bus with nothing on
        mov     word [es:2], 0x55AA     ; it may give back the last one)
        cmp     word [es:0], 0xAA55
        jne     .notram
        cmp     word [es:2], 0x55AA
.notram:
        mov     [es:0], ax
        mov     [es:2], cx
        sti
        jne     .tried
        mov     ax, 0x80
        cmp     si, ax
        jae     .step
        mov     ax, si
.step:  add     dx, ax
        sub     si, ax
        jnz     .try
.tried: pop     si
        push    cs
        pop     es
        cmp     dx, 2
        jb      .noram
        mov     cl, [i_numb]
        xor     ch, ch
        mov     di, i_umbtab            ; none of the others in it
        jcxz    .ok
.other: mov     ax, [di]
        add     ax, [di + 2]
        cmp     bx, ax
        jae     .next
        mov     ax, bx
        add     ax, dx
        cmp     ax, [di]
        ja      .bad
.next:  add     di, 4
        loop    .other
        mov     cl, [i_numb]
.ok:    cmp     cl, I_UMBS
        jae     .bad
        call    i_umbput
        mov     [i_numb], cl
        call    i_skip
        jmp     .range
.noram: mov     dx, i_mnoram
        jmp     i_fail
.bad:   jmp     i_badvalue
.ret:   ret

; Hexadecimal number at SI to AX, up to 4 digits; carry if there is none
i_hex:  xor     ax, ax
        xor     cx, cx
.digit: mov     cl, [si]
        sub     cl, '0'
        cmp     cl, 9
        jbe     .add
        sub     cl, 'A' - '0' - 10
        cmp     cl, 10
        jb      .end
        cmp     cl, 15
        ja      .end
.add:   test    ah, 0xF0
        jnz     .none
        shl     ax, 1
        shl     ax, 1
        shl     ax, 1
        shl     ax, 1
        or      al, cl
        inc     si
        inc     ch
        jmp     .digit
.end:   cmp     ch, 1                   ; carry if no digit
        ret
.none:  stc
        ret

; For DEVICEHIGH and MODULE= ([i_hi] = 1): upper memory linked in and taken
; only from it, if there is any. i_low: as before. Both keep all but BX.
i_high: cmp     byte [i_hi], 0
        je      .ret
        push    ax
        mov     ax, 0x5803
        mov     bx, 1
        int     0x21
        jc      .out
        mov     ax, 0x5801
        mov     bx, 0x40
        int     0x21
.out:   pop     ax
.ret:   ret
i_low:  pushf
        push    ax
        mov     ax, 0x5801
        xor     bx, bx
        int     0x21
        mov     ax, 0x5803
        int     0x21
        pop     ax
        popf
        ret

; BX paragraphs, in upper memory if [i_hi] and they fit there: AX = segment,
; or carry
i_alloc:
        push    bx
        call    i_high
        pop     bx
        push    bx
        mov     ah, 0x48
        int     0x21
        call    i_low
        pop     bx
        jnc     .ret
        mov     ah, 0x48
        int     0x21
.ret:   ret

i_doswords:
        db      'UMB', 0, 1
        db      'NOUMB', 0, 0
        db      'HIGH', 0, 3
        db      'LOW', 0, 2
        db      0

; ------------------------------------------------------------------------
i_words:
        db      'DEVICE', 0
        dw      i_dodevice
        db      'DEVICEHIGH', 0
        dw      i_dodevhigh
        db      'INSTALL', 0
        dw      i_doinstall
        db      'MODULE', 0
        dw      i_domodule
        db      'SHELL', 0
        dw      i_doshell
        db      'FILES', 0
        dw      i_dofiles
        db      'BUFFERS', 0
        dw      i_dobuffers
        db      'LASTDRIVE', 0
        dw      i_dolastdrive
        db      'BREAK', 0
        dw      i_dobreak
        db      'COUNTRY', 0
        dw      i_dolater
        db      'DRIVPARM', 0
        dw      i_dolater
        db      'REM', 0
        dw      i_ignore
        db      'COMMENT', 0
        dw      i_ignore
        db      'DOS', 0
        dw      i_dodos
        db      'UMB', 0
        dw      i_doumb
        db      'FCBS', 0
        dw      i_ignore
        db      'STACKS', 0
        dw      i_ignore
        db      'SWITCHES', 0
        dw      i_ignore
        db      'MULTITRACK', 0
        dw      i_ignore
        db      0

i_mline:        db 'CONFIG.SYS line $'
i_mcolon:       db ': $'
i_mcrlf:        db 13, 10, '$'
i_munknown:     db 'unknown command$'
i_mvalue:       db 'bad value$'
i_mlater:       db 'not supported yet$'
i_mmissing:     db 'bad or missing file$'
i_mnotkmd:      db 'not a kernel module$'
i_mrefused:     db 'the module refused$'
i_mmemory:      db 'not enough memory$'
i_mnoram:       db 'no memory there$'
i_mletters:     db 'no drive letter left$'
i_msectors:     db 'only sectors of 512 bytes are supported$'
i_cfgname:      db 'CONFIG.SYS', 0
i_hasshell:     db 0
i_files:        db NFILES
i_buffers:      db NBUFS
i_bufhma:       db 0                    ; BUFFERS=n,,HMA
i_lastdrive:    db NDRIVES
i_stail:        db 2, '/P', 13
                times 128 db 0
i_shell:        db 'A:\COMMAND.COM', 0
                times 114 db 0
i_parm:         dw 0, i_tail, 0, PSP.fcb1, 0, PSP.fcb2, 0
