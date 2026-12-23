; SPDX-License-Identifier: GPL-3.0-only
; Drives, sector buffers and critical errors.

; Make drive AL (0 = A:) current in [dpb], noticing disk changes.
; Carry and AX = E_DRIVE if there is no such drive, or the INT 24h failure.
select: push    bx
        push    cx
        push    dx
        push    di
        push    es
        mov     ah, 0
        cmp     al, [slots]
        jae     .none
        mov     bl, DPB_size
        mov     bh, al
        mul     bl
        add     ax, [dpbs]
        mov     di, ax
        mov     al, UNIT_size
        mul     bh
        mov     bx, ax
        add     bx, [units]
        cmp     byte [bx + UNIT.bios], 0xFF
        je      .none
        mov     [dpb], di
.check: cmp     byte [di + DPB.stale], 0
        jne     .mount
        mov     byte [ioreq + REQ.cmd], 1
        call    diskreq
        cmp     byte [ioreq + REQ.media + 1], 1
        je      .good
.mount: call    mount
        jc      .out
.good:  clc
        jmp     short .out
.none:  mov     ax, E_DRIVE
        stc
.out:   pop     es
        pop     di
        pop     dx
        pop     cx
        pop     bx
        ret

; Make sure that the disk of [dpb] is in, as select does. For file I/O,
; whose handles name the DPB. Carry and AX on failure.
checkdpb:
        push    bx
        push    cx
        push    dx
        push    di
        push    es
        mov     di, [dpb]
        jmp     select.check

; Does anything wait for the disk of DPB DI: changed buffers, open files?
; ZF clear if so. Keeps all registers.
pending:
        push    ax
        push    bx
        mov     al, [di + DPB.drive]
        mov     ah, 1                   ; drive and "changed"
        mov     bx, [bufs]
.dirty: cmp     [bx], ax
        je      .yes
        add     bx, 8
        cmp     bx, [bufs_end]
        jb      .dirty
        call    busy                    ; an open file
        jmp     short .out
.yes:   or      sp, sp                  ; clears ZF
.out:   pop     bx
        pop     ax
        ret

; Carry and AX = E_DRIVE if there is no drive AL (0 = A:). Keeps all else.
drvexists:
        cmp     al, [slots]
        jae     .none
        push    ax
        push    bx
        mov     ah, UNIT_size
        mul     ah
        mov     bx, ax
        add     bx, [units]
        cmp     byte [bx + UNIT.bios], 0xFF
        pop     bx
        pop     ax
        je      .none
        clc
        ret
.none:  mov     ax, E_DRIVE
        stc
        ret

; Drive AL (0 = A:) as a program names it, through ASSIGN and SUBST: AL =
; the drive whose disk holds it, AH = the drive whose current directory it
; has, BX = that one's CDS. Carry and AX = E_DRIVE if there is no such drive,
; or it is JOINed to a directory. A redirector's drive (net.asm): [netdrv]
; = 1 and AL = FF, no disk of ours, so that the calls that do not know them
; fail.
logdrv: mov     byte [netdrv], 0
        cmp     al, [lastdrive]
        jae     drvexists.none
        call    cdsptr
        mov     ah, al
        test    byte [bx + CDS.attr + 1], 0x80
        jnz     .net                    ; CDS.assign is the redirector's there
        mov     ah, [bx + CDS.assign]
        or      ah, ah
        jz      .own
        mov     al, ah
        dec     ax
        cmp     al, [lastdrive]
        jae     drvexists.none
        call    cdsptr
.own:   mov     ah, al
        mov     al, [bx + CDS.attr + 1]
        test    al, 0x80                ; a network drive
        jnz     .net
        test    al, 0x20                ; JOINed
        jnz     drvexists.none
        test    al, 0x50                ; a disk or a SUBST
        jz      drvexists.none
        mov     al, [bx + CDS.path]
        sub     al, 'A'
        ret                             ; (no carry: a letter)
.net:   inc     byte [netdrv]
        mov     al, 0xFF
        clc
        ret

; Send ioreq to the driver of [dpb]. AX = status, carry on error.
diskreq:
        push    bx
        push    dx
        push    si
        mov     si, [dpb]
        call    swapdisk
        mov     al, [si + DPB.unit]
        mov     [ioreq + REQ.unit], al
        cmp     byte [ioreq + REQ.cmd], 2
        ja      .nomedia                ; a driver may want to know the old one
        mov     al, [si + DPB.media]
        mov     [ioreq + REQ.media], al
.nomedia:
        mov     byte [ioreq + REQ.len], REQ_size
        mov     word [ioreq + REQ.status], 0
        mov     dx, [si + DPB.dev + 2]
        mov     si, [si + DPB.dev]
        mov     bx, ioreq
        call    calldev
        pop     si
        pop     dx
        pop     bx
        mov     ax, [ioreq + REQ.status]
        test    ah, 0x80
        jz      .ok
        stc
.ok:    ret

; Is drive AL (0 = A:) one of two names for the only floppy drive? ZF if so.
; Keeps all but BX.
shared: cmp     al, 1
        ja      .no
        mov     bx, [units]
        cmp     byte [bx + UNIT.bios], 0
        jne     .ret
        cmp     byte [bx + UNIT_size + UNIT.bios], 0
.ret:   ret
.no:    or      al, al                  ; not 0 here: clears ZF
        ret

; With one floppy drive for A: and B:, the right diskette must be in before
; the drive of DPB SI is used: write what belongs to the other one, then ask.
; The drive that is in is noted at 0000:0504, as in MS-DOS. Keeps all but AX.
swapdisk:
        mov     al, [si + DPB.drive]
        push    bx
        call    shared
        jne     .ret
        push    cx
        push    si
        push    es
        xor     bx, bx
        mov     es, bx
        cmp     al, [es:0x504]
        je      .out
        push    word [dpb]              ; we are in the middle of a request
        mov     si, ioreq
        mov     cx, REQ_size / 2
.save:  push    word [si]
        inc     si
        inc     si
        loop    .save
        xor     al, 1                   ; what belongs to the other diskette
        mov     bx, [bufs]
.flush: cmp     [bx], al
        jne     .clean
        push    ax                      ; what fails stays changed, to be
        call    flushbuf                ; written when the diskette is back
        pop     ax
.clean: add     bx, 8
        cmp     bx, [bufs_end]
        jb      .flush
        xor     al, 1
        push    ax                      ; may a shell ask instead?
        xor     cx, cx
        mov     dh, 0
        mov     dl, al
        mov     ax, 0x4A00
        push    es
        int     0x2F
        pop     es
        pop     ax
        inc     cx
        jz      .asked
        add     al, 'A'
        mov     [msg_swapletter], al
        sub     al, 'A'
        mov     si, msg_swap
.say:   push    ax
        lodsb
        or      al, al
        jz      .said
        int     0x29
        pop     ax
        jmp     .say
.said:  xor     ah, ah
        int     0x16
        pop     ax
.asked: mov     [es:0x504], al
        mov     ah, UNIT_size           ; let the media check doubt
        mul     ah
        mov     bx, ax
        add     bx, [units]
        call    disk_clock
        sub     ax, 1000
        mov     [bx + UNIT.ticks], ax
        mov     si, ioreq + REQ_size
        mov     cx, REQ_size / 2
.restore:
        dec     si
        dec     si
        pop     word [si]
        loop    .restore
        pop     word [dpb]
.out:   pop     es
        pop     si
        pop     cx
.ret:   pop     bx
        ret

; Read the boot sector of [dpb]. If it is another disk than before, forget
; the buffers and fill in the DPB.
mount:
.again: mov     bx, 0xFFFF              ; a free buffer to read into
        mov     cx, bx
        call    newbuf                  ; ES = data, BX = entry
        mov     di, [dpb]
        call    oldstyle
        mov     byte [ioreq + REQ.cmd], 2
        mov     word [ioreq + REQ.buf], 0
        mov     [ioreq + REQ.buf + 2], es
        mov     word [ioreq + REQ.count], 1
        call    diskreq
        jnc     .read
.error: xor     cx, cx                  ; report sector 0
        xor     dx, dx
        call    critical                ; AL = error
        jnc     .again
        mov     byte [di + DPB.stale], 0xFF
        ret
.read:  mov     al, UNIT_size           ; same serial, same disk
        mul     byte [di + DPB.drive]
        xchg    ax, bx
        add     bx, [units]
        cmp     byte [bx + UNIT.bios], FOREIGN
        jne     .ours
        push    ds                      ; loaded drivers return a pointer to
        push    si                      ; the parameters
        push    di
        lds     si, [ioreq + REQ.count]
        mov     di, 11
        mov     cx, 25
        rep     movsb
        mov     byte [es:0x26], 0       ; no serial number
        pop     di
        pop     si
        pop     ds
.ours:
        mov     ax, [es:0x27]
        mov     dx, [es:0x29]
        cmp     byte [di + DPB.stale], 0
        jne     .new
        call    pending                 ; nothing for the old disk: read it
        jz      .new                    ; anew, as MS-DOS: a copy may have the
                                        ; same serial number
        cmp     byte [es:0x26], 0x29    ; no serial number: cannot tell, so
        jne     .ok                     ; take it for the same disk
        cmp     ax, [bx + UNIT.serial]
        jne     .wrong
        cmp     dx, [bx + UNIT.serial + 2]
        je      .ok
.wrong: mov     al, 0x0F                ; invalid disk change: until the
        xor     cx, cx                  ; right one is back, or Fail
        xor     dx, dx
        call    critical
        jnc     .again
        ret
.new:   mov     [bx + UNIT.serial], ax
        mov     [bx + UNIT.serial + 2], dx
        call    dropbufs
        mov     cl, [es:13]             ; a BPB that makes no sense: unknown
        mov     al, cl                  ; media
        dec     al
        js      .bad                    ; 0 or more than 128 per cluster
        test    al, cl
        jnz     .bad                    ; not a power of two
        cmp     word [es:11], 512
        jne     .bad
        cmp     byte [es:16], 0
        je      .bad
        cmp     word [es:22], 0
        jne     .good
.bad:   mov     al, 7
        jmp     .error
.good:  mov     word [di + DPB.bps], 512
        mov     [di + DPB.spcmask], al
        mov     al, -1
.log:   inc     al
        shr     cl, 1
        jnc     .log
        mov     [di + DPB.shift], al
        mov     ax, [es:14]
        mov     [di + DPB.reserved], ax
        mov     cx, ax
        mov     al, [es:16]
        mov     [di + DPB.fats], al
        xor     ah, ah
        mov     dx, [es:22]
        mov     [di + DPB.spf], dx
        mul     dx
        add     ax, cx
        mov     [di + DPB.root], ax
        mov     dx, [es:17]
        mov     [di + DPB.rootents], dx
        add     dx, 15                  ; a part sector is a whole one
        rcr     dx, 1
        mov     cl, 3
        shr     dx, cl
        add     ax, dx
        mov     [di + DPB.data], ax
        mov     bx, ax
        mov     al, [es:21]
        mov     [di + DPB.media], al
        mov     ax, [es:19]             ; clusters = (total - data) / size
        xor     dx, dx
        or      ax, ax
        jnz     .total
        mov     ax, [es:32]
        mov     dx, [es:34]
.total: sub     ax, bx
        sbb     dx, 0
        jc      .bad                    ; no room for data
        mov     cl, [di + DPB.shift]
        xor     ch, ch
        jcxz    .noshift
.shift: shr     dx, 1
        rcr     ax, 1
        loop    .shift
.noshift:
        or      dx, dx                  ; clusters past FFF6h cannot be
        jnz     .most                   ; named in a FAT
        cmp     ax, 0xFFF5
        jbe     .count
.most:  mov     ax, 0xFFF5
.count: inc     ax
        mov     [di + DPB.maxclus], ax
        mov     word [di + DPB.hint], 2
        mov     word [di + DPB.free], 0xFFFF
        mov     byte [di + DPB.stale], 0
.ok:    clc
        ret

; ---- buffers -----------------------------------------------------------
; The table at [bufs] holds drive (FF = free), sector and time of last use; data
; of entry n is at segment [buf_seg] + n * 32. With BUFFERS=n,,HMA the entries
; from [bufs_low] on have theirs at [far_seg]:[far_off] + n * 512, in the HMA,
; where ES:0 cannot point: they are a second level. getbuf swaps one of them
; with a buffer here before it is used.

; Get sector DX:AX of [dpb]. Returns ES:0 = data; carry and AX on failure.
; Keeps all other registers.
getbuf: push    bx
        push    cx
        push    si
        push    di
        mov     di, [dpb]
        mov     cl, [di + DPB.drive]
        mov     bx, [bufs]
.find:  cmp     cl, [bx]
        jne     .next
        cmp     ax, [bx + 2]
        jne     .next
        cmp     dx, [bx + 4]
        je      .hit
.next:  add     bx, 8
        cmp     bx, [bufs_end]
        jb      .find
        push    ax
        call    newbuf
        pop     ax
        push    di
        xor     di, di
        mov     cx, 1
        call    diskread
        pop     di
        jc      .out
        mov     [bx + 2], ax
        mov     [bx + 4], dx
        mov     al, [di + DPB.drive]
        mov     [bx], al
        mov     ax, [bx + 2]
        jmp     short .ok
.hit:   push    ax
        cmp     bx, [bufs_low]
        jb      .here
        mov     si, bx                  ; from the second level: swapped
        mov     di, [bufs_low]          ; with the oldest here
        mov     bx, [bufs]
        call    lru
        call    swapbuf
.here:  call    touch
        pop     ax
.ok:    clc
.out:   pop     di
        pop     si
        pop     cx
        pop     bx
        ret

; Take the least recently used buffer. Returns BX = entry, ES = data. What
; it held goes to the second level, if there is one, and what was oldest
; there is written.
newbuf: push    si
        push    di
        mov     bx, [bufs]
        mov     di, [bufs_low]
        call    lru
        cmp     byte [bx], 0xFF
        je      .take
        mov     di, [bufs_end]
        cmp     di, [bufs_low]
        je      .take
        push    bx
        mov     bx, [bufs_low]
        call    lru
        mov     si, bx
        pop     bx
        call    swapbuf
.take:  pop     di
        pop     si
        call    flushbuf
        mov     word [bx], 0x00FF       ; free, unchanged
touch:  inc     word [buf_clock]
        mov     ax, [buf_clock]
        mov     [bx + 6], ax
        mov     ax, bx
        sub     ax, [bufs]
        shl     ax, 1                   ; entry * 8 * 4 = paragraphs
        shl     ax, 1
        add     ax, [buf_seg]
        mov     es, ax
        ret

; BX = the least recently used entry from BX to DI, a free one first. Keeps
; all else.
lru:    push    ax
        push    cx
        push    si
        mov     si, bx
        xor     cx, cx                  ; greatest age so far
.next:  cmp     byte [si], 0xFF
        je      .free
        mov     ax, [buf_clock]
        sub     ax, [si + 6]
        cmp     ax, cx
        jb      .young
        mov     cx, ax
        mov     bx, si
.young: add     si, 8
        cmp     si, di
        jb      .next
        jmp     short .out
.free:  mov     bx, si
.out:   pop     si
        pop     cx
        pop     ax
        ret

; Swap entry BX, here, with SI of the second level: table and data. Keeps
; all registers and flags.
swapbuf:
        pushf
        push    ax
        push    cx
        push    si
        push    di
        push    ds
        push    es
        mov     di, bx
        mov     cx, 4
.table: mov     ax, [di]
        xchg    ax, [si]
        mov     [di], ax
        inc     di
        inc     di
        inc     si
        inc     si
        loop    .table
        sub     si, 8
        mov     ax, si                  ; ES:DI = the data there
        sub     ax, [bufs_low]
        mov     cl, 6
        shl     ax, cl
        add     ax, [far_off]
        mov     di, ax
        mov     es, [far_seg]
        mov     ax, bx                  ; DS:SI = here
        sub     ax, [bufs]
        shl     ax, 1
        shl     ax, 1
        add     ax, [buf_seg]
        mov     ds, ax
        xor     si, si
        mov     cx, 256
.data:  lodsw
        xchg    ax, [es:di]
        mov     [si - 2], ax
        inc     di
        inc     di
        loop    .data
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     cx
        pop     ax
        popf
        ret

; Forget the buffers of drive DI = DPB
dropbufs:
        push    ax
        push    bx
        mov     word [fcbsft + SFT.dev], 0      ; nor what an FCB remembers
        mov     al, [di + DPB.drive]
        mov     bx, [bufs]
.next:  cmp     [bx], al
        jne     .keep
        mov     byte [bx], 0xFF
.keep:  add     bx, 8
        cmp     bx, [bufs_end]
        jb      .next
        pop     bx
        pop     ax
        ret

; Read CX sectors from DX:AX of [dpb] to ES:DI. Carry and AX on failure.
; Keeps all other registers.
diskread:
        mov     byte [ioreq + REQ.cmd], 4
diskio: push    ax
.again: call    setsector
        mov     [ioreq + REQ.count], cx
        mov     [ioreq + REQ.buf], di
        mov     [ioreq + REQ.buf + 2], es
        call    diskreq
        jc      .err
.done:  pop     ax
        ret
.err:   cmp     byte [ioreq + REQ.cmd], 4
        jne     .ask
        cmp     cx, 1
        ja      .split
        or      dx, dx                  ; a sector of a FAT but the last:
        jnz     .ask                    ; the same one of the next FAT
        push    si
        push    ax
        mov     si, [dpb]
        mov     ax, [ioreq + REQ.bigsec]
        cmp     ax, [si + DPB.reserved]
        jb      .nofat
        add     ax, [si + DPB.spf]
        cmp     ax, [si + DPB.root]
        jae     .nofat
        pop     si                      ; (the error)
        pop     si
        jmp     .again
.nofat: pop     ax
        pop     si
.ask:   call    critical
        jc      .fail
        jnz     .done                   ; ignored
        pop     ax                      ; try the same again
        push    ax
        jmp     .again
.fail:  inc     sp
        inc     sp
        stc
        ret
.split: ; LionsDOS: a read of several sectors that fails is done again one
        ; sector at a time, so a bad sector costs no more than itself
        pop     ax
        push    ax
        push    cx
        push    dx
        push    es
.each:  push    cx
        mov     cx, 1
        call    diskread
        pop     cx
        jc      .lost
        add     ax, 1
        adc     dx, 0
        push    ax
        mov     ax, es
        add     ax, 512 / 16
        mov     es, ax
        pop     ax
        loop    .each
        clc
.lost:  pop     es
        pop     dx
        pop     cx
        jc      .fail
        jmp     .done

; Drivers without the "not IBM format" bit may look at the first sector of the
; FAT to tell the kind of disk. For ours it is the boot sector anyway.
; Reads that for the mount of DI = [dpb], to ES:0. Keeps all but AX.
oldstyle:
        push    es
        push    si
        les     si, [di + DPB.dev]
        mov     ax, es
        test    byte [es:si + 5], 0x20
        pop     si
        pop     es
        jnz     .ret
        push    dx
        mov     dx, ds
        cmp     ax, dx                  ; one of ours?
        je      .done
        xor     dx, dx
        mov     ax, [di + DPB.reserved]
        call    setsector
        mov     word [ioreq + REQ.buf], dx
        mov     [ioreq + REQ.buf + 2], es
        mov     word [ioreq + REQ.count], 1
        mov     byte [ioreq + REQ.cmd], 4
        call    diskreq                 ; errors show up again soon
.done:  pop     dx
.ret:   ret

; Sector number DX:AX into ioreq, the way the driver of [dpb] wants it
setsector:
        push    es
        push    si
        mov     [ioreq + REQ.bigsec], ax
        mov     [ioreq + REQ.bigsec + 2], dx
        mov     word [ioreq + REQ.sector], 0xFFFF
        mov     si, [dpb]
        les     si, [si + DPB.dev]
        test    byte [es:si + 4], 2     ; knows 32-bit numbers?
        jnz     .ret
        mov     [ioreq + REQ.sector], ax
.ret:   pop     si
        pop     es
        ret

; Disk error AL on [dpb] with [ioreq]: ask INT 24h. Carry clear: zero =
; retry, else ignore; carry set and AX = E_FAIL24 = fail. Does not return if
; the program is to be ended.
critical:
        xor     ah, ah                  ; what INT 24h may answer: from ioreq
crit_ah:                                ; AH = that (sharing errors)
        cmp     byte [criterr], 0       ; already inside a handler
        jne     .fail
        test    byte [xopen], 2         ; AX=6C00h or SHARE: no INT 24h
        jnz     .fail
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    es
        push    word [ioreq + REQ.cmd]
        mov     bl, ah
        xor     ah, ah
        mov     di, ax                  ; DI = error
        add     ax, 19
        mov     [errcode], ax
        mov     word [erraction], 0x0B07 ; media, retry after intervention
        mov     byte [errlocus], 2      ; block device
        mov     si, [dpb]
        mov     al, [si + DPB.drive]
        mov     [errdrive], al
        mov     ah, bl
        or      ah, ah
        jz      .disk
        mov     di, 12                  ; as MS-DOS: "general failure"
        mov     word [erraction], 0x0A02 ; locked, retry later
        jmp     short .area
.disk:  mov     ah, 0x18                ; may retry or fail
        mov     cl, [ioreq + REQ.cmd]
        cmp     cl, 4
        jb      .area                   ; the boot sector, to mount
        cmp     cl, 8
        jb      .reading
        inc     ah                      ; writing
.reading:
        mov     dx, [ioreq + REQ.bigsec]
        cmp     word [ioreq + REQ.bigsec + 2], 0
        jne     .data
        cmp     dx, [si + DPB.reserved]
        jb      .area
        add     ah, 2                   ; a FAT
        cmp     dx, [si + DPB.root]
        jb      .area
        add     ah, 2                   ; the root directory
        cmp     dx, [si + DPB.data]
        jb      .area
.data:  or      ah, 0x26                ; file data: may be ignored too
.area:  mov     [critok], ah
        mov     bp, [si + DPB.dev + 2]
        mov     si, [si + DPB.dev]
        ; the handler runs on the caller's stack, below the saved registers
        mov     byte [criterr], 1
        dec     byte [indos]
        push    word [user_sp]
        push    word [user_ss]
        mov     [sp24], sp
        cli
        mov     bx, [user_sp]
        mov     ss, [user_ss]
        mov     sp, bx
        sti
        int     0x24
        cli
        mov     ds, [cs:dosds]
        mov     bx, ds
        mov     ss, bx
        mov     sp, [sp24]
        sti
        cld
        pop     word [user_ss]
        pop     word [user_sp]
        mov     byte [criterr], 0
        inc     byte [indos]
        pop     word [ioreq + REQ.cmd]
        pop     es
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        cmp     al, 1
        je      .retry
        cmp     al, 2
        je      .abort
        or      al, al
        jnz     .fail
        test    byte [critok], 0x20
        jz      .fail                   ; may not be ignored: fail
        or      sp, sp                  ; ignore: not zero, no carry
        ret
.abort: mov     byte [retcode + 1], 2
        jmp     terminate
.retry: cmp     al, al                  ; zero, no carry
        ret
.fail:  mov     ax, E_FAIL24
        stc
        ret

int24_default:                          ; nobody to ask: fail the call
        mov     al, 3
        iret
