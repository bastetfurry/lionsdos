; SPDX-License-Identifier: GPL-3.0-only
; ATAPI.KMD: an IDE (ATAPI) CD-ROM drive as the CD-ROM device MSCDEX wants,
; in place of a vendor's driver such as OAKCDROM.SYS. A kernel module
; (docs/MODULES.md), for a 186 or later; assembled with -DI8086 it is
; ATA8086.KMD, for any PC, a little slower (no REP INSW) and bigger:
;
;   MODULE=ATAPI.KMD [/D:name] [/P:n]
;
; /D: the device's name, the one CDEX or MSCDEX is given with its own /D:
; (LDCDEX).
; /P: the drive: 0 primary master, 1 primary slave, 2 secondary master, 3
; secondary slave. Without it every CD-ROM drive there is, in that order,
; each a unit of the device (MSCDEX gives each a drive letter).
;
; The device is as Microsoft's "CD-ROM Extensions" specify for a CD-ROM
; driver: IOCTL input and output, open and close, read long (cooked sectors
; of 2048 bytes; raw ones are refused), prefetch and seek, play, stop and
; resume audio. The drive gets ATAPI packets in PIO, polled, with the BIOS
; clock for timeouts; its interrupts go to the BIOS, which only acknowledges
; them. A disc change shows as "unit attention": the command is sent again,
; and IOCTL input 9 says the disc changed.
;
; It cannot be unloaded: MSCDEX keeps pointing at it.
%ifdef I8086
        cpu     8086
%define NAME 'ATA8086'
%else
        cpu     186
%define NAME 'ATAPI'
%endif
        org     0

%include "kmd.inc"

        kmd     NAME, init, 0, dev

; OP REG, N: shift or rotate by N, through CL on an 8086
%macro sh 3
%ifdef I8086
        mov     cl, %3
        %1      %2, cl
%else
        %1      %2, %3
%endif
%endmacro

dev:    dd      -1
        dw      0xC800                  ; character, IOCTL, open and close
        dw      strategy, interrupt
devname: db     'LDCDEX  '
        dw      0
        db      0                       ; the drive letter (MSCDEX sets it)
nunits: db      0                       ; units

req:    dd      0
ticks:  dw      18 * 20                 ; how long to wait for a drive
curu:   dw      0                       ; the unit of the request

; The unit's state, here while a request runs; each unit's in units
state:
base:   dw      0x1F0                   ; the drive's ports
sel:    db      0xA0                    ; and its select byte
changed: db     1                       ; a disc change seen
locked: db      0
playing: db     0                       ; 1 plays, 2 paused
lastpos: dd     0                       ; the sector after the last read
playbeg: dd     0                       ; the last play, red book
playend: dd     0
USIZE   equ     $ - state
units:  times 4 * USIZE db 0
rdlba:  dd      0
rdn:    dw      0
limit:  dw      0                       ; bytes the reply may still store
pkt:    times 12 db 0
buf:    times 16 db 0                   ; small replies

strategy:
        mov     [cs:req], bx
        mov     [cs:req + 2], es
        retf

interrupt:
%ifdef I8086
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
%else
        pusha
%endif
        push    ds
        push    es
        push    cs
        pop     ds
        cld
        sti
        les     bx, [req]
        mov     al, [es:bx + 1]         ; its unit's state here
        cmp     al, [nunits]
        jae     .badunit
        mov     ah, USIZE
        mul     ah
        add     ax, units
        mov     [curu], ax
        mov     si, ax
        push    es
        push    cs
        pop     es
        mov     di, state
        mov     cx, USIZE
        rep     movsb
        pop     es
        mov     al, [es:bx + 2]
        mov     si, commands - 3
.look:  add     si, 3
        cmp     si, commands_end
        je      .unknown
        cmp     al, [si]
        jne     .look
        call    [si + 1]                ; ES:BX the request: carry and AL
        mov     ah, 0x81
        jc      .done
        mov     ax, 0x0100
.done:  cmp     byte [playing], 1       ; busy while it plays
        jne     .status
        push    ax
        call    audiostat
        pop     ax
        cmp     dl, 0x11
        je      .busy
        cmp     dl, 0x12
        je      .status
        mov     byte [playing], 0
        jmp     short .status
.unknown:
        mov     ax, 0x8103
        jmp     short .status
.badunit:
        mov     ax, 0x8101
        jmp     short .set
.busy:  or      ah, 2
.status:
        push    ax                      ; the state back to its unit
        push    cs
        pop     es
        mov     si, state
        mov     di, [curu]
        mov     cx, USIZE
        rep     movsb
        pop     ax
.set:   les     bx, [req]
        mov     [es:bx + 3], ax
        pop     es
        pop     ds
%ifdef I8086
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
%else
        popa
%endif
        retf

commands:
        db      3
        dw      ioctlin
        db      12
        dw      ioctlout
        db      13
        dw      done
        db      14
        dw      done
        db      7
        dw      done
        db      128
        dw      readlong
        db      130
        dw      seek
        db      131
        dw      seek
        db      132
        dw      play
        db      133
        dw      stop
        db      136
        dw      resume
commands_end:

unknown:
        mov     al, 3
        stc
        ret
done:   clc
        ret

; ---- requests ------------------------------------------------------------

; DX:AX = the request's sector at ES:BX + SI, a sector number also when the
; request gives red book (byte 13)
start:  mov     ax, [es:bx + si]
        mov     dx, [es:bx + si + 2]
        cmp     byte [es:bx + 13], 0
        je      .ret
        call    msf2lba
.ret:   ret

readlong:
        mov     al, 3                   ; cooked only
        cmp     byte [es:bx + 24], 0
        stc
        jne     .ret
        mov     byte [playing], 0
        mov     si, 20
        call    start
        mov     [rdlba], ax
        mov     [rdlba + 2], dx
        mov     cx, [es:bx + 18]
        les     di, [es:bx + 14]
        call    small
.next:  jcxz    .end
        mov     ax, 16                  ; at most 32 KB at a time
        cmp     cx, ax
        ja      .part
        mov     ax, cx
.part:  sub     cx, ax
        mov     [rdn], ax
        push    cx
        push    es
        push    di
        mov     al, 0x28                ; READ (10)
        call    newpkt
        mov     ax, [rdlba]
        mov     dx, [rdlba + 2]
        call    putlba
        mov     bx, [rdn]
        mov     [pkt + 8], bl
        sh      shl, bx, 11
        call    send
        pop     di
        pop     es
        pop     cx
        jc      .ret
        mov     ax, [rdn]
        add     [rdlba], ax
        adc     word [rdlba + 2], 0
        push    cx
        sh      shl, ax, 7
        mov     dx, es
        add     dx, ax
        mov     es, dx
        pop     cx
        jmp     .next
.end:   mov     ax, [rdlba]
        mov     dx, [rdlba + 2]
        mov     [lastpos], ax
        mov     [lastpos + 2], dx
        clc
.ret:   ret

; Prefetch and seek: SEEK (10)
seek:   mov     byte [playing], 0
        mov     al, 0x2B
        call    newpkt
        mov     si, 20
        call    start
        mov     [lastpos], ax
        mov     [lastpos + 2], dx
        call    putlba
        jmp     sendbuf

; PLAY AUDIO MSF, from the sector at 14, as many as the dword at 18 says
play:   mov     byte [playing], 0
        mov     al, 0x47
        call    newpkt
        mov     si, 14
        call    start
        push    dx
        push    ax
        mov     di, playbeg
        mov     si, pkt + 3
        call    .msf
        pop     ax
        pop     dx
        add     ax, [es:bx + 18]
        adc     dx, [es:bx + 20]
        call    .msf
        call    sendbuf
        jc      .ret
        mov     byte [playing], 1
.ret:   ret
.msf:   call    lba2msf                 ; to playbeg, then playend, and
        mov     [di], ax                ; minute, second, frame to the
        mov     [di + 2], dx            ; packet
        mov     [si], dl
        mov     [si + 1], ah
        mov     [si + 2], al
        add     di, 4
        add     si, 3
        ret

; Stop: playing, pause it; else forget it
stop:   cmp     byte [playing], 1
        jne     .reset
        mov     al, 0x4B                ; PAUSE
        call    newpkt
        call    sendbuf
        jc      .ret
        mov     byte [playing], 2
.ret:   ret
.reset: mov     byte [playing], 0
        jmp     done

resume: mov     al, 0x0C
        cmp     byte [playing], 2
        stc
        jne     .ret
        mov     al, 0x4B                ; RESUME
        call    newpkt
        mov     byte [pkt + 8], 1
        call    sendbuf
        jc      .ret
        mov     byte [playing], 1
.ret:   ret

ioctlout:
        les     di, [es:bx + 14]
        mov     dx, [es:di]             ; DL: what, DH: its byte
        cmp     dl, 5
        ja      unknown
        mov     al, 0x1B                ; START STOP UNIT: eject
        call    newpkt
        mov     byte [pkt + 4], 2
        cmp     dl, 0
        je      sendbuf
        mov     byte [pkt + 4], 3       ; close the tray
        cmp     dl, 5
        je      sendbuf
        cmp     dl, 1
        jne     done                    ; reset, channels, control string
        and     dh, 1                   ; lock or unlock: PREVENT ALLOW
        mov     [locked], dh
        mov     byte [pkt], 0x1E
        mov     [pkt + 4], dh
        jmp     sendbuf

ioctlin:
        les     di, [es:bx + 14]
        mov     bl, [es:di]
        cmp     bl, 15
        ja      unknown
        mov     bh, 0
        shl     bx, 1
        jmp     [inputs + bx]

inputs: dw      devaddr, headloc, unknown, unknown, chaninfo, drvbytes
        dw      devstat, secsize, volsize, mchanged, diskinfo, trackinfo
        dw      qinfo, unknown, unknown, audstat

devaddr:
        mov     word [es:di + 1], dev
        mov     [es:di + 3], cs
        jmp     done

headloc:
        mov     ax, [lastpos]
        mov     dx, [lastpos + 2]
        cmp     byte [playing], 0
        je      .lba
        call    audiostat
        jc      .ret
        mov     si, buf + 8
        call    msfat
        cmp     byte [es:di + 1], 0
        jne     .put
        call    msf2lba
        jmp     short .put
.lba:   cmp     byte [es:di + 1], 0
        je      .put
        call    lba2msf
.put:   mov     [es:di + 2], ax
        mov     [es:di + 4], dx
        clc
.ret:   ret

chaninfo:                               ; each channel to its own, loud
        mov     word [es:di + 1], 0xFF00
        mov     word [es:di + 3], 0xFF01
        mov     word [es:di + 5], 0xFF02
        mov     word [es:di + 7], 0xFF03
        jmp     done

drvbytes:
        mov     byte [es:di + 1], 0
        jmp     done

devstat:
        xor     al, al                  ; TEST UNIT READY
        call    ask0
        mov     ax, 0x0212              ; red book, audio, unlocked
        jnc     .disc
        or      ah, 8                   ; no disc
.disc:  test    byte [locked], 1
        jz      .put
        and     al, ~2
.put:   mov     [es:di + 1], ax
        mov     word [es:di + 3], 0
        jmp     done

secsize:
        mov     ax, 2048
        cmp     byte [es:di + 1], 0
        je      .put
        mov     ax, 2352
.put:   mov     [es:di + 2], ax
        jmp     done

volsize:
        mov     al, 0x25                ; READ CAPACITY: the last sector
        call    ask0
        jc      .ret
        mov     dx, [buf]
        mov     ax, [buf + 2]
        xchg    dl, dh
        xchg    al, ah
        add     ax, 1
        adc     dx, 0
        mov     [es:di + 1], ax
        mov     [es:di + 3], dx
        clc
.ret:   ret

mchanged:
        xor     al, al                  ; TEST UNIT READY
        call    ask0
        mov     al, 1
        xor     ah, ah
        xchg    ah, [changed]
        or      ah, ah
        jz      .put
        mov     al, 0xFF
.put:   mov     [es:di + 1], al
        jmp     done

diskinfo:
        mov     al, 0xAA                ; the lead-out's entry
        call    toc
        jc      .ret
        mov     ax, [buf + 2]           ; first and last track
        mov     [es:di + 1], ax
        mov     si, buf + 8
        call    msfat
        mov     [es:di + 3], ax
        mov     [es:di + 5], dx
        clc
.ret:   ret

trackinfo:
        mov     al, [es:di + 1]
        call    toc
        jc      .ret
        mov     si, buf + 8
        call    msfat
        mov     [es:di + 2], ax
        mov     [es:di + 4], dx
        mov     al, [buf + 5]           ; CONTROL in the high half
        sh      shl, al, 4
        mov     [es:di + 6], al
        clc
.ret:   ret

qinfo:  call    audiostat
        jc      .ret
        mov     al, [buf + 5]           ; CONTROL and ADR as on the disc
        sh      rol, al, 4
        inc     di
        stosb
        mov     al, [buf + 6]           ; track and index in BCD
        call    bcd
        mov     al, [buf + 7]
        call    bcd
        mov     si, buf + 13            ; in the track
        movsw
        movsb
        mov     al, 0
        stosb
        mov     si, buf + 9             ; on the disc
        movsw
        movsb
        clc
.ret:   ret

audstat:
        xor     ax, ax
        cmp     byte [playing], 2
        jne     .put
        inc     ax                      ; paused
.put:   inc     di
        stosw
        mov     si, playbeg
        mov     cx, 4
        rep     movsw
        jmp     done

; AL in BCD to ES:DI
bcd:    aam
        sh      shl, ah, 4
        or      al, ah
        stosb
        ret

; ---- the drive -----------------------------------------------------------

; READ TOC in red book from track AL: buf = its header and the track's entry
toc:    push    ax
        mov     al, 0x43
        call    newpkt
        pop     ax
        mov     byte [pkt + 1], 2
        mov     [pkt + 6], al
        mov     byte [pkt + 8], 12
        jmp     short ask

; READ SUB-CHANNEL, the current position in red book: buf, DL = the audio
; status
audiostat:
        mov     al, 0x42
        call    newpkt
        mov     word [pkt + 1], 0x4002
        mov     byte [pkt + 3], 1
        mov     byte [pkt + 8], 16
        call    ask
        mov     dl, 0
        jc      .ret
        mov     dl, [buf + 1]
.ret:   ret

; The packet AL with the rest 0, its reply to buf; keeps ES:DI
ask0:   call    newpkt
ask:    push    es
        push    di
        call    sendbuf
        pop     di
        pop     es
        ret

; pkt = AL, then zeros
newpkt: push    di
        push    cx
        push    es
        push    cs
        pop     es
        mov     di, pkt
        stosb
        mov     al, 0
        mov     cx, 11
        rep     stosb
        pop     es
        pop     cx
        pop     di
        ret

; DX:AX to pkt + 2, most significant byte first
putlba: xchg    al, ah
        xchg    dl, dh
        mov     [pkt + 2], dx
        mov     [pkt + 4], ax
        ret

; The packet, its reply to buf
sendbuf:
        push    cs
        pop     es
        mov     di, buf
        mov     bx, 16

; The packet, the first BX bytes of its reply to ES:DI; once more after a
; disc change. Carry: AL = the error for the request.
send:   mov     cx, 4
.again: push    cx
        push    es
        push    di
        push    bx
        mov     [limit], bx
        call    atapi
        pop     bx
        pop     di
        pop     es
        pop     cx
        jnc     .ret
        cmp     al, 6                   ; unit attention: a disc change
        jne     .error
        mov     byte [changed], 1
        loop    .again
        mov     al, 0x0F                ; invalid disc change
        stc
        ret
.error: mov     ah, al
        mov     al, 2                   ; not ready: no disc, or no answer
        cmp     ah, 2
        je      .fail
        cmp     ah, 0xFF
        je      .fail
        mov     al, 8                   ; sector not found
        cmp     ah, 5
        je      .fail
        mov     al, 0x0B                ; read fault
        cmp     ah, 3
        je      .fail
        mov     al, 0x0C                ; general failure
.fail:  stc
.ret:   ret

; The packet pkt to the drive, its data to ES:DI, of which [limit] bytes are
; stored. Carry: AL = the sense key, 0FFh when the drive did not answer.
atapi:  call    waitbsy
        jc      .time
        mov     dx, [base]
        add     dx, 6
        mov     al, [sel]
        out     dx, al
        call    pause
        call    waitbsy
        jc      .time
        mov     dx, [base]
        inc     dx
        mov     al, 0                   ; PIO
        out     dx, al
        add     dx, 3
        out     dx, al                  ; at most 32 KB at a time
        inc     dx
        mov     al, 0x80
        out     dx, al
        add     dx, 2
        mov     al, 0xA0                ; PACKET
        out     dx, al
        call    pause
        call    waitbsy
        jc      .time
        test    al, 1
        jnz     .error
        test    al, 8
        jz      .time
        mov     si, pkt
        mov     cx, 6
        mov     dx, [base]
.out:   lodsw
        out     dx, ax
        loop    .out
.data:  call    pause
        call    waitbsy
        jc      .time
        test    al, 1
        jnz     .error
        test    al, 8                   ; no more data
        jz      .ret
        mov     dx, [base]
        add     dx, 4
        in      al, dx
        mov     cl, al
        inc     dx
        in      al, dx
        mov     ch, al
        inc     cx
        shr     cx, 1
        mov     dx, [base]
        jcxz    .data
        mov     ax, cx                  ; all of it stored: at once
        shl     ax, 1
        cmp     ax, [limit]
        ja      .in
        sub     [limit], ax
%ifdef I8086
.all:   in      ax, dx
        stosw
        loop    .all
%else
        rep     insw
%endif
        jmp     short .got
.in:    in      ax, dx
        cmp     word [limit], 2
        jb      .drop
        sub     word [limit], 2
        stosw
.drop:  loop    .in
.got:   call    small
        jmp     .data
.error: mov     dx, [base]
        inc     dx
        in      al, dx
        sh      shr, al, 4
        stc
.ret:   ret
.time:  mov     al, 0xFF
        stc
        ret

; ES:DI with DI below 16
small:  push    ax
        push    cx
        mov     ax, di
        sh      shr, ax, 4
        mov     cx, es
        add     cx, ax
        mov     es, cx
        and     di, 15
        pop     cx
        pop     ax
        ret

; Wait at most [ticks] for BSY to go: AL = the status, carry when it stays
waitbsy:
        push    cx
        call    now
        mov     cx, ax
        mov     dx, [base]
        add     dx, 7
.poll:  in      al, dx
        test    al, 0x80
        jz      .ret
        call    now
        sub     ax, cx
        cmp     ax, [ticks]
        jb      .poll
        stc
.ret:   pop     cx
        ret

; AX = the BIOS clock's low word
now:    push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ax, [0x46C]
        pop     ds
        ret

; The 400 ns a drive wants after select and command: its alternate status,
; four times
pause:  push    ax
        push    cx
        push    dx
        mov     dx, [base]
        add     dx, 0x206
        mov     cx, 4
.read:  in      al, dx
        loop    .read
        pop     dx
        pop     cx
        pop     ax
        ret

; ---- addresses -----------------------------------------------------------

; Red book at SI (0, minute, second, frame, as ATAPI gives it) to red book
; as the request wants it: AL frame, AH second, DL minute, DH 0
msfat:  mov     al, [si + 3]
        mov     ah, [si + 2]
        mov     dl, [si + 1]
        mov     dh, 0
        ret

; Red book (AL frame, AH second, DL minute) to the sector DX:AX
msf2lba:
        push    bx
        push    cx
        mov     bx, ax
        mov     al, 60
        mul     dl                      ; AX = minutes in seconds
        mov     cl, bh
        mov     ch, 0
        add     ax, cx
        mov     cx, 75
        mul     cx
        mov     bh, 0
        add     ax, bx
        adc     dx, 0
        sub     ax, 150
        sbb     dx, 0
        pop     cx
        pop     bx
        ret

; The sector DX:AX to red book (AL frame, AH second, DL minute, DH 0)
lba2msf:
        push    bx
        push    cx
        add     ax, 150
        adc     dx, 0
        mov     cx, 75
        div     cx                      ; AX seconds, DX the frame
        mov     bx, dx
        mov     cl, 60
        div     cl                      ; AL minutes, AH seconds
        mov     dl, al
        mov     dh, 0
        mov     al, bl
        pop     cx
        pop     bx
        ret

; ---- not kept: the start -------------------------------------------------

init:   mov     al, [es:si]
        inc     si
        cmp     al, ' '
        je      init
        cmp     al, 9
        je      init
        or      al, al
        jz      .find
        mov     dx, m_usage
        cmp     al, '/'
        jne     .fail
        mov     al, [es:si]
        inc     si
        and     al, 0xDF
        cmp     byte [es:si], ':'
        jne     .which
        inc     si
.which: cmp     al, 'D'
        je      .name
        cmp     al, 'P'
        jne     .fail
        mov     al, [es:si]
        inc     si
        sub     al, '0'
        cmp     al, 3
        ja      .fail
        mov     [want], al
        jmp     init
.name:  mov     bx, devname
        mov     ax, '  '
        mov     [bx], ax
        mov     [bx + 2], ax
        mov     [bx + 4], ax
        mov     [bx + 6], ax
.char:  mov     al, [es:si]
        cmp     al, ' '
        jbe     .named
        cmp     al, '/'
        je      .named
        inc     si
        cmp     bx, devname + 8
        je      .char
        cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 'a' - 'A'
.put:   mov     [bx], al
        inc     bx
        jmp     .char
.named: cmp     bx, devname
        je      .fail
        jmp     init

.find:
%ifndef I8086
        mov     dx, m_cpu
        mov     ax, 1                   ; a 186 shifts by CL mod 32, an
        mov     cl, 32                  ; 8086 by CL
        shl     ax, cl
        or      ax, ax
        jz      .fail
%endif
        mov     word [ticks], 18
        xor     bx, bx
        mov     di, units
.drive: cmp     bl, 4
        je      .found
        mov     al, [want]
        cmp     al, 0xFF
        je      .try
        cmp     al, bl
        jne     .skip
.try:   mov     ax, 0x1F0
        test    bl, 2
        jz      .chan
        mov     ax, 0x170
.chan:  mov     [base], ax
        mov     al, 0xA0
        test    bl, 1
        jz      .unit
        mov     al, 0xB0
.unit:  mov     [sel], al
        push    bx
        push    di
        call    probe
        pop     di
        pop     bx
        jc      .skip
        mov     si, state               ; a unit: its state, with a disc
        push    cs                      ; change to start with
        pop     es
        mov     cx, USIZE
        rep     movsb
        mov     al, [nunits]
        mov     [places_of + bx], al    ; (which unit is where, to say)
        inc     byte [nunits]
.skip:  inc     bx
        jmp     .drive
.found: mov     dx, m_none
        cmp     byte [nunits], 0
        je      .fail
        mov     word [ticks], 18 * 20
        xor     bx, bx
.tell:  mov     al, [places_of + bx]
        cmp     al, 0xFF
        je      .next
        push    ax
        mov     dx, m_ok                ; "ATAPI: LDCDEX unit 0 is the ..."
        call    say
        mov     si, devname
.say:   lodsb
        cmp     al, ' '
        je      .where
        mov     dl, al
        mov     ah, 2
        int     0x21
        cmp     si, devname + 8
        jb      .say
.where: mov     dx, m_unit
        call    say
        pop     dx
        add     dl, '0'
        mov     ah, 2
        int     0x21
        push    bx
        shl     bx, 1
        mov     dx, [places + bx]
        call    say
        pop     bx
.next:  inc     bx
        cmp     bl, 4
        jb      .tell
        mov     ax, init
        clc
        retf
.fail:  stc
        retf

say:    mov     ah, 9
        int     0x21
        ret

; Carry unless a CD-ROM drive answers at [base] and [sel]: IDENTIFY PACKET
; DEVICE, which disks refuse
probe:  mov     dx, [base]
        add     dx, 6
        mov     al, [sel]
        out     dx, al
        call    pause
        inc     dx
        in      al, dx
        cmp     al, 0xFF                ; nothing there
        je      .no
        call    waitbsy
        jc      .no
        mov     al, 0xA1
        out     dx, al
        call    pause
        call    waitbsy
        jc      .no
        test    al, 1
        jnz     .no
        test    al, 8
        jz      .no
        push    cs
        pop     es
        mov     di, ident
        mov     cx, 256
        mov     dx, [base]
.in:    in      ax, dx
        stosw
        loop    .in
        mov     ax, [ident]             ; ATAPI, a CD-ROM
        and     ax, 0xDF00
        cmp     ax, 0x8500
        je      .ret
.no:    stc
.ret:   ret

want:           db 0xFF
places_of:      db 0xFF, 0xFF, 0xFF, 0xFF
places:         dw m_pm, m_ps, m_sm, m_ss
m_usage:        db NAME, ': /D:name /P:0 to 3', 0
m_none:         db NAME, ': no CD-ROM drive', 0
%ifndef I8086
m_cpu:          db 'ATAPI: an 8086, ATA8086.KMD is for it', 0
%endif
m_ok:           db NAME, ': $'
m_unit:         db ' unit $'
m_pm:           db ' is the primary master', 13, 10, '$'
m_ps:           db ' is the primary slave', 13, 10, '$'
m_sm:           db ' is the secondary master', 13, 10, '$'
m_ss:           db ' is the secondary slave', 13, 10, '$'
ident:
kmd_end equ     ident + 512
