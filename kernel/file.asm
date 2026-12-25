; SPDX-License-Identifier: GPL-3.0-only
; Handles, files and directory searches.

; Free entry in the program's handle table: BX = handle, ES:DI = its byte
newhandle:
        mov     es, [cur_psp]
        mov     cx, [es:PSP.jftsize]
        les     di, [es:PSP.jftptr]
        xor     bx, bx
.next:  cmp     byte [es:di], 0xFF
        je      .ok
        inc     di
        inc     bx
        loop    .next
.none:  mov     ax, E_HANDLES
        stc
        ret
.ok:    clc
        ret

; Free SFT entry: SI = entry, AL = its number
newsft: xor     al, al
.next:  call    sftptr
        cmp     word [si + SFT.refs], 0
        je      newhandle.ok
        inc     ax
        cmp     al, [nfiles]
        jb      .next
        jmp     newhandle.none

; Open the path at ES:SI with mode BL for reading into a new SFT entry.
; Returns SI = entry, AL = number; carry and AX on failure.
openpath:
        push    bx
        call    lookup
        pop     bx
        jnc     .local
        cmp     ax, E_NET
        stc
        jne     .ret
        xor     bh, bh                  ; a redirector's
        mov     [netword], bx
        mov     ax, 0x1116
        jmp     netopen
.local: cmp     byte [isroot], 0
        jne     .denied
        cmp     word [found_dev], 0
        jne     .new
        test    byte [dentry + 11], 0x18
        jnz     .denied
        test    byte [dentry + 11], 1   ; read-only files: reading only
        jz      .new
        mov     al, bl
        and     al, 7
        jnz     .denied
.new:   jmp     short mksft
.denied:
        mov     ax, E_ACCESS
        stc
.ret:   ret

; New SFT entry with mode BL for dentry, or for the device [found_dev], DX
mksft:  push    dx
        call    newsft
        pop     dx
        jc      .ret
        push    ax
        call    fillsft
        test    byte [si + SFT.info], 0x80
        jnz     .dev
        call    share_open              ; a file: may it be opened?
        jc      .no
        mov     ax, 3                   ; SHARE: as the file's other entries
        call    share_update
.dev:   mov     al, 13
        call    devnotify
        pop     ax
        clc
.ret:   ret
.no:    mov     word [si + SFT.refs], 0
        pop     bx
        ret

; Fill SFT SI as mksft says
fillsft:
        push    ds
        pop     es
        lea     di, [si + 2]
        xor     ax, ax
        mov     cx, (SFT_size - 2) / 2
        rep     stosw
        stosb
        mov     word [si + SFT.refs], 1
        mov     [si + SFT.mode], bl
        mov     ax, [cur_psp]
        mov     [si + SFT.psp], ax
        push    si
        lea     di, [si + SFT.name]
        mov     si, name11
        mov     cx, 11
        rep     movsb
        pop     si
        cmp     word [found_dev], 0
        je      .file
        mov     bx, [found_ofs]
        mov     [si + SFT.dev], bx
        mov     [si + SFT.dev + 2], dx
        mov     es, dx
        mov     ax, [es:bx + 4]
        and     al, 0x1F                ; in, out, nul, clock, fast
        or      al, 0xC0                ; a device, not at its end
        mov     [si + SFT.info], ax
        ret
.file:  mov     al, [dentry + 11]
        mov     [si + SFT.attr], al
        mov     bx, [dpb]
        mov     [si + SFT.dev], bx
        mov     [si + SFT.dev + 2], ds
        mov     al, [bx + DPB.drive]
        mov     ah, 0
        or      al, 0x40                ; not written to
        mov     [si + SFT.info], ax
        mov     ax, [dentry + 26]
        mov     [si + SFT.start], ax
        mov     [si + SFT.absclus], ax
        mov     ax, [dentry + 22]
        mov     [si + SFT.time], ax
        mov     ax, [dentry + 24]
        mov     [si + SFT.date], ax
        mov     ax, [dentry + 28]
        mov     [si + SFT.size], ax
        mov     ax, [dentry + 30]
        mov     [si + SFT.size + 2], ax
        mov     ax, [dentsec]
        mov     [si + SFT.dirsec], ax
        mov     ax, [dentsec + 2]
        mov     [si + SFT.dirsec + 2], ax
        mov     al, [dentidx]
        mov     [si + SFT.diridx], al
        ret

; Tell the device of SFT SI, if it wants to know, that it has been opened
; (AL = 13) or closed (14). Keeps all but AL.
devnotify:
        test    byte [si + SFT.info], 0x80
        jz      .ret
        test    byte [si + SFT.info + 1], 8
        jz      .ret
        push    dx
        push    si
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        push    ax
        call    chardev
        pop     ax
        pop     si
        pop     dx
.ret:   ret

; ---- file sharing: SHARE's routines, see share_hooks in data.asm ----------

; SHARE's routine at DX for SFT SI: ES:DI = the entry. AX and CX as the
; routine wants them. Keeps all but AX and the flags: SHARE's routines
; keep only SS and SP (MS-DOS reads its data through SS after them).
sharesft:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    ds
        pop     es
        mov     di, si
        mov     bx, dx
        call    far [bx]
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        ret

; May SFT SI, filled in for a file, be opened? Tried [retries] times, then
; as in MS-DOS INT 24h is asked: for a handle only in compatibility mode,
; else (share_ask) always. Carry and AX = E_ACCESS if not.
share_ask:
        mov     ah, 0
        jmp     short share_open.go
share_open:
        mov     ah, 0x70
.go:    mov     [cur_sft], si
        mov     [cur_sft + 2], ds
        push    bx
        push    ax
.again: mov     bx, [retries]
.try:   mov     dx, SH_OPEN
        call    sharesft
        jnc     .ret
        call    share_wait
        dec     bx
        jnz     .try
        mov     bx, sp
        mov     ah, [ss:bx + 1]
        mov     al, E_ACCESS
        test    [si + SFT.mode], ah
        jnz     .no
        mov     ax, 0x1C0D              ; sharing violation (20h), and
        call    crit_ah                 ; may retry or fail
        jz      .again
.no:    mov     byte [sharerr], E_SHARE
        mov     ax, E_ACCESS
        stc
.ret:   pop     bx
        pop     bx
        ret

; SFT SI has been closed (once): SHARE may forget it
share_close:
        test    word [si + SFT.info], 0x8080
        jnz     share_check.ret         ; not for devices, remote files
        mov     dx, SH_CLOSE
        jmp     short sharesft

; SFT SI has changed for the other entries of the file, AX = how (0 time
; and date, 1 size and start)
share_update:
        test    word [si + SFT.info], 0x8080
        jnz     share_check.ret
        mov     dx, SH_UPDATE
        jmp     short sharesft

; May CX bytes from the position of SFT SI be read (AH = 1Eh) or written
; (1Fh)? Nobody else's lock in the way: tried as share_open. Carry and AX =
; E_ACCESS if not, after INT 24h for files in compatibility mode.
share_check:
        push    ax
        push    bx
        mov     ax, [si + SFT.pos]
        mov     [file_pos], ax
        mov     ax, [si + SFT.pos + 2]
        mov     [file_pos + 2], ax
.again: mov     bx, [retries]
.try:   mov     dx, SH_CHECK
        call    sharesft
        jnc     .ok
        call    share_wait
        dec     bx
        jnz     .try
        mov     ax, E_ACCESS
        test    byte [si + SFT.mode], 0x70
        jnz     .no                     ; only compatibility mode asks
        mov     bx, sp
        mov     ah, [ss:bx + 3]         ; 1Eh or 1Fh
        mov     al, 0x0E                ; lock violation (21h)
        call    crit_ah
        jz      .again
        mov     ax, E_ACCESS
.no:    mov     byte [sharerr], E_LOCK
        pop     bx
        add     sp, 2
        stc
        ret
.ok:    pop     bx
        pop     ax
.ret:   ret

; Before trying again, as in MS-DOS: [retries + 2] times 65536 loops
share_wait:
        push    cx
        mov     cx, [retries + 2]
        jcxz    .ret
.wait:  push    cx
        xor     cx, cx
.loop:  loop    .loop
        pop     cx
        loop    .wait
.ret:   pop     cx
        ret

; May the file of dentry be opened with mode BL (to change or delete it)?
; Asked with fcbsft, which FCB calls only use for one call. Carry and AX
; if not.
share_probe:
        mov     si, fcbsft
        call    fillsft
        call    share_ask
        jc      .ret
        mov     word [si + SFT.refs], 0
        call    share_close
        mov     word [si + SFT.shareofs], 0     ; nothing for SHARE to know
        clc
.ret:   ret

fn_lock:                                ; 5C: BX, AL = 0 lock, 1 unlock
        cmp     al, 1
        ja      .func
        call    getsft                  ; CX:DX from, SI:DI how much
        jc      .fail
        mov     [lockrange], dx
        mov     [lockrange + 2], cx
        mov     [lockrange + 4], di
        mov     di, [bp + R.si]
        mov     [lockrange + 6], di
        call    isnet
        jne     .local
        mov     al, [bp + R.ax]
        jmp     netlock
.local: push    ds
        pop     es
        mov     di, si
        mov     si, SH_LOCK             ; ES:DI = SFT, DS:DX = the range
        mov     dx, lockrange
        mov     cx, 1
        cmp     byte [bp + R.ax], 0
        je      .call
        mov     si, SH_UNLOCK
.call:  push    bp
        push    ds
        call    far [si]
        pop     ds
        pop     bp
        jc      .fail
        xor     ax, ax
        jmp     ok_ax
.func:  mov     ax, E_FUNC
.fail:  jmp     fail

fn_open:                                ; 3D
        mov     bl, al
        and     al, 7
        cmp     al, 2
        ja      .mode
        mov     si, dx
        push    bx
        push    es
        push    si
        call    newhandle               ; before anything is opened
        pop     si
        pop     es
        pop     bx
        jc      .fail
        call    openpath
        jc      .fail
        push    ax
        call    newhandle
        pop     ax
        mov     [es:di], al
        mov     ax, bx
        jmp     ok_ax
.mode:  mov     ax, E_MODE
.fail:  jmp     fail

fn_close:                               ; 3E
        call    closehandle
        jc      fn_open.fail
        jmp     ok
closehandle:                            ; BX
        call    getsft
        jc      closesft.ret
        mov     es, [cur_psp]
        les     di, [es:PSP.jftptr]
        mov     byte [es:di + bx], 0xFF
closesft:
        call    isnet
        jne     .local
        jmp     netclose
.local: call    updatesft
        pushf
        push    ax
        mov     al, 14
        call    devnotify
        dec     word [si + SFT.refs]
        call    share_close
        pop     ax
        popf
.ret:   ret

fn_read:                                ; 3F
        call    getsft
        jc      .fail
        mov     al, [si + SFT.mode]
        and     al, 7
        cmp     al, 1                   ; opened for writing only
        mov     ax, E_ACCESS
        je      .fail
        mov     di, dx
        call    file_read
        jc      .fail
        mov     ax, cx
        jmp     ok_ax
.fail:  jmp     fail

fn_write:                               ; 40
        call    getsft
        jc      .fail
        test    byte [si + SFT.mode], 7
        mov     ax, E_ACCESS
        jz      .fail
        mov     di, dx
        call    file_write
        jc      .fail
        mov     ax, 1                   ; size and clusters, for SHARE
        call    share_update
        mov     ax, cx
        jmp     ok_ax
.fail:  jmp     fail

file_write:
        call    isnet
        je      netwrite
        test    byte [si + SFT.info], 0x80
        jz      .file
        jmp     device_write
.file:  jmp     filewrite

; Read CX bytes of SFT SI to ES:DI. Returns CX = bytes read, or carry and AX.
file_read:
        call    isnet
        je      netread
        test    byte [si + SFT.info], 0x80
        jz      .file
        jmp     device_read
.file:  mov     ax, [si + SFT.dev]
        mov     [dpb], ax
        call    checkdpb                ; its disk still in?
        jc      .fail
        mov     ah, 0x1E                ; nobody else's lock there?
        call    share_check
        jc      .fail
        mov     word [io_done], 0
        mov     ax, [si + SFT.size]     ; no further than the end
        mov     dx, [si + SFT.size + 2]
        sub     ax, [si + SFT.pos]
        sbb     dx, [si + SFT.pos + 2]
        jb      .none
        jnz     .enough
        cmp     cx, ax
        jbe     .enough
        mov     cx, ax
.enough:
        mov     [io_left], cx
        or      cx, cx
        jz      .none
.loop:  mov     ax, di                  ; keep the offset small
        mov     cl, 4
        shr     ax, cl
        mov     bx, es
        add     ax, bx
        mov     es, ax
        and     di, 15
        call    locate                  ; BX = cluster, AX = sector within it
        jc      .fail
        mov     cx, [si + SFT.pos]
        and     cx, 511
        jnz     .partial
        cmp     word [io_left], 512
        jae     .direct
.partial:
        push    es
        push    cx
        push    ax
        mov     ax, bx
        call    clus2sec
        pop     bx
        add     ax, bx
        adc     dx, 0
        call    getbuf
        mov     ax, es
        pop     bx                      ; offset within the sector
        pop     es
        jc      .readfail
        mov     cx, 512
        sub     cx, bx
        cmp     cx, [io_left]
        jbe     .copy
        mov     cx, [io_left]
.copy:  push    si
        push    cx
        push    ds
        mov     ds, ax
        mov     si, bx
        shr     cx, 1
        rep     movsw
        adc     cx, cx
        rep     movsb
        pop     ds
        pop     cx
        pop     si
        jmp     short .advance

.direct:                                ; whole sectors go straight to memory
        push    ax
        push    bx
        mov     dx, [io_left]
        mov     cl, 9
        shr     dx, cl                  ; DX = sectors wanted
        push    bx
        mov     bx, [dpb]
        mov     cl, [bx + DPB.spcmask]
        pop     bx
        xor     ch, ch
        inc     cx
        sub     cx, ax                  ; CX = sectors left in this cluster
.grow:  cmp     cx, dx
        jae     .enoughsec
        mov     ax, bx                  ; does the next cluster follow on?
        call    getfat
        jc      .growfail
        inc     bx
        cmp     ax, bx
        jne     .run
        push    bx
        mov     bx, [dpb]
        mov     al, [bx + DPB.spcmask]
        pop     bx
        xor     ah, ah
        inc     ax
        add     cx, ax
        jmp     .grow
.enoughsec:
        mov     cx, dx
.run:   pop     ax
        pop     bx
        push    cx
        push    bx
        call    clus2sec
        pop     bx
        pop     cx
        add     ax, bx
        adc     dx, 0
        push    ax
        call    flushall                ; the disk must be up to date
        pop     bx
        jc      .fail
        mov     ax, bx
        call    diskread
        jc      .fail
        mov     ax, cx
        mov     cl, 9
        shl     ax, cl
        mov     cx, ax
        ; DI + CX may pass 64 KB, so move the segment
        push    cx
        mov     cl, 4
        shr     ax, cl
        mov     bx, es
        add     ax, bx
        mov     es, ax
        pop     cx

.advance:
        add     [io_done], cx
        add     [si + SFT.pos], cx
        adc     word [si + SFT.pos + 2], 0
        sub     [io_left], cx
        jnz     .loop
.none:  mov     cx, [io_done]
        clc
        ret
.growfail:
        pop     bx
        pop     bx
        jmp     short .fail
.readfail:
        mov     ax, E_FAIL24
.fail:  xor     cx, cx
        stc
        ret

; Cluster that holds the position of SFT SI: BX = cluster, AX = sector
; within it. Starts at the last cluster used if that is not past it.
locate: push    cx
        push    dx
        mov     bx, [dpb]
        mov     ax, [si + SFT.pos]
        mov     dx, [si + SFT.pos + 2]
        mov     cx, 9
.sec:   shr     dx, 1
        rcr     ax, 1
        loop    .sec
        push    ax
        mov     cl, [bx + DPB.shift]
        jcxz    .rel
.clus:  shr     dx, 1
        rcr     ax, 1
        loop    .clus
.rel:   mov     cx, ax                  ; CX = cluster within the file
        or      dx, dx                  ; past cluster 65535 is past any disk
        jz      .near
        mov     ax, E_FULL
        stc
        jmp     short .fail
.near:  mov     ax, [si + SFT.start]
        or      ax, ax
        jnz     .started
        cmp     byte [extend], 0        ; an empty file has no clusters
        je      .broken
        call    newcluster
        jc      .fail
        mov     [si + SFT.start], ax
        mov     [si + SFT.absclus], ax
        mov     word [si + SFT.relclus], 0
.started:
        mov     ax, [si + SFT.absclus]
        sub     cx, [si + SFT.relclus]
        jae     .forward
        add     cx, [si + SFT.relclus]
        mov     ax, [si + SFT.start]
        mov     word [si + SFT.relclus], 0
.forward:
        jcxz    .here
.walk:  push    ax
        call    nextclus
        jc      .walkfail
        cmp     ax, 0xFFF8
        jb      .step
        cmp     byte [extend], 0
        je      .walkend
        pop     ax
        push    ax
        call    newcluster
        jc      .walkfail
.step:  inc     sp
        inc     sp
        inc     word [si + SFT.relclus]
        mov     [si + SFT.absclus], ax
        loop    .walk
.here:  mov     [si + SFT.absclus], ax
        mov     cx, ax
        pop     ax
        and     al, [bx + DPB.spcmask]
        xor     ah, ah
        mov     bx, cx
        clc
        jmp     short .out
.walkfail:
        pop     cx
        stc
        jmp     short .fail
.walkend:
        pop     cx
.broken:
        mov     ax, E_ACCESS
        stc
.fail:  pop     cx
.out:   pop     dx
        pop     cx
        ret

fn_seek:                                ; 42
        mov     cl, al                  ; CX:DX = offset
        mov     di, [bp + R.cx]
        call    getsft
        jc      .fail
        cmp     cl, 2
        ja      .mode
        jb      .start
        call    isnet
        jne     .end
        jmp     netseek                 ; the redirector knows the end
.start: xor     ax, ax
        xor     bx, bx
        or      cl, cl
        jz      .add
        mov     ax, [si + SFT.pos]
        mov     bx, [si + SFT.pos + 2]
        jmp     short .add
.end:   mov     ax, [si + SFT.size]
        mov     bx, [si + SFT.size + 2]
.add:   add     ax, dx
        adc     bx, di
        test    byte [si + SFT.info], 0x80
        jz      .set
        xor     ax, ax                  ; devices have no position
        xor     bx, bx
.set:   mov     [si + SFT.pos], ax
        mov     [si + SFT.pos + 2], bx
        mov     [bp + R.dx], bx
        jmp     ok_ax
.mode:  mov     ax, E_FUNC
.fail:  jmp     fail

fn_attr:                                ; 43
        cmp     al, 1
        ja      .func
        mov     si, dx
        push    ax
        call    lookup
        pop     bx
        jnc     .local
        cmp     ax, E_NET
        jne     .none
        mov     al, bl
        mov     cx, [bp + R.cx]
        jmp     netattrib
.none:  cmp     ax, E_NOFILE            ; a name no file can have, or with
        jne     .fail                   ; wildcards: as MS-DOS
        cmp     byte [canbenew], 0
        jne     .fail
        inc     ax                      ; E_NOPATH
        jmp     short .fail
.local: cmp     word [found_dev], 0
        mov     ax, E_NOFILE
        jne     .fail
        cmp     byte [isroot], 0
        jne     .root
        or      bl, bl
        jz      .get
        mov     bl, 0x10                ; not open elsewhere (SHARE)
        call    share_probe
        jc      .fail
        mov     cx, [bp + R.cx]
        jmp     setattr
.root:  or      bl, bl                  ; the root: a directory, as MS-DOS
        jnz     .fail                   ; says, but not to be changed
        mov     al, 0x10
        jmp     short .attr
.get:   mov     al, [dentry + 11]
.attr:  xor     ah, ah
        mov     [bp + R.cx], ax
        jmp     ok_ax
.func:  mov     ax, E_FUNC
.fail:  jmp     fail

fn_ioctl:                               ; 44
        cmp     al, 8
        jae     .drive
        push    ax
        call    getsft
        pop     cx
        jc      .fail
        cmp     cl, 1
        jb      .get
        je      .set
        cmp     cl, 3
        jbe     .control
        cmp     cl, 6
        je      .instat
        cmp     cl, 7
        je      .outstat
.func:  mov     ax, E_FUNC
.fail:  jmp     fail
.get:   mov     ax, [si + SFT.info]
        test    al, 0x80                ; a file's: only the low byte, as
        jnz     .dev                    ; MS-DOS
        xor     ah, ah
.dev:   mov     [bp + R.dx], ax
        jmp     ok_ax
.set:   or      dh, dh
        mov     ax, E_FUNC
        jnz     .fail
        test    byte [si + SFT.info], 0x80
        jz      .fail
        or      dl, 0x80
        mov     [si + SFT.info], dl
        jmp     ok
.control:                               ; 02, 03: whatever the driver makes of it
        mov     al, 3
        cmp     cl, 2
        je      .ask
        mov     al, 12
.ask:   mov     bx, 0x4000
        mov     cx, [bp + R.cx]
        mov     di, dx
        call    .driver
        jc      .fail
        mov     ax, [conreq + REQ.count]
        jmp     ok_ax
.generic:                               ; 0C, 10: CH = category, CL = function
        push    ax
        call    getsft
        pop     di
        jc      .fail
        mov     bx, 0x0040
        xchg    ax, di
        cmp     al, 0x0C
        mov     al, 19
        je      .query
        mov     bl, 0x80
        mov     al, 25
.query: xchg    cl, ch
        mov     [conreq + 13], cx
        mov     cx, [bp + R.si]
        mov     [conreq + 15], cx
        mov     cx, [bp + R.di]
        mov     [conreq + 17], cx
        mov     [conreq + 19], dx
        mov     [conreq + 21], es
        call    .device
        jc      .fail
        jmp     ok
.device:                                ; DX:SI = device, if it can do BX
        test    byte [si + SFT.info], 0x80
        jz      .cannot
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        push    es
        mov     es, dx
        test    [es:si + 4], bx
        pop     es
        jz      .cannot
        jmp     devsend
.driver:
        mov     [conreq + REQ.buf], di
        mov     [conreq + REQ.buf + 2], es
        mov     [conreq + REQ.count], cx
        call    .device
        ret
.cannot:
        mov     ax, E_FUNC
        stc
        ret
.instat:
        test    byte [si + SFT.info], 0x80
        jz      .infile
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        mov     al, 5
        call    chardev
        test    ah, 2
        mov     al, 0xFF
        jz      .stat
        mov     al, 0
        jmp     short .stat
.infile:
        mov     ax, [si + SFT.pos]
        mov     dx, [si + SFT.pos + 2]
        cmp     dx, [si + SFT.size + 2]
        jne     .cmp
        cmp     ax, [si + SFT.size]
.cmp:   mov     al, 0xFF
        jb      .stat
        mov     al, 0
        jmp     short .stat
.outstat:                               ; a device: its driver knows
        test    byte [si + SFT.info], 0x80
        jz      .ready
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        mov     al, 10
        call    chardev
        test    ah, 2
        mov     al, 0
        jnz     .stat
.ready: mov     al, 0xFF
.stat:  mov     [bp + R.ax], al
        jmp     ok
.retries:                               ; 0B: SHARE tries DX times, CX apart
        mov     [retries], dx
        mov     [retries + 2], cx
        jmp     ok
.drive: cmp     al, 0x0E
        je      .map
        cmp     al, 0x0F
        je      .map
        cmp     al, 0x0C
        je      .generic
        cmp     al, 0x10
        je      .generic
        cmp     al, 10
        je      .remotefile
        cmp     al, 11
        je      .retries
        cmp     al, 9
        ja      .func
        mov     cl, al
        mov     al, bl
        call    drvnum
        cmp     byte [netdrv], 0
        je      .ours
        mov     ax, 0x1000              ; a redirector's: "remote"
        cmp     cl, 9
        je      .remdrv
        mov     ax, E_FUNC              ; (08: MS-DOS 5 does not know either)
        jmp     .fail
.ours:  call    drvexists               ; no disk is needed for this, as in
        jc      .fail                   ; MS-DOS: an empty drive is no error
        cmp     cl, 9
        je      .remote
        xor     ah, ah                  ; 08: is the disk fixed?
        push    ax
        mov     bl, DPB_size
        mul     bl
        add     ax, [dpbs]
        mov     [dpb], ax               ; (for a driver's drive)
        pop     ax
        mov     bl, UNIT_size
        mul     bl
        mov     bx, ax
        xor     ax, ax
        add     bx, [units]
        cmp     byte [bx + UNIT.bios], FOREIGN
        je      .askdisk
        cmp     byte [bx + UNIT.bios], 0x80
        jb      .fixed
        inc     ax
.fixed: jmp     ok_ax
.map:   mov     cl, al                  ; 0E, 0F: which name of a drive is used
        mov     al, bl
        call    drvnum
        call    drvexists
        jc      .mapfail
        call    shared
        mov     word [bp + R.ax], 0x0700 ; only one name; AH as in MS-DOS 5
        jne     .mapped
        xor     bx, bx
        mov     es, bx
        cmp     cl, 0x0F
        jne     .mapget
        push    ax
        call    flushall
        pop     ax
        mov     [es:0x504], al
.mapget: mov    al, [es:0x504]
        inc     ax
        mov     [bp + R.ax], al
.mapped:
        jmp     ok
.mapfail:
        jmp     fail
.askdisk:
        mov     bx, [dpb]
        les     si, [bx + DPB.dev]
        test    byte [es:si + 5], 8     ; can it tell?
        jz      .func
        mov     byte [ioreq + REQ.cmd], 15
        call    diskreq
        mov     al, ah                  ; "busy" means fixed
        shr     al, 1
        and     ax, 1
        jmp     ok_ax
.remote:
        mov     al, ah
        call    cdsptr
        mov     ah, [bx + CDS.attr + 1] ; a local disk, perhaps a SUBST
        and     ah, 0x10
        mov     cl, 3
        shl     ah, cl
        or      ah, 0x08
        mov     al, 0
.remdrv:
        mov     [bp + R.dx], ax
        jmp     ok
.remotefile:                            ; all of the info word, as MS-DOS:
        call    getsft                  ; bit 15 for a redirector's file
        jc      .fail
        mov     ax, [si + SFT.info]
        mov     [bp + R.dx], ax
        jmp     ok

fn_dup:                                 ; 45
        call    getsft
        jc      .fail
        push    ax
        call    newhandle
        pop     cx
        jc      .fail
        mov     [es:di], cl
        inc     word [si + SFT.refs]
        mov     al, 13
        call    devnotify
        mov     ax, bx
        jmp     ok_ax
.fail:  jmp     fail

fn_dup2:                                ; 46
        mov     di, cx
        call    getsft
        jc      .fail
        cmp     bx, di
        je      .ok
        mov     es, [cur_psp]
        cmp     di, [es:PSP.jftsize]
        jae     .bad
        push    ax
        push    si
        push    di
        mov     bx, di
        call    closehandle             ; may well be closed already
        pop     di
        pop     si
        pop     cx
        mov     es, [cur_psp]
        les     bx, [es:PSP.jftptr]
        mov     [es:bx + di], cl
        inc     word [si + SFT.refs]
        mov     al, 13
        call    devnotify
.ok:    jmp     ok
.bad:   mov     ax, E_HANDLE
.fail:  jmp     fail

fn_fdate:                               ; 57
        cmp     al, 1
        ja      .func
        push    ax
        call    getsft
        pop     di
        jc      .fail
        test    di, 1
        jz      .get
        test    byte [si + SFT.info], 0x80
        jnz     .ok
        mov     [si + SFT.time], cx
        mov     [si + SFT.date], dx
        and     byte [si + SFT.info], ~0x40
        or      byte [si + SFT.info + 1], 0x40
        xor     ax, ax                  ; time and date, for SHARE
        call    share_update
.ok:    jmp     ok
.get:
        mov     ax, [si + SFT.time]
        mov     [bp + R.cx], ax
        mov     ax, [si + SFT.date]
        mov     [bp + R.dx], ax
        jmp     ok
.func:  mov     ax, E_FUNC
.fail:  jmp     fail

fn_commit:                              ; 68
        call    getsft
        jc      fn_fdate.fail
        call    updatesft
        jc      fn_fdate.fail
        jmp     okflush

fn_sethandles:                          ; 67
        mov     es, [cur_psp]
        cmp     bx, 20
        jbe     ok
        cmp     bx, [es:PSP.jftsize]
        jbe     ok
        mov     cx, bx
        add     bx, 15
        jc      fn_invalid              ; past 0xFFF0, as MS-DOS 5
        push    cx
        mov     cl, 4
        shr     bx, cl
        call    mem_alloc               ; AX = segment
        pop     cx
        jc      .fail
        push    ds
        mov     dx, ax
        mov     es, ax
        mov     ax, [cur_psp]
        mov     ds, ax
        mov     bx, [PSP.jftsize]
        lds     si, [PSP.jftptr]
        xor     di, di
        push    cx
        mov     cx, bx
        rep     movsb
        pop     cx
        push    cx
        sub     cx, bx
        mov     al, 0xFF
        rep     stosb
        pop     cx
        pop     ds
        mov     es, [cur_psp]
        mov     [es:PSP.jftsize], cx
        mov     word [es:PSP.jftptr], 0
        mov     [es:PSP.jftptr + 2], dx
        jmp     ok
.fail:  jmp     fail

; ---- searches ----------------------------------------------------------

fn_first:                               ; 4E
        mov     [srchattr], cl
        push    cx
        mov     si, dx
        call    canon
        mov     ax, E_NOPATH            ; (also a name no file can have)
        jc      .fail1
        cmp     byte [netdrv], 0
        je      .local
        pop     cx
        jmp     netfirst
.local: call    walk
        jc      .fail1
        pop     cx
        mov     [srchattr], cl
        cmp     byte [isroot], 0
        mov     ax, E_NOMORE
        jne     .fail
        call    finddev
        jnc     .device
        call    dir_find
        jnc     .found
.fail:  jmp     fail
.fail1: pop     cx
        jmp     fail
.device:                                ; found like a file, once
        push    ds
        pop     es
        mov     si, name11
        mov     di, dentry
        mov     cx, 11
        rep     movsb
        mov     al, 0x40
        stosb
        xor     ax, ax
        mov     cx, 10
        rep     stosw
        mov     word [dircount], 0xFFFF
.found: mov     bx, [dpb]               ; only now: the DTA stays as it was
        mov     al, [bx + DPB.drive]    ; when nothing is found, as in
                                        ; MS-DOS (the name may be in it)
        inc     ax
        les     di, [dta]
        mov     [es:di + DTA.drive], al
        push    di
        lea     di, [di + DTA.name]
        mov     si, name11
        mov     cx, 11
        rep     movsb
        pop     di
        mov     al, [srchattr]
        mov     [es:di + DTA.attr], al
        mov     ax, [dirclus]
        mov     [es:di + DTA.dir], ax
        jmp     short found

fn_next:                                ; 4F
        les     di, [dta]
        test    byte [es:di + DTA.drive], 0x80
        jz      .local
        jmp     netnext                 ; a redirector's search
.local: cmp     word [es:di + DTA.index], 0xFFFF
        mov     ax, E_NOMORE
        je      .fail
        mov     al, [es:di + DTA.drive]
        dec     al
        push    es
        push    di
        call    select
        pop     si
        pop     es
        jc      .fail
        push    word [es:si + DTA.index]
        push    word [es:si + DTA.dir]
        mov     al, [es:si + DTA.attr]
        mov     [srchattr], al
        push    ds
        push    es
        pop     ds
        pop     es
        lea     si, [si + DTA.name]
        mov     di, name11
        mov     cx, 11
        rep     movsb
        push    es
        pop     ds
        pop     ax
        call    dir_open
        pop     word [dircount]
        jmp     short search
.fail:  jmp     fail

search: call    dir_find
        jc      found.fail
found:  les     di, [dta]
        mov     ax, [dircount]
        mov     [es:di + DTA.index], ax
.entry: mov     al, [dentry + 11]       ; (netfind: from here)
        mov     [es:di + DTA.fattr], al
        lea     di, [di + DTA.ftime]
        mov     si, dentry + 22
        movsw
        movsw
        mov     si, dentry + 28
        movsw
        movsw
        mov     si, dentry              ; "NAME    EXT" to "NAME.EXT"
        mov     cx, 8
        call    .part
        mov     si, dentry + 8
        cmp     word [si], '  '
        jne     .ext
        cmp     byte [si + 2], ' '
        je      .noext
.ext:
        mov     al, '.'
        cmp     byte [dentry], '.'
        je      .noext
        stosb
        mov     cx, 3
        call    .part
.noext: xor     al, al
        stosb
        xor     ax, ax
        jmp     ok_ax
.part:  mov     bx, cx                  ; drop the padding, but keep spaces
.trim:  cmp     byte [si + bx - 1], ' ' ; inside of a volume label
        jne     .copy
        dec     bx
        jnz     .trim
        ret
.copy:  mov     cx, bx
        rep     movsb
        ret
.fail:  jmp     fail

; ---- directories and drives --------------------------------------------

fn_chdir:                               ; 3B
        mov     si, dx
        call    lookup
        jnc     .found
        cmp     ax, E_NET
        jne     .nofile
        mov     ax, 0x1105              ; a redirector's: it says if there
        call    netname                 ; is such a directory, the CDS gets
        jc      .fail                   ; it as ours do
        jmp     short .set
.found:
        cmp     byte [isroot], 0
        jne     .set
        cmp     word [found_dev], 0
        jne     .nopath
        test    byte [dentry + 11], 0x10
        jz      .nopath
.set:   push    ds
        pop     es
        mov     di, pathbuf             ; a current directory has at most
        mov     cx, 67                  ; 66 characters, as in MS-DOS
        xor     al, al
        repne   scasb
        jne     .nopath
        mov     al, [cdsdrv]            ; the letter named, after ASSIGN
        call    cdsptr
        mov     di, bx
        mov     si, pathbuf
        mov     cx, 67
        rep     movsb
        xor     ax, ax
        cmp     byte [netdrv], 0        ; (no cluster there)
        jne     .done
        cmp     byte [isroot], 0
        jne     .clus
        mov     ax, [dentry + 26]
.clus:  mov     [bx + CDS.clus], ax
        xor     ax, ax
.done:  jmp     ok_ax
.nofile:
        cmp     ax, E_NOFILE
        jne     .fail
.nopath:
        mov     ax, E_NOPATH
.fail:  jmp     fail

; Drive number AL as used by many calls (0 = current, 1 = A:) to 0 = A:,
; through ASSIGN and SUBST as logdrv, AH too; AL = FF if there is no such
; drive, for drvexists or select to fail
drvnum: or      al, al
        jnz     .given
        mov     al, [curdrive]
        inc     ax
.given: dec     al
        push    bx
        call    logdrv
        pop     bx
        jnc     .ret
        mov     al, 0xFF
.ret:   ret

fn_getcwd:                              ; 47: from the table, not the disk
        mov     al, dl
        call    drvnum
        cmp     byte [netdrv], 0        ; a redirector's: no disk of ours
        jne     .cds
        call    drvexists
        jc      .fail
.cds:
        mov     al, ah
        call    cdsptr                  ; the path below its root, which
        mov     di, [bp + R.si]         ; for a SUBST is a directory
        mov     si, [bx + CDS.rootofs]
        lea     si, [bx + si]
        cmp     byte [si], '\'
        jne     .copy
        inc     si
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        cmp     byte [netdrv], 0        ; AX as MS-DOS, undocumented: 0100h,
        jne     .net                    ; unchanged on a redirector's drive
        mov     ax, 0x0100
        jmp     ok_ax
.net:   jmp     ok
.fail:  jmp     fail

; 60: a \ at the end stays, as in MS-DOS ("Z\" is B:\Z\), though no other
; call takes such a name: XCOPY knows a directory by it
fn_truename:
        mov     di, si                  ; (ES:SI: the name)
        xor     al, al
        mov     cx, -1
        repne   scasb
        mov     ax, di
        sub     ax, si                  ; its length + 1
        xor     bx, bx
        cmp     ax, 3
        jb      .canon                  ; "" or "X": as they are
        dec     di
        dec     di                      ; DI: its last character
        mov     al, [es:di]
        call    isslash
        jne     .canon
        cmp     byte [es:di - 1], ':'   ; "X:\": the root
        je      .canon
        mov     bx, di                  ; for now without it
        mov     byte [es:di], 0
.canon: push    bx
        push    ax
        push    es
        call    canon                   ; (AX: why not)
        pop     es
        pop     cx
        pop     bx
        pushf
        or      bx, bx
        jz      .put
        mov     [es:bx], cl             ; as it was: the caller's name is
                                        ; not changed
.put:   popf
        jc      .fail
        mov     es, [bp + R.es]
        mov     di, [bp + R.di]
        mov     si, pathbuf             ; a redirector's: as canon made it
        or      bx, bx                  ; ("NUL\" is none)
        jnz     .path
        cmp     byte [baredev], 0
        jne     .device
.path:
        cmp     byte [netdrv], 0
        jne     .copy
        call    joined                  ; what it really is
        mov     cx, ':\'
.drive: add     al, 'A'
        stosb
        xchg    ax, cx
        stosw
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        or      bx, bx                  ; the \ again, unless it is the root
        jz      .ok
        cmp     byte [es:di - 2], '\'
        je      .ok
        mov     word [es:di - 1], '\'
.ok:    jmp     ok
.fail:  jmp     fail
.device:                                ; "X:/NUL": so programs know one
        lodsb
        cmp     al, '\'
        jne     .more
        mov     dx, si                  ; its last part
.more:  or      al, al
        jnz     .device
        mov     si, dx
        mov     al, [usrdrv]
        mov     cx, ':/'
        jmp     .drive

fn_setdrv:                              ; 0E
        mov     al, dl
        call    logdrv
        jc      .count
        mov     [curdrive], dl
.count: mov     al, [lastdrive]
        mov     [bp + R.ax], al
        ret
fn_getdrv:                              ; 19
        mov     al, [curdrive]
        mov     [bp + R.ax], al
        ret

fn_reset:                               ; 0D
        mov     ax, 0x1120              ; the redirectors' buffers too
        call    netcall
        jmp     flushall

; 69: AL = 0 gets, 1 sets serial number, label and file system name of drive
; BL (0 = current) from or to DS:DX (a word 0, then 4 + 11 + 8 bytes, as in
; the boot sector). Only for a boot sector that has them.
fn_media:
        cmp     al, 1
        ja      .func
        xchg    ax, bx
        call    drvnum
        call    select
        jc      .fail
        xor     ax, ax
        cwd
        call    getbuf                  ; ES:0 = the boot sector
        jc      .fail
        mov     ax, E_ACCESS
        cmp     byte [es:0x26], 0x29
        jne     .fail
        mov     cx, 23
        mov     si, 0x27
        mov     di, [bp + R.dx]
        push    ds
        or      bl, bl
        jnz     .set
        push    es                      ; boot sector to the caller
        pop     ds
        mov     es, [bp + R.ds]
        xor     ax, ax
        stosw
        rep     movsb
        pop     ds
        jmp     ok
.set:   xchg    si, di                  ; the caller's to the boot sector
        inc     si
        inc     si
        mov     ds, [bp + R.ds]
        rep     movsb
        pop     ds
        call    dirty
        jmp     okflush
.func:  mov     ax, E_FUNC
.fail:  jmp     fail

; 36: AX = sectors per cluster, BX = free clusters, CX = bytes per sector,
; DX = clusters
fn_free:
        mov     al, dl
        call    drvnum
        cmp     byte [netdrv], 0
        je      .ours
        call    netspace
        jc      .bad
        xor     ah, ah
        mov     [bp + R.ax], ax
        mov     [bp + R.bx], dx
        mov     [bp + R.cx], cx
        mov     [bp + R.dx], bx
        ret
.ours:  call    select
        jc      .bad
        call    countfree
        jc      .bad
        mov     [bp + R.bx], ax
        mov     bx, [dpb]
        mov     al, [bx + DPB.spcmask]
        xor     ah, ah
        inc     ax
        mov     [bp + R.ax], ax
        mov     word [bp + R.cx], 512
        mov     ax, [bx + DPB.maxclus]
        dec     ax
        mov     [bp + R.dx], ax
        ret
.bad:   mov     word [bp + R.ax], 0xFFFF
        ret

countfree:                              ; AX = free clusters of [dpb]
        mov     bx, [dpb]
        mov     ax, [bx + DPB.free]
        cmp     ax, 0xFFFF
        jne     .ok
        xor     dx, dx
        mov     cx, 2
.next:  mov     ax, cx
        call    getfat
        jc      .ret
        or      ax, ax
        jnz     .used
        inc     dx
.used:  inc     cx
        cmp     cx, [bx + DPB.maxclus]
        jbe     .next
        mov     [bx + DPB.free], dx
        mov     ax, dx
.ok:    clc
.ret:   ret

; 1B, 1C: AL = sectors per cluster, CX = sector size, DX = clusters,
; DS:BX = media byte
fn_curalloc:
        mov     dl, 0
fn_alloc:
        mov     al, dl
        call    drvnum
        cmp     byte [netdrv], 0
        je      .ours
        call    netspace
        jc      .bad
        mov     [netfatid], ah          ; DS:BX points there
        mov     [bp + R.ax], al
        mov     [bp + R.cx], cx
        mov     [bp + R.dx], bx
        mov     word [bp + R.bx], netfatid
        mov     [bp + R.ds], ds
        ret
.ours:  call    select
        jc      .bad
        mov     bx, [dpb]
        mov     al, [bx + DPB.spcmask]
        inc     ax
        mov     [bp + R.ax], al
        mov     word [bp + R.cx], 512
        mov     ax, [bx + DPB.maxclus]
        dec     ax
        mov     [bp + R.dx], ax
        add     bx, DPB.media
        mov     [bp + R.bx], bx
        mov     [bp + R.ds], ds
        ret
.bad:   mov     byte [bp + R.ax], 0xFF
        ret

; 1F, 32: DS:BX = drive parameters
fn_curdpb:
        mov     dl, 0
fn_getdpb:
        mov     al, dl
        call    drvnum
        call    select
        jc      fn_alloc.bad
        mov     ax, [dpb]
        mov     [bp + R.bx], ax
        mov     [bp + R.ds], ds
        mov     byte [bp + R.ax], 0
        ret

; INT 25h and 26h: sectors by number. AL = drive, CX = count, DX = first,
; DS:BX = buffer; or CX = FFFF and DS:BX = packet. The flags stay on the
; caller's stack, as old programs expect.
int25_entry:
        push    ax
        mov     ah, 4
        jmp     short absdisk
int26_entry:
        push    ax
        mov     ah, 8
absdisk:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        cld
        push    ds
        pop     es
        mov     ds, [cs:dosds]
        mov     di, bx
        mov     si, dx
        xor     dx, dx
        cmp     cx, 0xFFFF
        jne     .small
        mov     si, [es:bx]
        mov     dx, [es:bx + 2]
        mov     cx, [es:bx + 4]
        les     di, [es:bx + 6]
.small: inc     byte [indos]
        ; run on the disk stack
        mov     bp, sp
        mov     bx, ss
        push    ds
        pop     ss
        mov     sp, disk_stack
        sti
        push    bx
        push    bp
        mov     bl, [criterr]           ; errors go back to the caller, as in
        push    bx                      ; MS-DOS: no INT 24h (and none on a
        mov     byte [criterr], 1       ; stack that is not the caller's)
        mov     bl, ah
        push    bx
        call    logdrv                  ; ASSIGN and SUBST as for files
        pop     bx
        jnc     .drive
        mov     al, 0xFF
.drive: call    select
        jc      .err
        call    flushall
        mov     [ioreq + REQ.cmd], bl
        mov     ax, si
        push    di
        mov     di, [dpb]
        cmp     bl, 8
        jne     .go
        call    dropbufs
        mov     byte [di + DPB.stale], 0xFF
.go:    pop     di
        call    setsector
        mov     [ioreq + REQ.count], cx
        mov     [ioreq + REQ.buf], di
        mov     [ioreq + REQ.buf + 2], es
        call    diskreq
        jnc     .end
        mov     ah, 0x80
        stc
        jmp     short .end
.err:   mov     ax, 0x8002
        stc
.end:   cli
        pop     dx
        mov     [criterr], dl           ; POP and MOV keep the carry
        pop     bp
        pop     bx
        dec     byte [indos]            ; keeps carry
        mov     ss, bx
        mov     sp, bp
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        inc     sp
        inc     sp                      ; AX has the result
        sti
        retf
