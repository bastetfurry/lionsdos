; SPDX-License-Identifier: GPL-3.0-only
; Drives that a program serves: the network redirector, INT 2Fh AH=11h.
;
; A drive whose CDS has bit 15 of its flags belongs to a redirector: MSCDEX's
; CD-ROM drives, a network's, later our own modules'. canon builds names on
; it from the CDS's own root ("\\D.\A.\DIR\FILE" for MSCDEX), and the calls
; go to INT 2Fh AX=11xxh as in MS-DOS 4 to 6, with the swappable data area
; where they have it (data.asm): the names in pathbuf and pathbuf2, the
; search in sdb and dentry, srchattr, netmode, cur_sft, cur_cds, wfp_start,
; netact. A file open on such a drive has bit 15 of SFT.info, and its SFT
; entry is the redirector's to fill in.

; ZF if SFT SI is a redirector's file: bit 15 of its info without bit 7, a
; device's (for which bit 15 comes from its attributes, 80D3h for CON).
; Keeps all but the flags.
isnet:  push    ax
        mov     ax, [si + SFT.info]
        and     ax, 0x8080
        cmp     ax, 0x8000
        pop     ax
        ret

; INT 2Fh AX as MS-DOS calls a redirector: SS = DS = DOS's data, the word
; [netword] on top of the stack. AX, BX, CX, DX and the carry as it
; answers; keeps SI, DI, BP, DS and ES.
netcall:
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    word [netword]
        int     0x2F
        pop     bp                      ; the word (POP keeps the flags)
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        jnc     .ret
        mov     byte [netfail], 1       ; MOV keeps the carry
.ret:   ret

; The same with the name in pathbuf, as canon made it: AX = function. As
; MS-DOS, a copy of the drive's CDS goes with it, the attributes the call
; looks for (a search: its own): those of a delete or create 06h, of others
; 16h; the last part of the name as in an FCB (MSCDEX's 112Eh reads it
; there); no second name but a rename's. Keeps CX too.
netname:
        push    si
        push    di
        push    cx
        push    es
        cmp     al, 0x1B
        je      .attr
        mov     byte [srchattr], 0x16
        cmp     al, 0x13
        je      .six
        cmp     al, 0x17
        jne     .name
.six:   mov     byte [srchattr], 0x06
.name:  push    ax
        call    lastpart
        pop     ax
        cmp     al, 0x11
        je      .attr
        mov     byte [pathbuf2], 0
.attr:  mov     word [wfp_start], pathbuf
        push    ds
        pop     es
        mov     si, [cur_cds]
        mov     di, cdscopy
        mov     cx, CDS_size / 2
        rep     movsw
        pop     es
        pop     cx
        pop     di
        pop     si
        jmp     netcall

; name11 = the last part of the name in pathbuf, as in an FCB. Destroys AX,
; CX, SI, DI, ES.
lastpart:
        mov     si, pathbuf
.last:  mov     di, si
.scan:  lodsb
        cmp     al, '\'
        je      .last
        or      al, al
        jnz     .scan
        mov     si, di
        jmp     part11

; A call on the name that only works or not: AX = function. Ends the call.
netsimple:
        call    netname
        jc      .fail
        jmp     ok
.fail:  jmp     fail

; Open or create the name in a new SFT entry: AX = function (1116h, 1117h,
; 112Eh), BL = open mode, [netword] = the mode or the attributes. Returns SI
; = entry, AL = its number, CX as the redirector says (112Eh: what it did);
; carry and AX on failure.
netopen:
        push    ax
        call    newsft
        pop     dx
        jc      .ret
        push    ax
        mov     word [si + SFT.refs], 0xFFFF    ; busy meanwhile, as MS-DOS
        xor     bh, bh
        mov     [si + SFT.mode], bx
        mov     [netmode], bl
        mov     [cur_sft], si
        mov     [cur_sft + 2], ds
        push    ds
        pop     es
        mov     di, si
        mov     ax, dx
        call    netname
        pop     dx                      ; DL = the entry's number
        jc      .free
        mov     word [si + SFT.refs], 1
        mov     ax, [cur_psp]
        mov     [si + SFT.psp], ax
        mov     al, dl
        clc
.ret:   ret
.free:  mov     word [si + SFT.refs], 0 ; MOV keeps the carry
        ret

; SFT AL is open: the caller's free handle for it (there is one), ends the call
givehandle:
        push    ax
        call    newhandle
        pop     ax
        mov     [es:di], al
        mov     ax, bx
        jmp     ok_ax

; Close SFT SI once (closesft). MS-DOS 4 leaves it all to the redirector,
; counting down the users too (INT 2Fh AX=1208h); one that does not, as the
; book Undocumented DOS has it, has it done here. Carry and AX as it says.
netclose:
        push    bx
        push    di
        push    es
        mov     bx, [si + SFT.refs]
        push    ds
        pop     es
        mov     di, si
        mov     ax, 0x1106
        call    netcall
        pushf
        cmp     [si + SFT.refs], bx
        jne     .counted
        dec     word [si + SFT.refs]
.counted:
        cmp     word [si + SFT.refs], 0xFFFF    ; left busy: free now
        jne     .out
        mov     word [si + SFT.refs], 0
.out:   popf
        pop     es
        pop     di
        pop     bx
        ret

; Read (AX = 1108h) or write (1109h) CX bytes of SFT SI at ES:DI: the
; redirector takes them from the DTA, which points there meanwhile, and the
; position from file_pos (SDA+2AEh, MS-DOS's SETUP sets it; MSCDEX reads it
; there). Returns CX = bytes done, or carry and AX.
netread:
        jcxz    netio.ret               ; nothing to read: not asked, as MS-DOS
        mov     ax, 0x1108
netio:  push    word [dta]
        push    word [dta + 2]
        push    ax
        mov     ax, di                  ; the offset small, as for our own
        and     di, 15
        push    cx
        mov     cl, 4
        shr     ax, cl
        pop     cx
        mov     [dta], di
        mov     di, es
        add     ax, di
        mov     [dta + 2], ax
        mov     ax, [si + SFT.pos]
        mov     [file_pos], ax
        mov     ax, [si + SFT.pos + 2]
        mov     [file_pos + 2], ax
        pop     ax
        push    ds
        pop     es
        mov     di, si
        call    netcall
        pop     word [dta + 2]
        pop     word [dta]
.ret:   ret
netwrite:
        mov     ax, 0x1109
        jmp     netio

; Commit SFT SI (updatesft): carry and AX if the redirector fails
netcommit:
        push    di
        push    es
        push    ds
        pop     es
        mov     di, si
        mov     ax, 0x1107
        call    netcall
        pop     es
        pop     di
        ret

; AH=42h AL=2 on SFT SI: DI:DX from the end. Ends the call.
netseek:
        mov     cx, di
        push    ds
        pop     es
        mov     di, si
        mov     ax, 0x1121
        call    netcall
        jc      .fail
        mov     [si + SFT.pos], ax      ; the new position, as MS-DOS
        mov     [si + SFT.pos + 2], dx
        mov     [bp + R.dx], dx
        jmp     ok_ax
.fail:  jmp     fail

; AH=5Ch on SFT SI: AL = 0 lock, 1 unlock; CX:DX from, [lockrange + 4]
; how much. Ends the call.
netlock:
        add     al, 0x0A
        mov     ah, 0x11
        mov     bx, [lockrange + 4]
        mov     [netword], bx
        mov     bx, [bp + R.bx]
        push    si
        mov     di, si
        mov     si, [lockrange + 6]
        push    ds
        pop     es
        call    netcall
        pop     si
        jc      .fail
        jmp     ok
.fail:  jmp     fail

; AH=4Eh after canon: attributes CL. The search goes on in sdb and dentry,
; the DTA points there meanwhile, as MS-DOS; then both to the DTA.
netfirst:
        mov     [srchattr], cl
        mov     ax, 0x111B
        mov     bx, netname
netfind:
        push    word [dta]
        push    word [dta + 2]
        mov     word [dta], sdb
        mov     [dta + 2], ds
        call    bx
        pop     word [dta + 2]
        pop     word [dta]
        jc      .fail
        les     di, [dta]
        push    di
        mov     si, sdb
        mov     cx, 21
        rep     movsb
        pop     di
        jmp     found.entry             ; the rest as for our own
.fail:  jmp     fail

; AH=4Fh, DTA ES:DI of a redirector's search: its first part back to sdb
netnext:
        push    ds
        mov     si, di
        push    es
        pop     ds
        push    ss
        pop     es
        mov     di, sdb
        mov     cx, 21
        rep     movsb
        pop     ds
        mov     ax, 0x111C
        mov     bx, netcall
        jmp     netfind

; AH=43h after lookup: AL = 0 get, 1 set the attributes to CX. Ends the call.
netattrib:
        mov     [netword], cx
        or      al, al
        mov     ax, 0x110E
        jnz     netsimple
        mov     al, 0x0F
        call    netname
        jc      .fail
        mov     [bp + R.cx], ax
        jmp     ok_ax
.fail:  jmp     fail

; AH=56h after the first lookup: the new name, at the caller's ES:DI, to
; pathbuf2; the same drive or no rename. Ends the call.
netrename:
        mov     al, [cdsdrv]
        push    ax
        mov     es, [bp + R.es]
        mov     si, [bp + R.di]
        call    canon
        pop     bx
        jc      .fail
        mov     ax, E_DEVICE
        cmp     byte [netdrv], 0
        je      .fail
        cmp     bl, [cdsdrv]
        jne     .fail
        push    ds
        pop     es
        mov     si, pathbuf
        mov     di, pathbuf2
        mov     cx, PATHMAX / 2
        rep     movsw
        mov     es, [bp + R.ds]         ; the old one again
        mov     si, [bp + R.dx]
        call    canon
        jc      .fail
        mov     word [wfp_start + 2], pathbuf2
        mov     ax, 0x1111
        jmp     netsimple
.fail:  jmp     fail

; AH=36h, 1Bh and 1Ch on drive AH (logdrv): AL = sectors per cluster, AH =
; FAT ID byte, BX = clusters, CX = bytes per sector, DX = free ones
netspace:
        mov     al, ah
        call    cdsptr
        push    ds
        pop     es
        mov     di, bx
        mov     ax, 0x110C
        jmp     netcall

; A redirector's error AX (a network one: 32h to 48h, 58h) as the call
; returns it: as in MS-DOS, the last of the codes the call may return, the
; one of netmap. Others stay. Keeps all but AX.
neterr: cmp     byte [netfail], 0
        je      .ret
        push    bx
        push    cx
        mov     ah, [entry_ax + 1]
        mov     bx, errmap
.call:  mov     cx, [cs:bx]             ; CL = the call, CH = how many codes
        inc     bx
        inc     bx
        cmp     cl, 0xFF
        je      .keep
        cmp     cl, ah
        je      .code
        mov     cl, ch
        xor     ch, ch
        add     bx, cx
        jmp     .call
.code:  cmp     al, [cs:bx]
        je      .keep
        inc     bx
        dec     ch
        jnz     .code
        mov     al, [cs:bx - 1]         ; none of them: the last
.keep:  xor     ah, ah
        pop     cx
        pop     bx
.ret:   ret
; MS-DOS's I21_MAP_E_TAB for the calls that reach a redirector: the call,
; how many codes, the codes it may return
errmap: db      0x39, 3, E_NOPATH, E_NOFILE, E_ACCESS
        db      0x3A, 4, E_CURDIR, E_NOPATH, E_NOFILE, E_ACCESS
        db      0x3B, 2, E_NOFILE, E_NOPATH
        db      0x3C, 4, E_NOPATH, E_NOFILE, E_HANDLES, E_ACCESS
        db      0x3D, 6, E_NOPATH, E_NOFILE, E_MODE, E_HANDLES, 0x1A, E_ACCESS
        db      0x3E, 1, E_HANDLE
        db      0x3F, 2, E_HANDLE, E_ACCESS
        db      0x40, 2, E_HANDLE, E_ACCESS
        db      0x41, 3, E_NOPATH, E_NOFILE, E_ACCESS
        db      0x42, 2, E_HANDLE, E_FUNC
        db      0x43, 4, E_NOPATH, E_NOFILE, E_FUNC, E_ACCESS
        db      0x44, 5, E_DRIVE, 0x0D, E_FUNC, E_HANDLE, E_ACCESS
        db      0x47, 2, 0x1A, E_DRIVE
        db      0x4B, 8, E_NOPATH, E_FUNC, E_NOFILE, E_HANDLES, E_FORMAT, 0x0A
        db               E_MEMORY, E_ACCESS
        db      0x4E, 3, E_NOPATH, E_NOFILE, E_NOMORE
        db      0x4F, 1, E_NOMORE
        db      0x56, 5, E_DEVICE, E_NOPATH, E_NOFILE, E_CURDIR, E_ACCESS
        db      0x57, 4, E_HANDLE, E_MEMORY, 0x0D, E_FUNC
        db      0x5A, 4, E_NOPATH, E_NOFILE, E_HANDLES, E_ACCESS
        db      0x5B, 5, E_EXISTS, E_NOPATH, E_NOFILE, E_HANDLES, E_ACCESS
        db      0x5C, 4, E_HANDLE, E_FUNC, 0x24, E_LOCK
        db      0x68, 1, E_HANDLE
        db      0x6C, 10, E_NOPATH, E_NOFILE, E_MODE, E_HANDLES, E_EXISTS
        db                E_MEMORY, 0x1A, 0x0D, E_FUNC, E_ACCESS
        db      0xFF, 0

; AH=11h on a redirector's drive, FCB at [fcbp] (fcb_get): its name as a
; path ("X:NAME.EXT", the label in the root) for canon, then the search as
; for AH=4Eh. As MS-DOS, the search goes on from the FCB: bytes 1 to 20 of
; sdb there, its first one (the drive, bit 7 set) at F_DRIVE.
netfcbfirst:
        mov     bx, FCB.name
        call    fcb_name
        les     di, [fcbp]
        mov     al, [es:di]
        dec     al
        jns     .drive
        mov     al, [curdrive]
.drive: add     al, 'A'
        push    ds
        pop     es
        mov     di, exbuf
        mov     ah, ':'
        stosw
        cmp     byte [fcbattr], 8
        jne     .name
        mov     al, '\'
        stosb
.name:  mov     si, name11
        mov     cx, 8
        call    .part
        mov     al, '.'
        stosb
        mov     cx, 3
        call    .part
        xor     al, al
        stosb
        mov     si, exbuf
        call    canon
        jc      netfcbfind.fail
        mov     al, [fcbattr]
        mov     [srchattr], al
        mov     ax, 0x111B
        mov     bx, netname
        jmp     short netfcbfind
.part:  rep     movsb                   ; without the blanks behind
.trim:  cmp     byte [di - 1], ' '
        jne     .ret
        dec     di
        jmp     .trim
.ret:   ret

; AH=12h, FCB ES:DI of a redirector's search
netfcbnext:
        mov     al, [es:di + F_DRIVE]
        mov     [sdb], al
        push    ds
        lea     si, [di + 1]
        push    es
        pop     ds
        push    ss
        pop     es
        mov     di, sdb + 1
        mov     cx, 20
        rep     movsb
        pop     ds
        mov     ax, 0x111C
        mov     bx, netcall

; BX = netname or netcall, AX = function: the search, then on to the FCB
; and the entry to the DTA, behind the drive byte the program gave
netfcbfind:
        push    word [dta]
        push    word [dta + 2]
        mov     word [dta], sdb
        mov     [dta + 2], ds
        call    bx
        pop     word [dta + 2]
        pop     word [dta]
        jc      .fail
        les     di, [fcbp]
        mov     bl, [es:di]
        or      bl, bl
        jnz     .given
        mov     bl, [curdrive]
        inc     bx
.given: inc     di
        mov     si, sdb + 1
        mov     cx, 20
        rep     movsb
        mov     al, [sdb]
        stosb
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
.plain: mov     al, bl
        stosb
        mov     si, dentry
        mov     cx, 16
        rep     movsw
        jmp     fcb_ok
.fail:  jmp     fcb_fail
