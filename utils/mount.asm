; SPDX-License-Identifier: GPL-3.0-only
; MOUNT: a disk image as a drive, an extension of ours.
;
;   MOUNT                   lists them
;   MOUNT [d:] file [/RO]    the image in file becomes a drive; /RO: read-only
;   MOUNT d: /D             d: is gone again, or its CD
;
; ISO 9660 and High Sierra images (sectors of 2048 bytes) go to IMGCD.KMD, a
; CD-ROM device for CDEX.KMD; diskette and partition images, and the first
; FAT partition of a hard disk image, to IMGDISK.KMD, which gives them a
; drive letter (INT 2Fh AX=4C44h, BX = 8). What of these is not loaded
; MOUNT loads, with the LOADMOD.COM next to it.
;
; The drivers run inside DOS calls and cannot ask DOS for the file. So MOUNT
; keeps it open (an open file belongs to nobody then, its entry's count is
; one too many) and hands them the list of its pieces, from the FAT.
        cpu     8086
        org     0x100

%include "kmd.inc"

MAXFRAG         equ 1000

; the open file's entry (SFT), DOS 4 and later
S_REFS          equ 0x00
S_INFO          equ 0x05
S_DEV           equ 0x07
S_START         equ 0x0B
S_SIZE          equ 0x11
S_NAME          equ 0x20
S_PSP           equ 0x31
; the disk's parameters (DPB)
P_DRIVE         equ 0x00
P_UNIT          equ 0x01
P_SPCMASK       equ 0x04
P_SHIFT         equ 0x05
P_RESERVED      equ 0x06
P_DATA          equ 0x0B
P_MAXCLUS       equ 0x0D
P_DEV           equ 0x13
P_MEDIA         equ 0x17
CDS_SIZE        equ 0x58
CDS_ATTR        equ 0x43

; the message to standard error, errorlevel 1
%macro die 1
        mov     dx, %1
        jmp     error
%endmacro

        %include "help.inc"
start:  helpopt 'MOUNT', ' [[d:] file [/RO] | d: /D]'
        cld
        mov     sp, stack_top
        mov     bx, IMAGE
        mov     ah, 0x4A
        int     0x21
        mov     bx, IMAGE               ; up out of the way: a module loaded
        mov     ax, 0x5801              ; now is to lie low
        push    bx
        mov     bx, 2
        int     0x21
        pop     bx
        mov     ah, 0x48
        int     0x21
        pushf
        push    ax
        mov     ax, 0x5801
        xor     bx, bx
        int     0x21
        pop     ax
        popf
        jc      moved                   ; no room: then from here
        mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, IMAGE * 8
        rep     movsw
        mov     bx, ds
        cli
        mov     ss, ax
        sti
        push    ax
        mov     ax, .there
        push    ax
        retf
.there: push    cs
        pop     ds
        mov     es, bx                  ; the PSP alone stays below
        mov     bx, 0x10
        mov     ah, 0x4A
        int     0x21
moved:  push    cs
        pop     es
        mov     di, bss
        mov     cx, bss_end - bss
        xor     ax, ax
        rep     stosb
        mov     byte [drive], 0xFF
        mov     ax, 0x4C44              ; this kernel?
        xor     bx, bx
        int     0x2F
        or      ax, ax
        jz      .ours
        die     m_dos
.ours:  mov     ah, 0x52
        int     0x21
        mov     al, [es:bx + 0x21]
        mov     [last], al
        les     di, [es:bx + 0x16]
        mov     [cds], di
        mov     [cds + 2], es
        mov     ah, 0x62
        int     0x21
        mov     [psp], bx
        push    cs
        pop     es

; ---- the command line ------------------------------------------------------

        mov     si, 0x81
        mov     bl, [0x80]
        mov     bh, 0
        mov     byte [si + bx], 13
.next:  lodsb
        cmp     al, 13
        je      .parsed
        cmp     al, ' '
        jbe     .next
        cmp     al, '/'
        je      .switch
        mov     ah, [si + 1]            ; "d:" alone is a drive
        cmp     byte [si], ':'
        jne     .file
        cmp     ah, ' '
        jbe     .drive
        cmp     ah, '/'
        jne     .file
.drive: and     al, 0xDF
        sub     al, 'A'
        cmp     al, 26
        jae     .usage
        cmp     byte [drive], 0xFF
        jne     .usage
        mov     [drive], al
        inc     si
        jmp     .next
.file:  cmp     byte [file], 0
        jne     .usage
        mov     di, file
.char:  cmp     di, file + 79
        jae     .usage
        stosb
        lodsb
        cmp     al, ' '
        jbe     .fend
        cmp     al, '/'
        jne     .char
.fend:  dec     si
        jmp     .next
.switch:
        lodsb
        and     al, 0xDF
        cmp     al, 'D'
        je      .del
        cmp     al, 'R'
        jne     .usage
        mov     byte [ro], 1
        mov     al, [si]                ; /R or /RO
        and     al, 0xDF
        cmp     al, 'O'
        jne     .swend
        inc     si
        jmp     short .swend
.del:   mov     byte [del], 1
.swend: mov     al, [si]
        cmp     al, ' '
        jbe     .next
        cmp     al, '/'
        je      .next
.usage: die     m_usage
.parsed:
        cmp     byte [file], 0
        jne     .image
        cmp     byte [ro], 0
        jne     .usage
        cmp     byte [drive], 0xFF
        jne     .one
        cmp     byte [del], 0
        jne     .usage
        jmp     list
.one:   cmp     byte [del], 0
        je      .usage
        jmp     remove
.image: cmp     byte [del], 0
        jne     .usage

; ---- the file ---------------------------------------------------------------

mount:  mov     dx, file
        mov     ax, 0x3D20              ; nobody else may write (SHARE)
        int     0x21
        jnc     .opened
        die     m_open
.opened:
        mov     [handle], ax
        call    sft                     ; ES:DI = its entry
        test    byte [es:di + S_INFO + 1], 0x80
        jnz     .where
        test    byte [es:di + S_INFO], 0x80
        jnz     .where
        call    where
        mov     bl, [dpb + P_DRIVE]     ; a diskette may be taken out
        inc     bl
        mov     ax, 0x4408
        int     0x21
        jc      .fixed
        or      ax, ax
        jnz     .fixed
.where: die     m_where
.fixed: call    identify                ; [iscd], [base], [size]
        cmp     byte [iscd], 0
        je      .disk

; a CD
        mov     si, n_cd
        call    getmod
        mov     byte [ro], 1
        call    cdletters               ; the units' letters: [letters]
        xor     bx, bx
.cdunit:
        cmp     byte [drive], 0xFF
        jne     .cdnamed
        call    unit                    ; the first empty one
        cmp     word [es:si + U.sft + 2], 0
        je      .cdhave
        jmp     short .cdnext
.cdnamed:
        mov     al, [letters + bx]
        cmp     al, [drive]
        je      .cdhave
.cdnext:
        inc     bx
        cmp     bl, [es:KMD_size + IMG.units]
        jb      .cdunit
        mov     dx, m_cdfull
        cmp     byte [drive], 0xFF
        je      .err
        mov     dx, m_notcd
.err:   jmp     error
.cdhave:
        mov     al, [letters + bx]
        mov     [drive], al
        mov     [unitno], bl
        call    pieces
        mov     bl, [unitno]
        call    unit
        cmp     word [es:si + U.sft + 2], 0
        je      .cdput
        call    release
.cdput: call    fill
        jmp     show

; a disk
.disk:  cmp     byte [ro], 0
        jne     .loaded
        mov     bx, [handle]            ; to be written, if that may be
        mov     ah, 0x3E
        int     0x21
        mov     dx, file
        mov     ax, 0x3D22
        int     0x21
        jnc     .rw
        mov     byte [ro], 1
        mov     dx, file
        mov     ax, 0x3D20
        int     0x21
        jnc     .rw
        die     m_open
.rw:    mov     [handle], ax
.loaded:
        mov     si, n_disk
        call    getmod
        mov     ax, [dpb + P_DEV + 2]   ; an image on an image's drive: the
        cmp     ax, [mod]               ; driver would call itself
        jne     .notself
        die     m_self
.notself:
        call    pieces
        cmp     byte [drive], 0xFF
        jne     .named
        mov     al, 2                   ; the first free letter from C:
.letter:
        call    letterfree
        jz      .letterok
        inc     ax
        cmp     al, [last]
        jb      .letter
.noletter:
        die     m_noletter
.letterok:
        mov     [drive], al
        jmp     short .empty
.named: mov     al, [drive]
        call    ownunit                 ; one of ours: another disk in it
        jc      .notours
        mov     [unitno], bl
        mov     ah, 0x19
        int     0x21
        mov     [cur], al
        call    detach
        jmp     short .have
.notours:
        mov     al, [drive]
        cmp     al, [last]
        jae     .noletter
        call    letterfree
        jnz     .noletter
.empty: xor     bx, bx
.look:  call    unit
        cmp     word [es:si + U.sft + 2], 0
        je      .have
        inc     bx
        cmp     bl, [es:KMD_size + IMG.units]
        jb      .look
        die     m_full
.have:  call    fill
        mov     al, [drive]
        mov     [es:si + U.drive], al
        mov     byte [attarg + ATT.what], ATT_DRIVER
        mov     ax, [es:KMD_size + IMG.dev]
        mov     [attarg + ATT.dev], ax
        mov     [attarg + ATT.dev + 2], es
        mov     al, [unitno]
        mov     [attarg + ATT.unit], al
        call    attach
        jnc     .attached
        mov     bl, [unitno]
        call    unit
        call    release
        jmp     .noletter
.attached:
        mov     dl, [cur]               ; it was the current drive
        cmp     dl, [drive]
        jne     show
        mov     ah, 0x0E
        int     0x21
show:   mov     bl, [unitno]
        call    unit
        mov     al, [drive]
        call    line
        jmp     quit

; ---- MOUNT d: /D ------------------------------------------------------------

remove: mov     al, [drive]
        mov     si, n_disk
        call    findmod
        jc      .cd
        call    ownunit
        jc      .cd
        mov     [unitno], bl
        call    detach
        jmp     quit
.cd:    mov     si, n_cd
        call    findmod
        jc      .none
        call    cdletters
        xor     bx, bx
        mov     al, [drive]
.unit:  cmp     al, [letters + bx]
        je      .found
        inc     bx
        cmp     bl, [es:KMD_size + IMG.units]
        jb      .unit
.none:  die     m_notours
.found: call    unit
        cmp     word [es:si + U.sft + 2], 0
        je      .none
        call    release
        jmp     quit

quit:   mov     ax, 0x4C00
        int     0x21

; ---- MOUNT ------------------------------------------------------------------

list:   mov     si, n_disk
        call    findmod
        jc      .cd
        xor     bx, bx
.each:  call    unit
        cmp     word [es:si + U.sft + 2], 0
        je      .next
        mov     al, [es:si + U.drive]
        call    line
.next:  inc     bx
        cmp     bl, [es:KMD_size + IMG.units]
        jb      .each
.cd:    mov     si, n_cd
        call    findmod
        jc      .end
        call    cdletters
        xor     bx, bx
.disc:  call    unit
        mov     al, [letters + bx]
        cmp     al, 0xFF                ; CDEX does not know it
        je      .skip
        call    line
.skip:  inc     bx
        cmp     bl, [es:KMD_size + IMG.units]
        jb      .disc
.end:   cmp     byte [lines], 0
        jne     quit
        mov     dx, m_nothing
        call    say
        jmp     quit

; "E: C:NAME.IMG, read-only": drive AL, the unit ES:SI. Keeps BX, ES
line:   push    bx
        push    es
        inc     byte [lines]
        call    letter
        mov     al, ' '
        call    putc
        mov     dx, m_empty
        cmp     word [es:si + U.sft + 2], 0
        je      .say
        mov     cl, [es:si + U.flags]
        push    cx
        les     bx, [es:si + U.sft]
        push    es
        push    bx
        les     bx, [es:bx + S_DEV]
        mov     al, [es:bx + P_DRIVE]
        pop     bx
        pop     es
        call    letter
        add     bx, S_NAME
        mov     cx, 8
        call    .part
        mov     al, '.'
        cmp     byte [es:bx], ' '
        je      .noext
        call    putc
.noext: mov     cl, 3
        call    .part
        pop     cx
        mov     dx, m_ro
        test    cl, 1
        jnz     .say
        mov     dx, m_crlf
.say:   call    say
        pop     es
        pop     bx
        ret
.part:  mov     al, [es:bx]
        inc     bx
        cmp     al, ' '
        je      .blank
        call    putc
.blank: loop    .part
        ret

letter: add     al, 'A'
        call    putc
        mov     al, ':'
putc:   push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        ret

say:    mov     ah, 9
        int     0x21
        ret

error:  push    cs                      ; DS:DX to standard error
        pop     ds
        mov     si, dx
        xor     cx, cx
.len:   lodsb
        inc     cx
        cmp     al, '$'
        jne     .len
        dec     cx
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        mov     ax, 0x4C01
        int     0x21

; ---- the drives --------------------------------------------------------------

; ZF: letter AL is free. Keeps AX, BX
letterfree:
        push    ax
        push    bx
        push    es
        mov     ah, CDS_SIZE
        mul     ah
        les     bx, [cds]
        add     bx, ax
        test    word [es:bx + CDS_ATTR], 0xC000
        pop     es
        pop     bx
        pop     ax
        ret

; ES:SI = unit BL of the module [mod], BH = 0; also [unitno]
unit:   push    ax
        push    dx
        mov     es, [mod]
        mov     bh, 0
        mov     [unitno], bl
        mov     ax, bx
        mul     word [es:KMD_size + IMG.usize]
        add     ax, [es:KMD_size + IMG.tab]
        mov     si, ax
        pop     dx
        pop     ax
        ret

; BL, ES:SI = the unit of [mod] (IMGDISK) that is drive AL, or carry
ownunit:
        xor     bx, bx
.look:  call    unit
        cmp     word [es:si + U.sft + 2], 0
        je      .next
        cmp     al, [es:si + U.drive]
        je      .ret                    ; (no carry)
.next:  inc     bx
        cmp     bl, [es:KMD_size + IMG.units]
        jb      .look
        stc
.ret:   ret

; [letters] = the drive letters CDEX has for the units of [mod] (IMGCD), FF:
; none
cdletters:
        push    ax
        mov     ax, 0xFFFF
        mov     [letters], ax
        mov     [letters + 2], ax
        mov     ax, 0x1500
        xor     bx, bx
        int     0x2F
        or      bx, bx
        jz      .ret
        mov     cx, bx
        cmp     cx, 26
        ja      .ret
        push    cs
        pop     es
        mov     bx, buf                 ; each drive's unit, device header
        mov     ax, 0x1501
        int     0x2F
        mov     bx, buf + 26 * 5        ; and letter
        mov     ax, 0x150D
        int     0x2F
        mov     si, buf
        mov     di, buf + 26 * 5
        mov     dx, [mod]
.each:  cmp     dx, [si + 3]
        jne     .next
        mov     bl, [si]
        cmp     bl, 4
        jae     .next
        mov     bh, 0
        mov     al, [di]
        mov     [letters + bx], al
.next:  add     si, 5
        inc     di
        loop    .each
.ret:   mov     es, [mod]
        pop     ax
        ret

; The kernel gives or takes the letter [drive]. Carry: it does not
attach: push    es
        push    cs
        pop     es
        mov     si, attarg
        mov     dl, [drive]
        mov     ax, 0x4C44
        mov     bx, KM_ATTACH
        int     0x2F
        pop     es
        ret

; Take the disk of [unitno] out of [drive], unless a file is open on it
detach: mov     byte [attarg + ATT.what], ATT_NONE
        call    attach
        jnc     .gone
        die     m_busy
.gone:  mov     bl, [unitno]
        call    unit

; The unit ES:SI lets go of its image: the file is closed
release:
        push    es
        push    si
        xor     bx, bx
        xchg    bx, [es:si + U.sft + 2]
        mov     cx, [es:si + U.sft]
        or      byte [es:si + U.flags], 2
        push    bx                      ; what DOS has of that disk in its
        push    cx                      ; buffers may be old: writing nothing
        mov     es, bx                  ; (INT 26h) makes it forget that
        mov     bx, cx
        les     bx, [es:bx + S_DEV]
        mov     al, [es:bx + P_DRIVE]
        call    forget
        pop     cx
        pop     dx                      ; DX:CX = its entry, the BXth
        xor     bx, bx
.look:  push    bx
        push    cx
        push    dx
        mov     ax, 0x1216
        int     0x2F
        pop     dx
        pop     cx
        pop     bx
        jc      .lost
        cmp     di, cx
        jne     .next
        mov     ax, es
        cmp     ax, dx
        je      .found
.next:  inc     bl
        jnz     .look
        jmp     short .lost
.found: xchg    ax, bx                  ; a handle for it, to close
        mov     es, [psp]
        les     di, [es:0x34]
        xor     bx, bx
.free:  cmp     byte [es:di + bx], 0xFF
        je      .slot
        inc     bx
        jmp     .free
.slot:  mov     [es:di + bx], al
        mov     ah, 0x3E
        int     0x21
.lost:  pop     si
        pop     es
        ret

; DOS forgets its buffers of drive AL
forget: push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        mov     bx, packet
        mov     word [packet + 4], 0
        mov     cx, 0xFFFF
        int     0x26
        pop     ax                      ; (the flags it leaves)
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        ret

; The unit [unitno] gets the image: ES:SI = it
fill:   mov     ah, 0x0D                ; all of the file is on the disk
        int     0x21
        mov     al, [dpb + P_DRIVE]
        call    forget
        call    sft
        inc     word [es:di + S_REFS]   ; it stays open when we end
        mov     ax, [mod]
        mov     [es:di + S_PSP], ax
        push    es
        push    di
        mov     bl, [unitno]
        call    unit
        push    si
        mov     di, si
        add     di, U.map
        mov     si, map
        mov     cx, [nfrag]
        inc     cx
        shl     cx, 1
        rep     movsw
        pop     si
        mov     ax, [dpb + P_DEV]
        mov     [es:si + U.dev], ax
        mov     ax, [dpb + P_DEV + 2]
        mov     [es:si + U.dev + 2], ax
        mov     al, [dpb + P_UNIT]
        mov     ah, [dpb + P_MEDIA]
        mov     [es:si + U.hunit], ax
        mov     al, [dpb + P_SHIFT]
        mov     ah, [ro]
        or      ah, 2
        mov     [es:si + U.shift], ax
        mov     ax, [dpb + P_DATA]
        mov     [es:si + U.data], ax
        mov     ax, [base]
        mov     [es:si + U.base], ax
        mov     ax, [base + 2]
        mov     [es:si + U.base + 2], ax
        mov     ax, [size]
        mov     [es:si + U.size], ax
        mov     ax, [size + 2]
        mov     [es:si + U.size + 2], ax
        pop     ax
        pop     dx
        mov     [es:si + U.sft], ax
        mov     [es:si + U.sft + 2], dx
        ret

; ---- the file on its disk ------------------------------------------------------

; ES:DI = the SFT of [handle]
sft:    mov     bx, [handle]
        mov     ax, 0x1220
        int     0x2F
        mov     bl, [es:di]
        mov     bh, 0
        mov     ax, 0x1216
        int     0x2F
        ret

; ES:DI = its SFT: its size, first cluster, and the DPB of its disk
where:  mov     ax, [es:di + S_START]
        mov     [first], ax
        mov     ax, [es:di + S_SIZE]
        mov     [bytes], ax
        mov     ax, [es:di + S_SIZE + 2]
        mov     [bytes + 2], ax
        push    ds
        lds     si, [es:di + S_DEV]
        push    cs
        pop     es
        mov     di, dpb
        mov     cx, 0x18
        rep     movsb
        pop     ds
        ret

; [map] = the file's pieces, [nfrag] of them
pieces: mov     ah, 0x0D
        int     0x21
        mov     ax, [bytes]             ; DX:AX = the last cluster in the file
        mov     dx, [bytes + 2]
        sub     ax, 1
        sbb     dx, 0
        mov     cl, [dpb + P_SHIFT]
        add     cl, 9
        mov     ch, 0
.shr:   shr     dx, 1
        rcr     ax, 1
        loop    .shr
        xchg    ax, cx
        inc     cx                      ; CX = clusters
        mov     ax, [first]
        xor     si, si                  ; SI = the cluster in the file
        mov     di, map
        mov     bx, 0                   ; BX = the one that would go on
.each:  cmp     ax, 2
        jb      .chain
        cmp     ax, [dpb + P_MAXCLUS]
        ja      .chain
        cmp     ax, bx
        je      .goes
        cmp     word [nfrag], MAXFRAG
        jae     .many
        inc     word [nfrag]
        mov     [di], si
        mov     [di + 2], ax
        add     di, 4
.goes:  mov     bx, ax
        inc     bx
        inc     si
        call    nextclus
        loop    .each
        mov     word [di], 0xFFFF
        mov     es, [mod]
        mov     ax, [nfrag]
        cmp     ax, [es:KMD_size + IMG.frags]
        ja      .many
        ret
.many:  die     m_pieces
.chain: die     m_chain

; AX = the cluster after AX, from the FAT
nextclus:
        push    bx
        push    cx
        push    dx
        cmp     word [dpb + P_MAXCLUS], 0xFF6
        ja      .fat16
        mov     bx, ax                  ; 12 bits
        shr     bx, 1
        pushf
        add     bx, ax
        call    .sector
        popf
        mov     ax, [bx]
        jnc     .even
        mov     cl, 4
        shr     ax, cl
.even:  and     ax, 0x0FFF
        jmp     short .ret
.fat16: mov     bl, al
        mov     bh, 0
        shl     bx, 1
        mov     al, ah
        mov     ah, 0
        call    .get
        mov     ax, [bx]
.ret:   pop     dx
        pop     cx
        pop     bx
        ret
.sector:                                ; BX = the byte in the FAT
        mov     ax, bx
        mov     al, ah
        mov     ah, 0
        shr     ax, 1
        and     bx, 511
.get:   add     bx, fatbuf              ; sector AX of the FAT, and the next
        add     ax, [dpb + P_RESERVED]
        cmp     ax, [fatsec]
        je      .have
        mov     [fatsec], ax
        push    bx
        push    si
        push    di
        push    bp
        mov     [packet], ax
        mov     word [packet + 2], 0
        mov     word [packet + 4], 2
        mov     word [packet + 6], fatbuf
        mov     [packet + 8], cs
        mov     bx, packet
        mov     cx, 0xFFFF
        mov     al, [dpb + P_DRIVE]
        int     0x25
        pop     bp                      ; (the flags it leaves)
        pop     bp
        pop     di
        pop     si
        pop     bx
        jnc     .have
        die     m_read
.have:  ret

; ---- what is in it --------------------------------------------------------------

; Sector DX:AX of the file to buf; carry if there is none
readbuf:
        mov     cx, 9
.shl:   shl     ax, 1
        rcl     dx, 1
        loop    .shl
        mov     cx, dx
        mov     dx, ax
        mov     bx, [handle]
        mov     ax, 0x4200
        int     0x21
        mov     dx, buf
        mov     cx, 512
        mov     ah, 0x3F
        int     0x21
        jc      .ret
        cmp     ax, 512
.ret:   ret

identify:
        mov     ax, [bytes]             ; its size in sectors
        mov     dx, [bytes + 2]
        mov     cx, 9
.shr:   shr     dx, 1
        rcr     ax, 1
        loop    .shr
        mov     [size], ax
        mov     [size + 2], dx
        mov     ax, 64                  ; sector 16 of a CD
        xor     dx, dx
        call    readbuf
        jc      .notcd
        cmp     word [buf + 1], 'CD'
        jne     .hsg
        cmp     word [buf + 3], '00'
        je      .cd
.hsg:   cmp     word [buf + 9], 'CD'
        jne     .notcd
        cmp     word [buf + 11], 'RO'
        jne     .notcd
.cd:    mov     byte [iscd], 1
        ret
.notcd: xor     ax, ax
        xor     dx, dx
        call    readbuf
        jc      .unknown
        cmp     word [buf], 0xFF00      ; a CD's sectors with all that is
        jne     .fat                    ; around their data (.BIN)
        cmp     word [buf + 2], 0xFFFF
        jne     .fat
        cmp     word [buf + 10], 0x00FF
        jne     .fat
        die     m_raw
.fat:   call    isfat
        jnc     .ret
        cmp     word [buf + 510], 0xAA55
        jne     .unknown
        mov     si, buf + 446           ; a hard disk: its first partition
        mov     cx, 4                   ; with a FAT
.part:  mov     al, [si + 4]
        cmp     al, 1
        je      .open
        cmp     al, 4
        je      .open
        cmp     al, 6
        je      .open
        cmp     al, 0x0E
        je      .open
        add     si, 16
        loop    .part
.unknown:
        die     m_what
.open:  mov     ax, [si + 8]
        mov     dx, [si + 10]
        mov     [base], ax
        mov     [base + 2], dx
        call    readbuf
        jc      .unknown
        mov     ax, [base]
        mov     dx, [base + 2]
        sub     [size], ax
        sbb     [size + 2], dx
        call    isfat
        jc      .unknown
.ret:   ret

; Is buf the boot sector of a disk with a FAT, 12 or 16 bits? Carry: no. Then
; [size] is its size, and all of it must be there
isfat:  cmp     word [buf + 11], 512
        jne     .no
        mov     al, [buf + 13]
        mov     ah, al
        dec     ah
        js      .no
        test    al, ah
        jnz     .no
        mov     al, [buf + 16]
        dec     al
        cmp     al, 1
        ja      .no
        cmp     word [buf + 22], 0
        je      .no
        cmp     word [buf + 14], 0
        je      .no
        mov     ax, [buf + 19]
        xor     dx, dx
        or      ax, ax
        jnz     .total
        mov     ax, [buf + 32]
        mov     dx, [buf + 34]
.total: cmp     dx, [size + 2]
        jb      .fits
        ja      .short
        cmp     ax, [size]
        ja      .short
.fits:  mov     [size], ax
        mov     [size + 2], dx
        clc
        ret
.short: die     m_short
.no:    stc
        ret

; ---- the modules -------------------------------------------------------------------

; ES, [mod] = the module with the name DS:SI, or carry. Keeps AX
findmod:
        push    ax
        push    si
        mov     bx, KM_LIST
        mov     ax, 0x4C44
        int     0x2F
.next:  les     di, [es:di]
        mov     ax, es
        or      ax, ax
        stc
        jz      .ret
        pop     si
        push    si
        lea     di, [di + KMD.name]
        mov     cx, 4
        repe    cmpsw
        je      .found
        mov     di, KMD.next
        jmp     .next
.found: mov     [mod], es
        clc
.ret:   pop     si
        pop     ax
        ret

; The same, loaded if it is not there; for IMGCD, CDEX too
getmod: call    findmod
        jnc     .have
        call    loadmod
        call    findmod
        jnc     .have
        jmp     .fail
.have:  cmp     si, n_cd
        jne     .ret
        call    cdletters
        cmp     byte [letters], 0xFF
        jne     .ret
        mov     ax, 0x1500
        xor     bx, bx
        int     0x2F
        or      bx, bx
        jnz     .toolate
        mov     si, n_cdex
        call    loadmod
        call    cdletters
        cmp     byte [letters], 0xFF
        jne     .ret
.fail:  mov     ax, 0x4C01              ; LOADMOD has said why
        int     0x21
.toolate:
        die     m_late
.ret:   mov     es, [mod]
        ret

; LOADMOD.COM next to us loads the module DS:SI from there
loadmod:
        push    si
        push    si
        mov     es, [0x2C]              ; our path is behind the environment
        xor     di, di
        xor     ax, ax
        mov     cx, -1
.var:   repne   scasb
        scasb
        jne     .var
        lea     si, [di + 2]
        push    es
        pop     ds
        push    cs
        pop     es
        mov     di, exe
.path:  lodsb
        stosb
        or      al, al
        jnz     .path
        push    cs
        pop     ds
.back:  dec     di
        cmp     di, exe
        jb      .dir
        cmp     byte [di], '\'
        jne     .back
.dir:   inc     di
        mov     cx, di
        sub     cx, exe                 ; the directory's length
        push    cx
        mov     si, n_loadmod
        mov     cx, 12
        rep     movsb
        pop     cx
        mov     di, tail + 1
        mov     al, ' '
        stosb
        mov     si, exe
        rep     movsb
        pop     si                      ; the name, without its blanks
.name:  lodsb
        cmp     al, ' '
        jbe     .named
        stosb
        jmp     .name
.named: mov     al, 13
        stosb
        mov     ax, di
        sub     ax, tail + 2
        mov     [tail], al
        mov     word [exec + 2], tail
        mov     [exec + 4], cs
        mov     word [exec + 6], 0x5C
        mov     [exec + 8], cs
        mov     word [exec + 10], 0x6C
        mov     [exec + 12], cs
        mov     dx, exe
        mov     bx, exec
        mov     ax, 0x4B00
        int     0x21
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        pop     si
        jnc     .ret
        die     m_noload
.ret:   ret

n_disk:         db 'IMGDISK '
n_cd:           db 'IMGCD   '
n_cdex:         db 'CDEX    '
n_loadmod:      db 'LOADMOD.COM', 0

m_crlf:         db 13, 10, '$'
m_ro:           db ', read-only', 13, 10, '$'
m_empty:        db 'empty', 13, 10, '$'
m_nothing:      db 'No images mounted', 13, 10, '$'
m_usage:        db 'MOUNT [[d:] file [/RO] | d: /D]', 13, 10, '$'
m_dos:          db 'MOUNT needs LionsDOS', 13, 10, '$'
m_open:         db 'Cannot open the image', 13, 10, '$'
m_where:        db 'The image must be on a hard disk', 13, 10, '$'
m_self:         db 'The image is on a mounted image itself', 13, 10, '$'
m_what:         db 'Neither an ISO file nor a disk with a FAT', 13, 10, '$'
m_raw:          db 'A raw CD image; only ISO files (2048 bytes a sector) work', 13, 10, '$'
m_short:        db 'The image is cut off', 13, 10, '$'
m_pieces:       db 'The file is in too many pieces: copy it anew, or load IMGDISK or IMGCD', 13, 10
                db 'with a bigger /F:', 13, 10, '$'
m_chain:        db 'The file is damaged, see CHKDSK', 13, 10, '$'
m_read:         db 'Cannot read the FAT', 13, 10, '$'
m_noletter:     db 'No such free drive letter (LASTDRIVE)', 13, 10, '$'
m_full:         db 'No more images: MOUNT d: /D, or load IMGDISK with /U:', 13, 10, '$'
m_cdfull:       db 'There is a CD in it: name its drive to change it, or load IMGCD with /U:', 13, 10, '$'
m_notcd:        db 'Not an IMGCD drive', 13, 10, '$'
m_notours:      db 'No image in that drive', 13, 10, '$'
m_busy:         db 'A file is open on that drive', 13, 10, '$'
m_late:         db 'CDEX does not know IMGCD: load IMGCD before CDEX in AUTOEXEC.BAT', 13, 10, '$'
m_noload:       db 'IMGDISK, IMGCD or CDEX is not loaded, and there is no LOADMOD.COM here', 13, 10, '$'

fatsec:         dw 0xFFFF
cur:            db 0xFF

        absolute $
        alignb  2
bss:
cds:            resd 1
psp:            resw 1
mod:            resw 1
handle:         resw 1
first:          resw 1
bytes:          resd 1
base:           resd 1
size:           resd 1
nfrag:          resw 1
last:           resb 1
drive:          resb 1
unitno:         resb 1
ro:             resb 1
del:            resb 1
iscd:           resb 1
lines:          resb 1
letters:        resb 4
attarg:         resb ATT_size
packet:         resb 10
exec:           resb 14
dpb:            resb 0x18
file:           resb 80
exe:            resb 96
tail:           resb 96
buf:            resb 512
fatbuf:         resb 1024
map:            resb 4 * MAXFRAG + 4
bss_end:
                resb 384
                alignb 16
stack_top:
IMAGE           equ (stack_top - $$ + 0x10F) / 16
