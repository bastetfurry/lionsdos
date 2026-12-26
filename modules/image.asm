; SPDX-License-Identifier: GPL-3.0-only
; Disk images as drives, for MOUNT (utils/mount.asm). Kernel modules
; (docs/MODULES.md), two from this source:
;
;   MODULE=IMGDISK.KMD [/U:n] [/F:n]    diskette and hard disk images: a
;                                       block device
;   MODULE=IMGCD.KMD [/U:n] [/F:n]      -DCD: ISO files: a CD-ROM device
;                                       (LDIMAGE), as ATAPI.KMD's, for CDEX
;
; /U: how many at once, 1 to 4 (2; CDs 1). /F: into how many pieces an image
; file may be split on its disk, 16 to 1000 (128); each takes 4 bytes a unit.
;
; The driver runs inside DOS calls, so it cannot make any. MOUNT looks up in
; the FAT once where the pieces of the file are (struc U, utils/kmd.inc) and
; keeps it open; here a sector of the image becomes one of the disk it is on,
; and the request goes to that disk's driver.
;
; They cannot be unloaded: DOS or CDEX keeps pointing at them.
        cpu     8086
        org     0

%include "kmd.inc"

MAXU            equ 4
POOL            equ 6144                ; for the units, at the start
MAXRUN          equ 64                  ; sectors in one request: 32 KB

%ifdef CD
        kmd     'IMGCD', init, 0, dev
DEFU            equ 1
%else
        kmd     'IMGDISK', init, 0, 0
DEFU            equ 2
%endif
nunits: db      DEFU                    ; struc IMG
        dw      dev
        dw      0
frags:  dw      128
        dw      tab

%ifdef CD
dev:    dd      -1
        dw      0xC800                  ; character, IOCTL, open and close
        dw      strategy, interrupt
        db      'LDIMAGE '
        dw      0
        db      0                       ; the drive letter (CDEX sets it)
devunits: db    DEFU
%else
dev:    dd      -1
        dw      0x2002                  ; block, reads no FAT, 32-bit sectors
        dw      strategy, interrupt
        db      DEFU
        times   7 db 0
%endif

req:    dd      0
rq:     db      30, 0                   ; to the disk's driver: length, unit,
rqcmd:  db      0                       ; command,
rqstat: dw      0
        times   8 db 0
rqmedia: db     0
rqbuf:  dd      0
rqcount: dw     0
rqsec:  dw      0
        dd      0
rqbig:  dd      0

strategy:
        mov     [cs:req], bx
        mov     [cs:req + 2], es
        retf

interrupt:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    cs
        pop     ds
        cld
        les     bx, [req]
        mov     al, [es:bx + 1]         ; its unit
        mov     ah, 0
        cmp     al, [nunits]
        mov     al, 1
        jae     .error
        mov     al, [es:bx + 1]
        mul     word [KMD_size + IMG.usize]
        add     ax, tab
        mov     si, ax                  ; SI = its state
        mov     al, [es:bx + 2]
        mov     di, commands - 3
.look:  add     di, 3
        cmp     di, commands_end
        je      .unknown
        cmp     al, [di]
        jne     .look
        call    [di + 1]                ; carry: AL = the error
        jnc     .ok
        jmp     short .error
.unknown:
        mov     al, 3
.error: mov     ah, 0x81
        jmp     short .set
.ok:    mov     ax, 0x0100
.set:   les     bx, [req]
        mov     [es:bx + 3], ax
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

commands:
%ifdef CD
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
        dw      done
        db      131
        dw      done
%else
        db      1
        dw      media
        db      2
        dw      getbpb
        db      4
        dw      read
        db      8
        dw      write
        db      9
        dw      write
%endif
commands_end:

%ifndef CD
; ---- a disk --------------------------------------------------------------

media:  mov     byte [es:bx + 14], 1    ; another image: MOUNT tells DOS
done:   clc
        ret

getbpb: les     di, [es:bx + 14]        ; the boot sector, in DOS's buffer
        push    es
        push    di
        xor     ax, ax
        cwd
        mov     cx, 1
        mov     byte [rqcmd], 4
        call    move
        pop     di
        pop     cx
        jc      .ret
        les     bx, [req]
        add     di, 11
        mov     [es:bx + 18], di
        mov     [es:bx + 20], cx
        clc
.ret:   ret

write:  xor     al, al                  ; write-protected
        test    byte [si + U.flags], 1
        stc
        jnz     getbpb.ret
        mov     byte [rqcmd], 8
        jmp     short rw
read:   mov     byte [rqcmd], 4
rw:     mov     cx, [es:bx + 18]
        mov     ax, [es:bx + 20]
        xor     dx, dx
        cmp     ax, 0xFFFF
        jne     .small
        mov     ax, [es:bx + 26]
        mov     dx, [es:bx + 28]
.small: les     di, [es:bx + 14]
%else
; ---- a CD ----------------------------------------------------------------

readlong:
        cmp     byte [es:bx + 24], 0    ; cooked only
        jne     unknown
        mov     ax, [es:bx + 20]
        mov     dx, [es:bx + 22]
        cmp     byte [es:bx + 13], 0
        je      .lba
        call    msf2lba
.lba:   mov     cx, [es:bx + 18]
        cmp     ch, 0x40
        jae     move.range
        shl     cx, 1                   ; 2048 bytes are 4 sectors
        shl     cx, 1
        call    times4
        les     di, [es:bx + 14]
        mov     byte [rqcmd], 4
%endif

; CX sectors from DX:AX of unit SI's image, from or to ES:DI ([rqcmd]).
; Carry: AL = the error
move:   mov     bp, ax                  ; within the image?
        mov     bx, dx
        add     bp, cx
        adc     bx, 0
        jc      .range
        cmp     word [si + U.sft + 2], 0
        je      .none
        cmp     bx, [si + U.size + 2]
        jb      .in
        ja      .range
        cmp     bp, [si + U.size]
        ja      .range
.in:    add     ax, [si + U.base]
        adc     dx, [si + U.base + 2]
        push    ax                      ; ES:DI with DI below 16
        push    cx
        mov     ax, di
        mov     cl, 4
        shr     ax, cl
        mov     cx, es
        add     cx, ax
        mov     es, cx
        and     di, 15
        pop     cx
        pop     ax
        mov     [rqbuf], di
        jmp     .next
.none:  mov     al, 2                   ; not ready
        stc
        ret
.range: mov     al, 8                   ; sector not found
        stc
        ret
.done:  clc
        ret

.next:  jcxz    .done
        push    ax
        push    dx
        push    cx
        mov     cl, [si + U.shift]
        mov     ch, 0
        mov     bx, 1                   ; BX = the sector in its cluster
        shl     bx, cl
        dec     bx
        and     bx, ax
        jcxz    .clus
.shr:   shr     dx, 1
        rcr     ax, 1
        loop    .shr
.clus:  lea     bp, [si + U.map - 4]    ; AX = the cluster in the file
.piece: add     bp, 4
        cmp     ax, [ds:bp + 4]
        jae     .piece
        mov     di, [ds:bp + 4]         ; DI = sectors from here that lie
        sub     di, ax                  ; behind each other on the disk
        sub     ax, [ds:bp]
        add     ax, [ds:bp + 2]
        dec     ax
        dec     ax
        cmp     di, MAXRUN
        jbe     .few
        mov     di, MAXRUN
.few:   mov     cl, [si + U.shift]
        shl     di, cl
        sub     di, bx
        cmp     di, MAXRUN
        jbe     .run
        mov     di, MAXRUN
.run:   xor     dx, dx                  ; DX:AX = the sector on the disk
        jcxz    .sector
.shl:   shl     ax, 1
        rcl     dx, 1
        loop    .shl
.sector:
        add     ax, bx
        adc     dx, cx
        add     ax, [si + U.data]
        adc     dx, cx
        pop     cx
        cmp     di, cx
        jbe     .count
        mov     di, cx
.count: mov     [rqcount], di
        mov     [rqbig], ax
        mov     [rqbig + 2], dx
        mov     [rqbuf + 2], es
        mov     word [rqstat], 0
        mov     bx, [si + U.hunit]      ; and the media byte
        mov     [rq + 1], bl
        mov     [rqmedia], bh
        push    cx
        push    si
        push    di
        push    es
        push    ds
        les     di, [si + U.dev]
        test    byte [es:di + 4], 2     ; 32-bit sector numbers?
        jz      .word
        mov     ax, 0xFFFF
.word:  mov     [rqsec], ax
        push    cs                      ; its strategy, then its interrupt
        mov     ax, .second
        push    ax
        push    es
        push    word [es:di + 6]
        push    ds
        pop     es
        mov     bx, rq
        retf
.second:
        pop     ds                      ; (a driver may change what it likes)
        push    ds
        mov     bx, sp
        mov     si, [ss:bx + 6]
        les     di, [si + U.dev]
        push    cs
        mov     ax, .back
        push    ax
        push    es
        push    word [es:di + 8]
        push    ds
        pop     es
        mov     bx, rq
        retf
.back:  pop     ds
        pop     es
        pop     di
        pop     si
        pop     cx
        cld
        pop     dx
        pop     ax
        mov     bx, [rqstat]
        test    bh, 0x80
        jnz     .failed
        add     ax, di
        adc     dx, 0
        sub     cx, di
        push    cx
        mov     cl, 5
        shl     di, cl
        pop     cx
        mov     bx, es
        add     bx, di
        mov     es, bx
        jmp     .next
.failed:
        xchg    ax, bx
        stc
        ret

%ifdef CD
done:   clc
        ret
unknown:
        mov     al, 3
        stc
        ret

ioctlout:                               ; eject, lock, reset: nothing to do
        jmp     done

ioctlin:
        les     di, [es:bx + 14]
        mov     bl, [es:di]
        cmp     bl, 15
        ja      unknown
        mov     bh, 0
        shl     bx, 1
        inc     di
        mov     ax, [si + U.size]       ; DX:AX = its size, sectors of 2048
        mov     dx, [si + U.size + 2]
        shr     dx, 1
        rcr     ax, 1
        shr     dx, 1
        rcr     ax, 1
        cmp     word [si + U.sft + 2], 0        ; ZF: no disc
        jmp     [inputs + bx]

inputs: dw      devaddr, headloc, unknown, unknown, chaninfo, drvbytes
        dw      devstat, secsize, volsize, mchanged, diskinfo, trackinfo
        dw      unknown, unknown, unknown, audstat

devaddr:
        mov     ax, dev
        mov     dx, cs
put2:   stosw
        xchg    ax, dx
        stosw
        jmp     done

headloc:                                ; at the start, always
        inc     di
        xor     ax, ax
        cwd
        cmp     byte [es:di - 1], al
        je      put2
        mov     ah, 2
        jmp     put2

chaninfo:                               ; each channel to its own, loud
        mov     ax, 0xFF00
        mov     cx, 4
.next:  stosw
        inc     ax
        loop    .next
        jmp     done

drvbytes:
        mov     al, 0
        stosb
        jmp     done

devstat:
        mov     ax, 0x0202              ; red book, unlocked
        jnz     .disc
        or      ah, 8
.disc:  xor     dx, dx
        jmp     put2

secsize:
        inc     di
        mov     ax, 2048
        cmp     byte [es:di - 1], 0
        je      .put
        mov     ax, 2352
.put:   stosw
        jmp     done

volsize:
        jnz     put2
nodisc: mov     al, 2
        stc
.ret:   ret

mchanged:
        mov     al, 1
        test    byte [si + U.flags], 2
        jz      .put
        and     byte [si + U.flags], ~2
        mov     al, 0xFF
.put:   stosb
        jmp     done

diskinfo:                               ; one track, the lead-out behind it
        jz      nodisc
        mov     word [es:di], 0x0101
        inc     di
        inc     di
        call    lba2msf
        jmp     put2

trackinfo:                              ; which starts at 0:02:00, data
        jz      nodisc
        cmp     byte [es:di], 1
        mov     al, 8
        stc
        jne     nodisc.ret
        inc     di
        mov     ax, 0x0200
        stosw
        xor     ax, ax
        stosw
        mov     al, 0x40
        stosb
        jmp     done

audstat:                                ; nothing plays, nothing has
        xor     ax, ax
        mov     cx, 5
        rep     stosw
        jmp     done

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

times4: shl     ax, 1
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1
        ret
%endif

; ---- kept to the end: the units, over the start-up code --------------------

clear:  rep     stosb                   ; AX = 0, DX = what is kept
        xchg    ax, dx
        clc
        retf

tab:
init:   mov     al, [es:si]
        inc     si
        cmp     al, ' '
        je      init
        cmp     al, 9
        je      init
        or      al, al
        jz      .args
        cmp     al, '/'
        jne     .usage
        mov     bl, [es:si]
        and     bl, 0xDF
        cmp     byte [es:si + 1], ':'
        jne     .usage
        inc     si
        inc     si
        xor     ax, ax                  ; its number
        mov     cx, 10
.digit: mov     dl, [es:si]
        sub     dl, '0'
        cmp     dl, 9
        ja      .number
        inc     si
        cmp     ax, 1000
        ja      .usage
        mov     dh, 0
        push    dx
        mul     cx
        pop     dx
        add     ax, dx
        jmp     .digit
.number:
        cmp     bl, 'U'
        je      .units
        cmp     bl, 'F'
        jne     .usage
        cmp     ax, 16
        jb      .usage
        cmp     ax, 1000
        ja      .usage
        mov     [frags], ax
        jmp     init
.units: dec     ax
        cmp     ax, MAXU
        jae     .usage
        inc     ax
        mov     [nunits], al
%ifdef CD
        mov     [devunits], al
%else
        mov     [dev + 10], al
%endif
        jmp     init
.usage: mov     dx, m_usage
.fail:  stc
        retf

.args:  mov     ax, [frags]             ; a unit, its pieces and their end
        inc     ax
        shl     ax, 1
        shl     ax, 1
        add     ax, U.map
        mov     [KMD_size + IMG.usize], ax
        mov     cl, [nunits]
        mov     ch, 0
        mul     cx
        mov     dx, m_big
        cmp     ax, POOL
        ja      .fail
        push    cs
        pop     es
        xchg    ax, cx
        mov     di, tab
        mov     dx, di
        add     dx, cx
        xor     ax, ax
        jmp     clear

%ifdef CD
m_usage: db     'IMGCD: [/U:1 to 4] [/F:16 to 1000]', 0
m_big:  db      'IMGCD: too much, fewer units or pieces', 0
%else
m_usage: db     'IMGDISK: [/U:1 to 4] [/F:16 to 1000]', 0
m_big:  db      'IMGDISK: too much, fewer units or pieces', 0
%endif

kmd_end         equ tab + POOL
