; SPDX-License-Identifier: GPL-3.0-only
; Built-in device drivers: console, serial, printer, clock and BIOS disks.

; The thunks in data.asm push AX and come here with the driver number in AL.
driver_entry:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        cld
        mov     ds, [cs:dosds]
        lds     bx, [reqptr]            ; DS:BX = request
        mov     es, [cs:dosds]          ; ES = our data
        mov     ah, [bx + REQ.cmd]
        mov     cx, [bx + REQ.count]
        mov     si, .done
        push    si
        mov     si, .drivers
        xor     dx, dx
        mov     dl, al
        and     dl, 0x0F
        add     si, dx
        add     si, dx
        mov     dl, al                  ; DX = the port (COM, LPT)
        shr     dl, 1
        shr     dl, 1
        shr     dl, 1
        shr     dl, 1
        jmp     [cs:si]                 ; returns AX = status bits

.done:  or      ax, 0x0100
        mov     [bx + REQ.status], ax
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        retf
.drivers:
        dw      drv_nul, drv_con, drv_com, drv_lpt, drv_clock, drv_block

drv_nul:
        cmp     ah, 4
        jne     drv_ok
        mov     word [bx + REQ.count], 0
drv_ok: xor     ax, ax
        ret
drv_unknown:
        mov     ax, 0x8003
        ret
drv_busy:
        mov     ax, 0x0200
        ret

; ---- console -----------------------------------------------------------
drv_con:
        cmp     ah, 4
        je      .read
        cmp     ah, 5
        je      .peek
        cmp     ah, 7
        je      .flush
        cmp     ah, 8
        je      .write
        cmp     ah, 9
        je      .write
        jmp     drv_ok
.write: or      cx, cx
        jz      drv_ok
        push    ds                      ; not [reqptr]: INT 29h may call
        push    bx                      ; another of our drivers
        lds     si, [bx + REQ.buf]
.char:  lodsb
        int     0x29
        loop    .char
        pop     bx
        pop     ds
        jmp     drv_ok
.read:  or      cx, cx
        jz      drv_ok
        push    ds
        push    bx
        les     di, [bx + REQ.buf]
        mov     ds, [cs:dosds]
.get:   call    con_key
        stosb
        loop    .get
        pop     bx
        pop     ds
        jmp     drv_ok
.peek:  cmp     byte [es:break_hit], 0
        mov     al, 3
        jne     .have
        mov     al, [es:con_pending]
        cmp     byte [es:con_havepend], 0
        jne     .have
        mov     ah, 1
        call    con_bios
        jz      drv_busy
.have:  mov     [bx + REQ_CHAR], al
        jmp     drv_ok
.flush: mov     word [es:con_pending], 0        ; and con_havepend
        mov     byte [es:break_hit], 0
.more:  mov     ah, 1
        call    con_bios
        jz      drv_ok
        xor     ah, ah
        call    con_bios
        jmp     .more

; INT 16h, AH = 0 or 1. With an enhanced keyboard (40:96h) its calls 10h and
; 11h: F11 and others come from no other. E0h with a scan code is one of its
; keys, 0 as for the old ones.
con_bios:
        push    ds
        push    ax
        xor     ax, ax
        mov     ds, ax
        test    byte [0x496], 0x10
        pop     ax
        pop     ds
        jz      .old
        or      ah, 0x10
        int     0x16
        pushf                           ; ZF: a key waits
        cmp     al, 0xE0
        jne     .ok
        or      ah, ah
        jz      .ok
        xor     al, al
.ok:    popf
        ret
.old:   int     0x16
        ret

; Wait for a key, return its byte in AL. DS = DOS data.
con_key:
        cmp     byte [break_hit], 0
        je      .pend
        mov     byte [break_hit], 0
        mov     al, 3
        ret
.pend:  cmp     byte [con_havepend], 0
        je      .bios
        mov     byte [con_havepend], 0
        mov     al, [con_pending]
        ret
.bios:  xor     ah, ah
        call    con_bios
        or      al, al
        jnz     .ret
        mov     [con_pending], ah       ; extended key: 0, then scan code
        mov     byte [con_havepend], 1
.ret:   ret

int29_entry:                            ; fast console output of AL
        push    ax
        push    bx
        push    si                      ; some BIOSes lose these
        push    di
        push    bp
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        pop     bp
        pop     di
        pop     si
        pop     bx
        pop     ax
        iret

int1b_entry:                            ; Ctrl-Break
        push    ds
        mov     ds, [cs:dosds]
        mov     byte [break_hit], 1
        pop     ds
        iret

; ---- serial and printer ------------------------------------------------
; The BIOS cannot look ahead, so a byte that is there is read and kept until
; asked for: the console on a serial line (CTTY) sees Ctrl-C.
drv_com:                                ; DX = port
        mov     si, dx
        shl     si, 1
        add     si, comahead            ; ES:SI = its byte read ahead
        cmp     ah, 4
        je      .read
        cmp     ah, 5
        je      .peek
        cmp     ah, 7
        je      .flush
        cmp     ah, 8
        je      .write
        cmp     ah, 9
        je      .write
        jmp     drv_ok
.flush: mov     byte [es:si + 1], 0
        jmp     drv_ok
.peek:  call    .ahead
        jc      .busy
        mov     [bx + REQ_CHAR], al
        jmp     drv_ok
.busy:  jmp     drv_busy
.read:  or      cx, cx
        jz      .done
        mov     bp, es
        les     di, [bx + REQ.buf]
.get:   push    es
        mov     es, bp
        call    .ahead
        mov     byte [es:si + 1], 0
        pop     es
        jc      .get
        stosb
        loop    .get
.done:  jmp     drv_ok
.ahead: cmp     byte [es:si + 1], 0     ; AL = the next byte, CF if none
        jne     .have
        mov     ah, 3
        int     0x14
        test    ah, 1
        jz      .none
        mov     ah, 2
        int     0x14
        test    ah, 0x80
        jnz     .none
        mov     [es:si], al
        mov     byte [es:si + 1], 1
.have:  mov     al, [es:si]
        clc
        ret
.none:  stc
        ret
.write: or      cx, cx
        jz      drv_ok
        les     di, [bx + REQ.buf]
.put:   mov     al, [es:di]
        inc     di
        mov     ah, 1
        int     0x14
        test    ah, 0x80                ; timed out: write fault
        jnz     .err
        loop    .put
        jmp     drv_ok
.err:   sub     [bx + REQ.count], cx
        mov     ax, 0x800A
        ret

drv_lpt:                                ; DX = port
        cmp     ah, 8
        je      .write
        cmp     ah, 9
        je      .write
        cmp     ah, 16                  ; output until busy: the BIOS waits
        je      .write
        cmp     ah, 10
        jne     drv_ok
        mov     ah, 2                   ; output status: busy unless the
        int     0x17                    ; printer is free and fine (not the
        xor     ah, 0x80                ; timeout bit: some BIOSes set it
        test    ah, 0xA8                ; for nothing)
        jnz     drv_busy
        jmp     drv_ok
.write: or      cx, cx
        jz      drv_ok
        les     di, [bx + REQ.buf]
.put:   mov     al, [es:di]
        inc     di
        xor     ah, ah
        int     0x17
        test    ah, 0x28                ; I/O error, out of paper
        jnz     .err
        test    ah, 1                   ; timed out? Some BIOSes say so for
        jz      .ok                     ; nothing: then the printer is fine
        mov     ah, 2
        int     0x17
        xor     ah, 0x80
        test    ah, 0xA8
        jnz     .err
.ok:    loop    .put
        jmp     drv_ok
.err:   sub     [bx + REQ.count], cx    ; what got out
        mov     ax, 0x8009
        ret

; ---- clock -------------------------------------------------------------
; The record is: days since 1980 (word), minutes, hours, hundredths, seconds
drv_clock:
        cmp     ah, 4
        je      .read
        cmp     ah, 8
        je      .write
        cmp     ah, 9
        je      .write
        jmp     drv_ok
.read:  les     di, [bx + REQ.buf]
        push    ds
        push    bx
        mov     ds, [cs:dosds]
        xor     ah, ah
        int     0x1A
        xor     ah, ah
        add     [days], ax              ; midnight passed
        mov     ax, [days]
        stosw
        ; hundredths = ticks * 5 + ticks * 32279 / 65536
        mov     si, cx                  ; SI:BX = ticks
        mov     bx, dx
        mov     ax, dx
        mov     cx, 32279
        mul     cx
        mov     bp, dx
        mov     ax, si
        mul     cx
        add     ax, bp
        adc     dx, 0
        mov     cx, 5
.five:  add     ax, bx
        adc     dx, si
        loop    .five
        mov     cx, 6000
        div     cx                      ; AX = minutes, DX = hundredths left
        mov     cl, 60
        div     cl                      ; AL = hours, AH = minutes
        xchg    al, ah
        stosw
        mov     ax, dx
        mov     cl, 100
        div     cl                      ; AL = seconds, AH = hundredths
        xchg    al, ah
        stosw
        pop     bx
        pop     ds
        jmp     drv_ok
.write: push    ds
        push    bx
        lds     si, [bx + REQ.buf]
        lodsw
        mov     es, [cs:dosds]
        mov     [es:days], ax
        lodsw                           ; AL = minutes, AH = hours
        mov     cl, al
        mov     al, 60
        mul     ah
        xor     ch, ch
        add     ax, cx
        mov     cx, 6000
        mul     cx
        mov     cx, ax
        mov     bx, dx                  ; BX:CX = hundredths so far
        lodsw                           ; AL = hundredths, AH = seconds
        mov     dl, al
        mov     al, 100
        mul     ah
        xor     dh, dh
        add     ax, dx
        add     cx, ax
        adc     bx, 0
        ; ticks = hundredths * 11932 / 65536, rounded up so that reading
        ; the time back never gives an earlier one
        mov     ax, cx
        mov     cx, 11932
        mul     cx
        mov     bp, dx
        mov     ax, bx
        mul     cx
        add     ax, bp
        adc     dx, 0
        add     ax, 1
        adc     dx, 0
        cmp     dx, 0x18                ; but before midnight, 1800B0h
        jb      .day
        cmp     ax, 0xB0
        jb      .day
        mov     ax, 0xAF
.day:   mov     cx, dx
        mov     dx, ax
        mov     ah, 1
        int     0x1A
        mov     ah, 4                   ; an AT's battery clock, too
        stc                             ; (an XT's BIOS leaves the carry)
        int     0x1A
        jc      .done
        sub     si, 6
        lodsw
        push    si
        call    days2date               ; CX = year, DH = month, DL = day
        mov     al, dl
        call    tobcd
        mov     dl, al
        mov     al, dh
        call    tobcd
        mov     dh, al
        xchg    ax, cx
        mov     cl, 100
        div     cl
        call    tobcd
        xchg    al, ah
        call    tobcd
        xchg    ax, cx                  ; CH = century, CL = year
        mov     ah, 5
        int     0x1A
        pop     si
        lodsw                           ; AL = minutes, AH = hours
        call    tobcd
        xchg    al, ah
        call    tobcd
        xchg    al, ah
        xchg    ax, cx                  ; CH = hours, CL = minutes
        lodsw
        mov     al, ah                  ; the seconds
        call    tobcd
        mov     dh, al
        mov     dl, 0                   ; (no daylight saving of its own)
        mov     ah, 3
        int     0x1A
.done:  pop     bx
        pop     ds
        jmp     drv_ok

; AL (0 to 99) to BCD; keeps AH, CX
tobcd:  push    cx
        mov     ch, ah
        aam
        mov     cl, 4
        shl     ah, cl
        or      al, ah
        mov     ah, ch
        pop     cx
        ret

; ---- disks -------------------------------------------------------------
; Commands: 1 media check, 2 build BPB, 4 read, 8 and 9 write
drv_block:
        mov     al, UNIT_size
        mul     byte [bx + REQ.unit]
        add     ax, [es:units]
        mov     si, ax                  ; ES:SI = unit
        mov     ah, [bx + REQ.cmd]
        cmp     ah, 1
        je      .media
        cmp     ah, 2
        je      .bpb
        cmp     ah, 4
        je      .read
        cmp     ah, 8
        je      .write
        cmp     ah, 9
        je      .write
        jmp     drv_ok

.media: ; 1 = same disk, 0 = cannot tell
        mov     byte [bx + REQ.media + 1], 1
        mov     dl, [es:si + UNIT.bios]
        cmp     dl, 0x80
        jae     .ok
        push    bx                      ; a drive with a change line says so,
        push    dx                      ; as MS-DOS asks it: Windows 3.0's
        push    si                      ; Setup reads the drive all the time
        push    es                      ; while it asks for the next disk
        push    ds
        mov     ah, 0x15
        int     0x13
        pop     ds
        pop     es
        pop     si
        pop     dx
        push    dx
        push    si
        push    es
        push    ds
        mov     al, 0xFF                ; not known: by the clock
        jc      .line
        cmp     ah, 2
        jne     .line
        mov     ah, 0x16
        int     0x13
        mov     al, 1
        jnc     .line                   ; not changed
        mov     al, 0
        cmp     ah, 6                   ; changed; else (no disk) by the clock
        je      .line
        mov     al, 0xFF
.line:  pop     ds
        pop     es
        pop     si
        pop     dx
        pop     bx
        cmp     al, 0xFF
        je      .clock
        mov     [bx + REQ.media + 1], al
        jmp     short .ok
.clock: call    disk_clock              ; no disk is swapped within 2 seconds
        sub     ax, [es:si + UNIT.ticks]
        cmp     ax, 36
        jb      .ok
        mov     byte [bx + REQ.media + 1], 0
.ok:    jmp     drv_ok

.bpb:   ; read the boot sector to the caller's buffer, learn the geometry
        push    ds
        push    bx
        les     di, [bx + REQ.buf]
        mov     ds, [cs:dosds]
        mov     word [si + UNIT.spt], 1 ; sector 1 is all we need
        mov     word [si + UNIT.heads], 1
        cmp     byte [si + UNIT.bios], 0x80
        jb      .floppy
        push    es
        push    di
        push    si
        mov     dl, [si + UNIT.bios]    ; the disk's real geometry
        mov     ah, 8
        int     0x13
        pop     si
        pop     di
        pop     es
        mov     ds, [cs:dosds]
        mov     al, 0x80
        jc      .bpbfail
        and     cx, 0x3F
        mov     [si + UNIT.spt], cx
        mov     dl, dh
        xor     dh, dh
        inc     dx
        mov     [si + UNIT.heads], dx
.floppy:
        xor     ax, ax
        xor     dx, dx
        mov     cx, 1
        mov     bp, 0x0201
        call    disk_xfer
        jc      .bpbfail
        cmp     word [es:di + 11], 512
        jne     .nobpb
        cmp     byte [es:di + 13], 0
        je      .nobpb
        cmp     byte [es:di + 16], 0
        je      .nobpb
.hasbpb:
        cmp     byte [si + UNIT.bios], 0x80
        jae     .known
        mov     ax, [es:di + 24]
        mov     [si + UNIT.spt], ax
        mov     ax, [es:di + 26]
        mov     [si + UNIT.heads], ax
.known: cmp     word [si + UNIT.spt], 0 ; a BPB to divide by
        je      .unknown
        cmp     word [si + UNIT.heads], 0
        je      .unknown
        pop     bx
        pop     ds
        jmp     drv_ok
.nobpb: ; disks from DOS 1 say what they are in the first byte of the FAT
        cmp     byte [si + UNIT.bios], 0x80
        jae     .unknown
        mov     word [si + UNIT.spt], 8
        mov     ax, 1
        xor     dx, dx
        mov     cx, ax
        mov     bp, 0x0201
        call    disk_xfer
        jc      .bpbfail
        mov     al, [es:di]
        cmp     word [es:di + 1], 0xFFFF
        jne     .unknown
        push    si
        mov     si, oldbpbs - OLDBPB
        mov     cx, 4
.old:   add     si, OLDBPB
        cmp     al, [cs:si + 10]
        loopne  .old
        jne     .notold
        push    di                      ; as if it had been in the boot sector
        mov     cx, 256
        xor     ax, ax
        rep     stosw
        pop     di
        push    di
        add     di, 11
        mov     cx, OLDBPB
.put:   cs lodsb
        stosb
        loop    .put
        pop     di
        pop     si
        jmp     .hasbpb
.notold:
        pop     si
.unknown:
        mov     al, 7                   ; unknown media
.bpbfail:
        pop     bx
        pop     ds
        jmp     short .error

.read:  mov     bp, 0x0200
        jmp     short .rw
.write: mov     bp, 0x0300
.rw:    push    ds
        push    bx
        mov     ax, [bx + REQ.sector]
        xor     dx, dx
        cmp     ax, 0xFFFF
        jne     .small
        mov     ax, [bx + REQ.bigsec]
        mov     dx, [bx + REQ.bigsec + 2]
.small: les     di, [bx + REQ.buf]
        mov     ds, [cs:dosds]
        jcxz    .rwok
        mov     bx, [si + UNIT.size]    ; a partition: nothing past its end
        or      bx, [si + UNIT.size + 2]
        jz      .part
        push    ax
        push    dx
        add     ax, cx                  ; last sector < size
        adc     dx, 0
        sub     ax, 1
        sbb     dx, 0
        sub     ax, [si + UNIT.size]
        sbb     dx, [si + UNIT.size + 2]
        pop     dx
        pop     ax
        jc      .part
        mov     al, 8                   ; sector not found
        jmp     short .rwfail
.part:  call    disk_part               ; as much as fits one BIOS call
        jc      .rwfail
        jnz     .part
.rwok:  pop     bx
        pop     ds
        jmp     drv_ok
.rwfail:
        pop     bx
        pop     ds
.error: ; AL = DOS error code
        mov     ah, 0x80
        ret

%macro oldbpb 7 ; cluster size, root entries, sectors, media, FAT size, track, heads
        dw      512
        db      %1
        dw      1
        db      2
        dw      %2, %3
        db      %4
        dw      %5, %6, %7
%endmacro
oldbpbs:
        oldbpb  1, 64, 320, 0xFE, 1, 8, 1       ; 160 KB
        oldbpb  2, 112, 640, 0xFF, 1, 8, 2      ; 320 KB
        oldbpb  1, 64, 360, 0xFC, 2, 9, 1       ; 180 KB
        oldbpb  2, 112, 720, 0xFD, 2, 9, 2      ; 360 KB
OLDBPB  equ     ($ - oldbpbs) / 4

; Transfer part of CX sectors from DX:AX to ES:DI, BP = BIOS command. Returns
; the rest in the same registers, ZF set when nothing is left.
disk_part:
        push    cx
        ; sectors up to the end of the track
        push    dx
        push    ax
        add     ax, [si + UNIT.hidden]
        adc     dx, [si + UNIT.hidden + 2]
        mov     bx, ax
        mov     ax, dx
        xor     dx, dx
        div     word [si + UNIT.spt]
        mov     ax, bx
        div     word [si + UNIT.spt]
        mov     bx, [si + UNIT.spt]
        sub     bx, dx
        pop     ax
        pop     dx
        cmp     cx, bx
        jbe     .track
        mov     cx, bx
.track: ; sectors up to the next 64 KB boundary: DMA cannot cross it
        push    ax
        push    cx
        mov     ax, es
        mov     cl, 4
        shl     ax, cl
        add     ax, di
        neg     ax                      ; bytes left, 0 = all 64 KB
        pop     cx
        jz      .dma
        mov     bl, ah
        shr     bl, 1
        xor     bh, bh                  ; whole sectors left
        or      bx, bx
        jz      .bounce
        cmp     cx, bx
        jbe     .dma
        mov     cx, bx
.dma:   pop     ax
        mov     bx, bp
        mov     bl, cl
        xchg    bx, bp
        call    disk_xfer
        mov     bp, bx
        jc      .fail
.moved: mov     bx, cx                  ; BX = sectors done
        add     ax, bx
        adc     dx, 0
        push    ax
        push    cx
        mov     cl, 5
        shl     bx, cl                  ; in paragraphs
        mov     ax, es
        add     ax, bx
        mov     es, ax
        pop     bx
        pop     ax
        pop     cx
        sub     cx, bx                  ; ZF set at the end
        clc                             ; keeps ZF
        ret
.fail:  pop     cx
        stc
        ret

.bounce:
        pop     ax
        mov     cx, 1
        push    es
        push    di
        test    bp, 0x0100
        jz      .bread
        call    .copy_out
.bread: push    ds
        pop     es
        mov     di, bounce
        mov     bx, bp
        mov     bl, 1
        xchg    bx, bp
        call    disk_xfer
        mov     bp, bx
        pop     di
        pop     es
        jc      .fail
        test    bp, 0x0100
        jnz     .moved
        push    si
        push    di
        push    cx
        mov     si, bounce
        mov     cx, 256
        rep     movsw
        pop     cx
        pop     di
        pop     si
        jmp     .moved
.copy_out:
        push    si
        push    di
        push    cx
        push    ds
        push    es
        push    ds
        push    es
        pop     ds
        pop     es
        mov     si, di
        mov     di, bounce
        mov     cx, 256
        rep     movsw
        pop     es
        pop     ds
        pop     cx
        pop     di
        pop     si
        ret

; One BIOS transfer within a track: BP = AX for INT 13h, sector DX:AX of unit
; SI, buffer ES:DI. Retries. Carry and AL = DOS error on failure. Otherwise
; keeps all registers.
disk_xfer:
        push    ax
        push    bx
        push    cx
        push    dx
        add     ax, [si + UNIT.hidden]
        adc     dx, [si + UNIT.hidden + 2]
        mov     bx, ax
        mov     ax, dx
        xor     dx, dx
        div     word [si + UNIT.spt]
        mov     cx, ax
        mov     ax, bx
        div     word [si + UNIT.spt]    ; CX:AX = track, DX = sector - 1
        mov     bx, dx
        mov     dx, cx
        cmp     dx, [si + UNIT.heads]   ; no cylinder beyond 1023 and none
        jae     .far                    ; that DIV cannot give
        div     word [si + UNIT.heads]  ; AX = cylinder, DX = head
        cmp     ax, 1024
        jae     .far
        mov     ch, al
        mov     cl, ah
        ror     cl, 1
        ror     cl, 1
        inc     bx
        or      cl, bl
        mov     dh, dl
        mov     dl, [si + UNIT.bios]
        mov     bx, di
        mov     al, [si + UNIT.spt]     ; the controller must know how long
        mov     [dpt + 4], al           ; a track is
        mov     byte [io_tries], 5
.try:   mov     ax, bp
        push    si
        push    di
        push    bp
        push    ds
        stc
        int     0x13
        sti
        pop     ds
        pop     bp
        pop     di
        pop     si
        jnc     .ok
        push    ax
        xor     ah, ah
        int     0x13
        pop     ax
        dec     byte [io_tries]
        jnz     .try
        mov     al, 2                   ; not ready
        cmp     ah, 0x80
        je      .err
        mov     al, 0                   ; write protected
        cmp     ah, 3
        je      .err
        mov     al, 8                   ; sector not found
        cmp     ah, 4
        je      .err
        mov     al, 4                   ; data error
        cmp     ah, 0x10
        je      .err
        mov     al, 12                  ; general failure
        db      0x3D                    ; cmp ax, imm16: skips the next
.far:   mov     al, 8                   ; out of reach: sector not found
.err:   pop     dx
        pop     cx
        pop     bx
        add     sp, 2                   ; AX carries the error
        stc
        ret
.ok:    call    disk_clock
        mov     [si + UNIT.ticks], ax
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        clc
        ret

disk_clock:                             ; AX = low word of the tick count
        push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:0x46C]
        pop     es
        ret
