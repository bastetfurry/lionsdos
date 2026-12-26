; SPDX-License-Identifier: GPL-3.0-only
; Everything that changes a disk: buffers, FAT, files, directories.
;
; Changed buffers are written when they are needed for something else, when a
; file is closed or committed, and before any call returns that changes a
; directory.

; ---- buffers -----------------------------------------------------------

; The buffer at ES was changed. Keeps all registers.
dirty:  push    ax
        push    bx
        mov     ax, es
        sub     ax, [buf_seg]
        shr     ax, 1
        shr     ax, 1
        add     ax, [bufs]
        mov     bx, ax
        mov     byte [bx + 1], 1
        pop     bx
        pop     ax
        ret

; Write buffer entry BX if it was changed; sectors of the FAT go to all of
; its copies. Carry and AX on failure, keeps all other registers.
flushbuf:
        cmp     byte [bx], 0xFF
        je      .clean
        cmp     byte [bx + 1], 0
        jne     .changed
.clean: clc
        ret
.changed:
        cmp     bx, [bufs_low]
        jb      .write
        push    si                      ; of the second level: written from
        mov     si, bx                  ; the first buffer here, which gets
        mov     bx, [bufs]              ; its own back afterwards
        call    swapbuf
        call    flushbuf
        call    swapbuf
        mov     bx, si
        pop     si
        ret
.write: push    cx
        push    dx
        push    si
        push    di
        push    es
        push    word [dpb]
        push    ax
        mov     al, DPB_size
        mul     byte [bx]
        add     ax, [dpbs]
        mov     [dpb], ax
        mov     si, ax
        mov     ax, bx
        sub     ax, [bufs]
        shl     ax, 1
        shl     ax, 1
        add     ax, [buf_seg]
        mov     es, ax
        xor     di, di
        mov     ax, [bx + 2]
        mov     dx, [bx + 4]
        mov     cx, 1
        call    diskwrite
        jc      .fail
        or      dx, dx
        jnz     .done
        cmp     ax, [si + DPB.reserved]
        jb      .done
        mov     cx, [si + DPB.reserved]
        add     cx, [si + DPB.spf]
        cmp     ax, cx
        jae     .done
        mov     cl, [si + DPB.fats]
        xor     ch, ch
.copy:  dec     cx
        jz      .done
        add     ax, [si + DPB.spf]
        push    cx
        mov     cx, 1
        call    diskwrite
        pop     cx
        jnc     .copy
.fail:  pop     cx                      ; AX keeps the error. The buffer
                                        ; stays changed and is written when
                                        ; the disk takes it; MS-DOS 5 forgets
                                        ; it (tests: test_dos, test_hostile)
        cmp     word [ioreq + REQ.status], 0x8100
        jne     .kept                   ; but a write-protected disk of a
        mov     cx, ds                  ; loaded driver (an image) has no tab
        cmp     cx, [si + DPB.dev + 2]  ; to move: what was to change on it
        je      .kept                   ; is forgotten
        mov     di, si
        call    dropbufs
        mov     byte [di + DPB.stale], 0xFF
.kept:  stc
        jmp     short .out
.done:  mov     byte [bx + 1], 0        ; changed until all copies are written
        pop     ax
        clc
.out:   pop     word [dpb]
        pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        ret

; Write all changed buffers. Carry and AX on failure, keeps all else.
flushall:
        push    bx
        mov     bx, [bufs]
.next:  call    flushbuf
        jc      .out
        add     bx, 8
        cmp     bx, [bufs_end]
        jb      .next
        clc
.out:   pop     bx
        ret

diskwrite:                              ; like diskread
        mov     byte [ioreq + REQ.cmd], 8
        jmp     diskio

; Forget buffers for CX sectors from DX:AX of [dpb]: they are overwritten
droprange:
        push    bx
        push    si
        push    di
        mov     di, [dpb]
        mov     bx, [bufs]
.next:  mov     si, [di + DPB.drive]
        xchg    ax, si
        cmp     al, [bx]
        xchg    ax, si
        jne     .keep
        mov     si, [bx + 2]
        push    di
        mov     di, [bx + 4]
        sub     si, ax
        sbb     di, dx                  ; DI:SI = distance from the first
        pop     di
        jnz     .keep
        cmp     si, cx
        jae     .keep
        mov     byte [bx], 0xFF
.keep:  add     bx, 8
        cmp     bx, [bufs_end]
        jb      .next
        pop     di
        pop     si
        pop     bx
        ret

; Buffer for sector DX:AX, filled with zeros instead of read. ES = data.
zerobuf:
        push    bx
        push    cx
        push    di
        mov     cx, 1
        call    droprange
        push    ax
        call    newbuf
        pop     ax
        mov     [bx + 2], ax
        mov     [bx + 4], dx
        mov     di, [dpb]
        mov     cl, [di + DPB.drive]
        mov     ch, 1
        mov     [bx], cx                ; drive, changed
        push    ax
        xor     ax, ax
        xor     di, di
        mov     cx, 256
        rep     stosw
        pop     ax
        pop     di
        pop     cx
        pop     bx
        ret

; ---- FAT ---------------------------------------------------------------

; FAT entry of cluster AX = DX. Carry and AX on failure, keeps all else.
setfat: push    ax
        push    bx
        push    cx
        push    dx
        push    di
        push    es
        mov     di, [dpb]
        mov     bx, ax
        mov     cx, ax
        cmp     word [di + DPB.maxclus], 4086
        jae     .fat16
        shr     ax, 1
        add     bx, ax
        mov     al, bh
        xor     ah, ah
        shr     al, 1
        add     ax, [di + DPB.reserved]
        and     bx, 511
        mov     di, ax                  ; DI = sector
        shr     cx, 1
        jnc     .even
        mov     cl, 4                   ; odd: the upper 12 bits
        shl     dx, cl
        mov     cx, 0x000F              ; CX = bits to keep
        jmp     short .put
.even:  and     dh, 0x0F
        mov     cx, 0xF000
.put:   push    dx
        xor     dx, dx
        call    getbuf
        pop     dx
        jc      .out
        and     [es:bx], cl
        or      [es:bx], dl
        call    dirty
        inc     bx
        cmp     bx, 512
        jb      .same
        lea     ax, [di + 1]
        push    dx
        xor     dx, dx
        call    getbuf
        pop     dx
        jc      .out
        xor     bx, bx
.same:  and     [es:bx], ch
        or      [es:bx], dh
        jmp     short .dirty
.fat16: mov     al, ah
        xor     ah, ah
        add     ax, [di + DPB.reserved]
        push    dx
        xor     dx, dx
        call    getbuf
        pop     dx
        jc      .out
        xor     bh, bh
        shl     bx, 1
        mov     [es:bx], dx
.dirty: call    dirty
        clc
.out:   pop     es
        pop     di
        pop     dx
        pop     cx
        pop     bx
        jc      .fail
        pop     ax
        ret
.fail:  inc     sp                      ; AX has the error; INC keeps carry
        inc     sp
        ret

; Take a free cluster, mark it as the end of a chain and append it to
; cluster AX unless that is 0. Returns AX. Carry and AX on failure.
newcluster:
        push    bx
        push    cx
        push    dx
        push    ax
        mov     bx, [dpb]
        mov     dx, [bx + DPB.maxclus]
        mov     cx, dx
        dec     cx                      ; so many to try
        mov     ax, [bx + DPB.hint]
.try:   cmp     ax, 2
        jb      .wrap
        cmp     ax, dx
        jbe     .look
.wrap:  mov     ax, 2
.look:  push    ax
        call    getfat
        jc      .fail2
        or      ax, ax
        pop     ax
        jz      .found
        inc     ax
        loop    .try
        pop     ax
        mov     ax, E_FULL
        jmp     short .err
.fail2: pop     cx
.fail:  pop     cx
.err:   stc
        jmp     short .out
.found: mov     [bx + DPB.hint], ax
        mov     cx, ax
        mov     dx, 0xFFFF
        call    setfat
        jc      .fail
        cmp     [bx + DPB.free], dx
        je      .unknown
        dec     word [bx + DPB.free]
.unknown:
        mov     dx, ax
        pop     ax
        or      ax, ax
        jz      .first
        call    setfat
        jc      .out
.first: mov     ax, dx
        clc
.out:   pop     dx
        pop     cx
        pop     bx
        ret

; Free the chain that starts at cluster AX. Carry and AX on failure.
freechain:
        push    bx
        push    cx
        push    dx
        mov     bx, [dpb]
        xor     dx, dx
        mov     [fcbsft + SFT.dev], dx  ; its remembered cluster may be freed
.next:  cmp     ax, 2
        jb      .done
        cmp     ax, [bx + DPB.maxclus]
        ja      .done
        mov     cx, ax
        call    getfat
        jc      .out
        xchg    ax, cx
        call    setfat
        jc      .out
        cmp     word [bx + DPB.free], 0xFFFF
        je      .unknown
        inc     word [bx + DPB.free]
.unknown:
        cmp     ax, [bx + DPB.hint]     ; reuse low clusters first
        jae     .high
        mov     [bx + DPB.hint], ax
.high:  mov     ax, cx
        jmp     .next
.done:  clc
.out:   pop     dx
        pop     cx
        pop     bx
        ret

; ---- files -------------------------------------------------------------

; AX = time, DX = date, as in directory entries
timestamp:
        push    bx
        push    cx
        push    si
        push    di
        push    es
        call    readclock
        mov     ax, [clkbuf]
        call    days2date
        sub     cx, 1980
        mov     ch, cl
        shl     ch, 1                   ; year in bits 9-15
        mov     al, dh
        mov     cl, 5
        xor     ah, ah
        shl     ax, cl
        or      al, dl
        or      ah, ch
        mov     dx, ax
        mov     bx, [clkbuf + 2]        ; BH = hour, BL = minute
        mov     al, bl
        xor     ah, ah
        shl     ax, cl
        mov     cl, 3
        shl     bh, cl
        or      ah, bh
        mov     bl, [clkbuf + 5]        ; seconds / 2
        shr     bl, 1
        or      al, bl
        pop     es
        pop     di
        pop     si
        pop     cx
        pop     bx
        ret

; Write CX bytes from ES:DI to file SI. Returns CX = bytes written, less if
; the disk is full, or carry and AX.
filewrite:
        mov     ax, [si + SFT.dev]
        mov     [dpb], ax
        call    checkdpb                ; its disk still in?
        jc      .error
        push    cx                      ; nobody else's lock there? Writing
        or      cx, cx                  ; nothing sets the size: to the end
        jnz     .check
        dec     cx
.check: mov     ah, 0x1F
        call    share_check
        pop     cx
        jc      .error
        mov     word [io_done], 0
        mov     [io_left], cx
        and     byte [si + SFT.info], ~0x40     ; changed since opening
        and     byte [si + SFT.info + 1], ~0x40
        or      cx, cx
        jnz     .loop
        jmp     setsize
.loop:  mov     ax, di                  ; keep the offset small
        mov     cl, 4
        shr     ax, cl
        mov     bx, es
        add     ax, bx
        mov     es, ax
        and     di, 15
        mov     byte [extend], 1
        call    locate
        mov     byte [extend], 0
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
        mov     dx, es
        pop     bx                      ; offset within the sector
        pop     es
        jc      .fail
        mov     cx, 512
        sub     cx, bx
        cmp     cx, [io_left]
        jbe     .copy
        mov     cx, [io_left]
.copy:  push    si
        push    cx
        push    ds
        push    es
        push    di
        mov     si, di
        mov     di, bx
        push    es
        mov     es, dx
        call    dirty
        pop     ds
        shr     cx, 1
        rep     movsw
        adc     cx, cx
        rep     movsb
        pop     di
        pop     es
        pop     ds
        pop     cx
        pop     si
        add     di, cx
        jmp     short .advance

.direct:                                ; whole sectors, as many clusters as
        push    ax                      ; happen to follow each other
        push    bx
        mov     dx, [io_left]
        mov     cl, 9
        shr     dx, cl
        push    bx
        mov     bx, [dpb]
        mov     cl, [bx + DPB.spcmask]
        pop     bx
        xor     ch, ch
        inc     cx
        sub     cx, ax
.grow:  cmp     cx, dx
        jae     .enough
        mov     ax, bx
        call    nextclus
        jc      .growfail
        cmp     ax, 0xFFF8
        jb      .linked
        mov     ax, bx
        call    newcluster
        jc      .run                    ; full: write what we have
.linked:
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
.enough:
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
        call    droprange
        call    diskwrite
        jc      .fail
        mov     ax, cx
        mov     cl, 9
        shl     ax, cl
        push    ax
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
        mov     ax, [si + SFT.pos]
        mov     dx, [si + SFT.pos + 2]
        cmp     dx, [si + SFT.size + 2]
        jb      .inside
        ja      .longer
        cmp     ax, [si + SFT.size]
        jbe     .inside
.longer:
        mov     [si + SFT.size], ax
        mov     [si + SFT.size + 2], dx
.inside:
        sub     [io_left], cx
        jz      .done
        jmp     .loop
.growfail:
        pop     bx
        pop     bx
        jmp     short .error
.fail:  cmp     ax, E_FULL              ; not an error, just a short count
        je      .done
.error: xor     cx, cx
        stc
        ret
.done:  mov     cx, [io_done]
        clc
        ret

; Writing nothing sets the file's size to its position
setsize:
        mov     ax, [si + SFT.pos]
        mov     dx, [si + SFT.pos + 2]
        mov     cx, ax
        or      cx, dx
        jz      .empty
        sub     word [si + SFT.pos], 1  ; find or make the last cluster
        sbb     word [si + SFT.pos + 2], 0
        push    ax
        push    dx
        mov     byte [extend], 1
        call    locate
        mov     byte [extend], 0
        mov     cx, ax
        pop     dx
        pop     ax
        mov     [si + SFT.pos], ax
        mov     [si + SFT.pos + 2], dx
        jc      .fail
        mov     ax, bx                  ; cut the chain behind it
        call    getfat
        jc      .ret
        cmp     ax, 0xFFF8
        jae     .set
        push    ax                      ; the end first, then free the rest:
        mov     ax, bx                  ; a failure leaves lost clusters,
        mov     dx, 0xFFFF              ; never a file in free ones
        call    setfat
        pop     dx
        jc      .ret
        xchg    ax, dx
        call    freechain
        jc      .ret
        jmp     short .set
.empty: mov     ax, [si + SFT.start]
        call    freechain
        jc      .ret
        xor     ax, ax
        mov     [si + SFT.start], ax
        mov     [si + SFT.absclus], ax
        mov     [si + SFT.relclus], ax
.set:   mov     ax, [si + SFT.pos]
        mov     [si + SFT.size], ax
        mov     ax, [si + SFT.pos + 2]
        mov     [si + SFT.size + 2], ax
        xor     cx, cx
.ret:   ret
.fail:  mov     ax, cx
        cmp     ax, E_FULL
        stc
        jne     .none
        push    word [si + SFT.pos]     ; full: give back what it took, as
        push    word [si + SFT.pos + 2] ; MS-DOS (the size did not change)
        mov     ax, [si + SFT.size]
        mov     [si + SFT.pos], ax
        mov     ax, [si + SFT.size + 2]
        mov     [si + SFT.pos + 2], ax
        call    setsize
        pop     word [si + SFT.pos + 2]
        pop     word [si + SFT.pos]
.none:  mov     cx, 0                   ; MOV keeps the carry
        ret

; Bring the directory entry of file SI up to date if it was written to.
; Carry and AX on failure. Keeps SI and BX.
updatesft:
        call    isnet                  ; a redirector's
        jne     .local
        jmp     netcommit
.local: test    byte [si + SFT.info], 0xC0      ; device, or unchanged
        jnz     .ok
        push    bx
        mov     ax, [si + SFT.dev]
        mov     [dpb], ax
        call    checkdpb
        jc      .out
        test    byte [si + SFT.info + 1], 0x40  ; date set by the program
        jnz     .dated
        call    timestamp
        mov     [si + SFT.time], ax
        mov     [si + SFT.date], dx
.dated: mov     ax, [si + SFT.dirsec]
        mov     dx, [si + SFT.dirsec + 2]
        call    getbuf
        jc      .out
        mov     bl, [si + SFT.diridx]
        xor     bh, bh
        mov     cl, 5
        shl     bx, cl
        or      byte [es:bx + 11], 0x20
        mov     ax, [si + SFT.time]
        mov     [es:bx + 22], ax
        mov     ax, [si + SFT.date]
        mov     [es:bx + 24], ax
        mov     ax, [si + SFT.start]
        mov     [es:bx + 26], ax
        mov     ax, [si + SFT.size]
        mov     [es:bx + 28], ax
        mov     ax, [si + SFT.size + 2]
        mov     [es:bx + 30], ax
        call    dirty
        or      byte [si + SFT.info], 0x40
        call    flushall
.out:   pop     bx
        ret
.ok:    clc
        ret

; ---- directory entries -------------------------------------------------

; Point ES:DI at the entry last found and mark its buffer as changed
editentry:
        mov     ax, [dentsec]
        mov     dx, [dentsec + 2]
        call    getbuf
        jc      .ret
        mov     al, [dentidx]
        xor     ah, ah
        mov     cl, 5
        shl     ax, cl
        mov     di, ax
        call    dirty
        clc
.ret:   ret

; Copy dentry to the directory
storeentry:
        call    editentry
        jc      .ret
        push    si
        mov     si, dentry
        mov     cx, 16
        rep     movsw
        pop     si
        clc
.ret:   ret

; Find a free entry in directory [dirclus], making the directory longer if
; need be, with [lfnslots] free ones right before it (LFN.KMD's long name
; goes there). Sets dentsec and dentidx. Carry and AX on failure.
freeentry:
        mov     ax, [dirclus]
        call    dir_open
.used:  xor     cx, cx                  ; free ones in a row before it
.next:  call    dir_next
        jc      .end
        cmp     byte [es:di], 0
        je      .free
        cmp     byte [es:di], 0xE5
        jne     .used
.free:  cmp     cl, [lfnslots]
        jae     .ok
        inc     cx
        jmp     .next
.ok:    clc
        ret
.end:   cmp     ax, E_NOMORE
        jne     .fail
        mov     ax, E_ACCESS
        cmp     word [dirclus], 0       ; the root cannot grow
        je      .fail
        mov     ax, [da_clus]
        push    cx
        call    zerocluster
        pop     cx
        jc      .ret
        jmp     .next
.fail:  stc
.ret:   ret

; A new cluster full of zeros, appended to cluster AX unless 0. Returns AX.
zerocluster:
        call    newcluster
        jc      .full
        push    ax
        call    clus2sec
        mov     bx, [dpb]
        mov     cl, [bx + DPB.spcmask]
        xor     ch, ch
        inc     cx
.sector:
        call    zerobuf
        add     ax, 1
        adc     dx, 0
        loop    .sector
        pop     ax
        clc
        ret
.full:  cmp     ax, E_FULL              ; that is how directories report it
        stc
        jne     .ret
        mov     ax, E_ACCESS
.ret:   ret

; Fill dentry for a new file name11 with attributes AL
blankentry:
        push    ax
        push    ds
        pop     es
        mov     si, name11
        mov     di, dentry
        mov     cx, 11
        rep     movsb
        pop     ax
        stosb
        xor     ax, ax
        mov     cx, 10
        rep     stosw
        call    timestamp
        mov     [dentry + 22], ax
        mov     [dentry + 24], dx
        ret

; Look up ES:SI for creation. Carry clear: it exists. Carry set and AX = 0:
; it does not, but can be created. Other errors as usual.
lookupnew:
        call    lookup
        jnc     .ret
        cmp     byte [canbenew], 0
        je      .fail
        xor     ax, ax
.fail:  stc
.ret:   ret

; Create or empty the file ES:SI. CL = attributes. Sets up dentry or
; found_dev, DX for mksft. Carry and AX on failure. [newonly] = must not exist
createfile:
        push    cx
        call    lookupnew
        pop     cx
createat:                               ; with the result of looking for it
        jc      .new
        mov     ax, E_ACCESS
        cmp     byte [isroot], 0
        jne     .fail
        cmp     byte [newonly], 0       ; (a directory: access denied)
        je      .open
        cmp     word [found_dev], 0
        jne     .ok
        test    byte [dentry + 11], 0x10
        jnz     .fail
        mov     al, E_EXISTS
        jmp     short .fail
.open:  cmp     word [found_dev], 0
        jne     .ok
        test    byte [dentry + 11], 0x19        ; read-only, label, directory
        jnz     .fail
        push    cx
        mov     bl, [crmode]
        call    share_probe
        pop     cx
        jc      .ret
        push    cx
        mov     ax, [dentry + 26]
        call    freechain
        pop     cx
        jc      .ret
        call    .attr
        call    blankentry
        call    storeentry
        ret
.new:   or      ax, ax
        jnz     .fail
        push    cx
        call    freeentry
        pop     cx
        jc      .ret
        call    .attr
        call    blankentry
        call    storeentry
        ret
.ok:    clc
.ret:   ret
.fail:  stc
        ret
.attr:  mov     al, cl
        and     al, 0x27
        or      al, 0x20
        ret

; ---- system calls ------------------------------------------------------

; End a call that changed the disk
okflush:
        call    flushall
        jc      .fail
        jmp     ok
.fail:  jmp     fail

fn_mknew:                               ; 5B
        mov     byte [newonly], 1
        jmp     short create
fn_create:                              ; 3C
        mov     byte [newonly], 0
create: mov     si, dx
create_si:
        mov     byte [crmode], 2        ; read and write
create_mode:                            ; AH=6Ch: as the caller asked
        test    cl, 0x18
        mov     ax, E_ACCESS
        jnz     .fail
        push    cx
        push    es
        push    si
        call    newhandle
        pop     si
        pop     es
        pop     cx
        jc      .fail
        push    cx
        push    es
        push    si
        call    newsft                  ; nothing is created in vain
        pop     si
        pop     es
        pop     cx
        jc      .fail
        call    createfile
        jnc     .made
        cmp     ax, E_NET
        jne     .fail
        mov     [netword], cx           ; a redirector's: the attributes
        mov     ax, 0x1117
        cmp     byte [newonly], 0
        je      .net
        mov     word [netact], 0x10     ; AH=5Bh: only if there is none
        mov     [netattr], cx
        mov     al, [crmode]
        cbw
        mov     [netxmode], ax
        mov     ax, 0x112E
.net:   mov     bl, [crmode]
        call    netopen
        jc      .fail
        jmp     givehandle
.made:  call    flushall                ; on the disk before a handle is
        jc      .fail                   ; given out, or there is none
        mov     bl, [crmode]
        call    mksft
        jc      .fail
        jmp     givehandle
.fail:  jmp     fail

fn_temp:                                ; 5A: DS:DX = directory, gets a name
        mov     di, dx
        xor     al, al
        cmp     [es:di], al
        je      .name
        push    cx
        mov     cx, 0xFFFF
        repne   scasb
        pop     cx
        dec     di
        mov     al, [es:di - 1]
        call    isslash
        je      .name
        mov     byte [es:di], '\'
        inc     di
.name:  mov     byte [newonly], 1
        push    cx
        push    di
        push    es
        call    readclock
        pop     es
        pop     di
        mov     bx, [clkbuf + 4]
        mov     ax, [clkbuf + 2]
        add     bx, [io_tries]
.try:   push    ax
        push    bx
        push    di
        call    .hex
        mov     ax, bx
        call    .hex
        xor     al, al
        stosb
        pop     di
        pop     bx
        pop     ax
        push    ax
        push    bx
        push    di
        push    es
        mov     si, [bp + R.dx]
        call    lookupnew
        pop     es
        pop     di
        pop     bx
        mov     cx, ax
        pop     ax
        jc      .notthere
        inc     bx
        jmp     .try
.notthere:
        or      cx, cx
        mov     ax, cx
        pop     cx
        jnz     .fail
        mov     si, [bp + R.dx]
        jmp     create_si
.fail:  jmp     fail
.hex:   mov     cx, 4                   ; letters A-P, like MS-DOS
.digit: rol     ax, 1
        rol     ax, 1
        rol     ax, 1
        rol     ax, 1
        push    ax
        and     al, 15
        add     al, 'A'
        stosb
        pop     ax
        loop    .digit
        ret

; 6C: BX = mode, CX = attributes, DX = action, DS:SI = path. Low digit of
; the action: 1 open, 2 replace an existing file; high digit: 1 create.
fn_extopen:
        test    bh, 0x20                ; errors without INT 24h
        jz      .int24
        or      byte [xopen], 2
.int24: push    bx
        push    cx
        push    dx
        push    es
        push    si
        call    lookupnew
        pop     si
        pop     es
        pop     dx
        pop     cx
        pop     bx
        jc      .missing
        mov     al, dl
        and     al, 15
        cmp     al, 1
        je      .open
        cmp     al, 2
        je      .replace
        mov     ax, E_EXISTS
        jmp     .fail
.missing:
        cmp     ax, E_NET
        je      .net
        or      ax, ax
        jnz     .fail
        and     dl, 0xF0
        cmp     dl, 0x10
        mov     ax, E_NOFILE
        jne     .fail
        mov     word [bp + R.cx], 2
        jmp     short .make
.replace:
        mov     word [bp + R.cx], 3
.make:  mov     byte [newonly], 0
        mov     [crmode], bl
        jmp     create_mode
.open:  mov     word [bp + R.cx], 1
        mov     al, bl
        mov     dx, si
        jmp     fn_open
.net:   mov     [netact], dx            ; a redirector's: it does it all,
        mov     [netattr], cx           ; CX = what it did
        mov     [netxmode], bx
        mov     [netword], bx           ; MS-DOS 5 passes the mode
        mov     ax, [bp + R.si]
        mov     [netxname], ax
        mov     ax, [bp + R.ds]
        mov     [netxname + 2], ax
        push    bx
        call    newhandle               ; before anything is opened
        pop     bx
        jc      .fail
        mov     [netxflag], dl          ; the action where MS-DOS has it:
        mov     byte [netxflag + 1], 0  ; MSCDEX reads it there
        or      byte [xopen], 1
        mov     ax, 0x112E
        call    netopen
        pushf
        and     byte [xopen], ~1
        popf
        jc      .fail
        mov     [bp + R.cx], cx         ; what it did (MS-DOS 5 gives 0)
        jmp     givehandle
.fail:  jmp     fail

fn_unlink:                              ; 41
        mov     si, dx
        call    lookup
        jnc     .found
        cmp     ax, E_NET
        jne     .local
        mov     ax, 0x1113
        jmp     netsimple
.local: cmp     ax, E_NOFILE            ; MS-DOS tells wildcards apart here
        jne     .fail
        cmp     byte [canbenew], 0
        jne     .fail
        mov     ax, E_NOPATH
        jmp     short .fail
.found: mov     ax, E_ACCESS
        cmp     byte [isroot], 0
        jne     .fail
        cmp     word [found_dev], 0
        jne     .fail
        test    byte [dentry + 11], 1
        jnz     .fail
        mov     ax, E_NOFILE
        test    byte [dentry + 11], 0x18
        jnz     .fail
        mov     bl, 0x10                ; not open elsewhere (SHARE)
        call    share_probe
        jnc     .remove
        test    byte [xopen], 2         ; as MS-DOS 5: access denied, but
        jnz     .fail                   ; "not found" when INT 24h failed it
        mov     al, E_NOFILE
        jmp     short .fail
.remove:
        call    editentry
        jc      .fail
        mov     byte [es:di], 0xE5
        mov     ax, [dentry + 26]
        call    freechain
        jc      .fail
        jmp     okflush
.fail:  jmp     fail

fn_mkdir:                               ; 39
        mov     si, dx
        call    lookupnew
        jnc     .exists
        cmp     ax, E_NET
        jne     .local
        mov     ax, 0x1103
        jmp     netsimple
.local: or      ax, ax
        jnz     .nopath
        call    freeentry
        jc      .fail
        push    word [dentsec]          ; growing the directory moved on
        push    word [dentsec + 2]
        xor     ax, ax
        call    zerocluster
        pop     word [dentsec + 2]
        pop     word [dentsec]
        jc      .fail
        push    ax
        mov     al, 0x10
        call    blankentry
        pop     word [dentry + 26]
        call    storeentry
        jc      .fail
        mov     ax, [dentry + 26]       ; "." and ".."
        call    clus2sec
        call    getbuf
        jc      .fail
        call    dirty
        xor     di, di
        mov     ax, [dentry + 26]
        mov     bx, '. '
        call    .dot
        mov     ax, [dirclus]
        mov     bx, '..'
        call    .dot
        jmp     okflush
.nopath:
        cmp     ax, E_NOFILE            ; a name no directory can have
        jne     .fail
        inc     ax                      ; E_NOPATH
        jmp     short .fail
.exists:
        mov     ax, E_ACCESS
.fail:  jmp     fail
.dot:   push    ax
        mov     ax, bx
        stosw
        mov     ax, '  '
        mov     cx, 4
        rep     stosw
        stosb
        mov     si, dentry + 11
        mov     cx, 15
        rep     movsb
        pop     ax
        stosw
        xor     ax, ax
        stosw
        stosw
        ret

fn_rmdir:                               ; 3A
        mov     si, dx
        call    lookup
        jnc     .found
        cmp     ax, E_NET
        jne     .nofile
        mov     bx, [lol_cds]           ; a redirector's: not while it is a
        mov     cl, [lastdrive]         ; current directory, by name as
        xor     ch, ch                  ; MS-DOS
.cds:   mov     si, pathbuf
        mov     di, bx
.same:  lodsb
        cmp     al, [di]
        jne     .other
        inc     di
        or      al, al
        jnz     .same
        mov     ax, E_CURDIR
        jmp     .fail
.other: add     bx, CDS_size
        loop    .cds
        mov     ax, 0x1101
        jmp     netsimple
.found:
        mov     ax, E_CURDIR
        cmp     byte [isroot], 0
        jne     .fail
        mov     ax, E_ACCESS
        cmp     word [found_dev], 0
        jne     .fail
        test    byte [dentry + 11], 0x10
        jz      .fail
        call    curdir                  ; not while it is a current one
        mov     ax, E_CURDIR
        je      .fail
        push    word [dentsec]
        push    word [dentsec + 2]
        mov     al, [dentidx]
        push    ax
        mov     ax, [dentry + 26]
        call    dir_open
.next:  call    dir_next
        jc      .end
        mov     al, [es:di]
        cmp     al, 0xE5
        je      .next
        or      al, al
        jz      .empty
        cmp     al, '.'                 ; only . and .. may be there
        jne     .full
        mov     ax, [es:di + 1]
        cmp     ax, '  '
        je      .next
        cmp     ax, '. '
        je      .next
.full:  mov     ax, E_ACCESS
        jmp     short .fail3
.end:   cmp     ax, E_NOMORE
        jne     .fail3
.empty: pop     ax
        mov     [dentidx], al
        pop     word [dentsec + 2]
        pop     word [dentsec]
        jmp     fn_unlink.remove
.fail3: add     sp, 6
        jmp     short .fail
.nofile:
        cmp     ax, E_NOFILE
        jne     .fail
.nopath:
        mov     ax, E_NOPATH
.fail:  jmp     fail

; Is the directory found some drive's current one, or a SUBST's root? ZF if
; so. Keeps all but AX and CX.
curdir: push    bx
        mov     bx, [lol_cds]
        mov     cl, [lastdrive]
        xor     ch, ch
        mov     ax, [dentry + 26]
.next:  cmp     ax, [bx + CDS.clus]
        jne     .skip
        push    ax
        mov     ax, [dpb]
        cmp     ax, [bx + CDS.dpb]
        pop     ax
        je      .out
.skip:  add     bx, CDS_size
        loop    .next
        or      sp, sp                  ; clears ZF
.out:   pop     bx
        ret

fn_rename:                              ; 56: DS:DX to ES:DI
        mov     si, dx
        call    lookup
        jnc     .found
        cmp     ax, E_NET
        jne     .fail
        jmp     netrename
.found:
        mov     ax, E_ACCESS
        cmp     byte [isroot], 0
        jne     .fail
        cmp     word [found_dev], 0
        jne     .fail
        test    byte [dentry + 11], 0x10
        jz      .notdir
        call    curdir
        mov     ax, E_CURDIR
        je      .fail
.notdir:
        test    byte [dentry + 11], 0x10
        jnz     .keep
        mov     bl, 0x10                ; not open elsewhere (SHARE)
        call    share_probe
        jc      .fail
.keep:  push    ds                      ; keep all about the old entry
        pop     es
        mov     si, dentry
        mov     di, rn_entry
        mov     cx, 16
        rep     movsw
        mov     ax, [dentsec]
        mov     [rn_sec], ax
        mov     ax, [dentsec + 2]
        mov     [rn_sec + 2], ax
        mov     al, [dentidx]
        mov     [rn_idx], al
        mov     ax, [dirclus]
        mov     [rn_dir], ax
        mov     ax, [dpb]
        mov     [rn_dpb], ax
        mov     es, [bp + R.es]
        mov     si, [bp + R.di]
        call    lookupnew
        jnc     .exists
        or      ax, ax
        jnz     .fail
        mov     ax, [dpb]
        cmp     ax, [rn_dpb]
        mov     ax, E_DEVICE
        jne     .fail
        mov     ax, [dirclus]
        cmp     ax, [rn_dir]
        je      .same
        test    byte [rn_entry + 11], 0x10      ; ".." would be wrong
        mov     ax, E_ACCESS
        jnz     .fail
        call    freeentry
        jc      .fail
        jmp     short .store
.same:  call    .old
.store: push    ds                      ; old entry, new name
        pop     es
        mov     si, name11
        mov     di, dentry
        mov     cx, 11
        rep     movsb
        mov     si, rn_entry + 11
        mov     cx, 21
        rep     movsb
        call    storeentry
        jc      .fail
        mov     ax, [dirclus]
        cmp     ax, [rn_dir]
        je      .done
        call    .old
        call    editentry
        jc      .fail
        mov     byte [es:di], 0xE5
.done:  jmp     okflush
.exists:
        mov     ax, E_ACCESS
.fail:  jmp     fail
.old:   mov     ax, [rn_sec]
        mov     [dentsec], ax
        mov     ax, [rn_sec + 2]
        mov     [dentsec + 2], ax
        mov     al, [rn_idx]
        mov     [dentidx], al
        ret

; AH=43h AL=01h, after the lookup: attributes CL for dentry
setattr:
        mov     ax, E_ACCESS
        test    cl, 0xD8                ; not for directories and labels
        jnz     .fail
        mov     bl, [dentry + 11]       ; a directory stays one
        and     bl, 0x10
        or      bl, cl
        call    editentry
        jc      .fail
        mov     [es:di + 11], bl
        jmp     okflush
.fail:  jmp     fail
