; SPDX-License-Identifier: GPL-3.0-only
; FORMAT: a new, empty file system on a diskette or a hard disk partition.
;
;   FORMAT d: [/S] [/Q] [/V:label] [/F:size] [/U]
;
;   /S   put LIONSDOS.SYS and COMMAND.COM on it, to start from
;   /Q   only write a new boot sector, FAT and root directory
;   /V   its label, without asking
;   /F   diskette size in KB: 160 180 320 360 720 1200 1440
;   /U   accepted, as FORMAT always starts afresh
;
; Chooses the parameters as MS-DOS 5 does. Works through the BIOS, beside DOS,
; and then tells LionsDOS to forget what it knew of the disk: it needs
; LionsDOS for that, and to learn where a partition is.
        cpu     8086
        org     0x100

        %include "help.inc"
start:
        helpopt 'FORMAT', ' d: [/S] [/Q] [/V:label] [/F:size] [/U]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        call    dmainit
        mov     ax, cs                  ; Verify Track: a whole track that
        mov     cl, 4                   ; DMA reaches (no 64 KB boundary)
        shl     ax, cl
        add     ax, vbufs
        mov     bx, vbufs
        add     ax, 18 * 512
        jnc     .vbuf
        add     bx, 18 * 512
.vbuf:  mov     [vbuf], bx
        call    options
        mov     ax, 0x4C44              ; LionsDOS?
        xor     bx, bx
        int     0x2F
        or      ax, ax
        jz      .lions
        call    say
        db      'FORMAT needs LionsDOS', 13, 10, 0
        jmp     quit1
.lions: mov     ax, 0x4C44              ; where the drive is
        mov     bx, 3
        mov     dl, [drive]
        int     0x2F
        jc      .bad
        cmp     al, 0xFF
        je      .bad
        cmp     al, 0xFE
        jne     .ours
        call    say
        db      'Cannot format a drive of a loaded driver', 13, 10, 0
        jmp     quit1
.bad:   call    say
        db      'Invalid drive specification', 13, 10, 0
        jmp     quit1
.ours:  mov     [disk], al
        mov     [hidden], cx
        mov     [hidden + 2], dx
        mov     [total], di
        mov     [total + 2], si
        cmp     al, 0x80
        jb      .floppy
        call    harddisk
        jmp     short .go
.floppy:
        call    diskette
.go:    call    layout
        cmp     byte [quick], 0
        jne     .written
        call    say
        db      'Formatting ', 0
        call    putcapacity
        call    nl
        call    lowlevel
        jc      quit1
.written:
        call    say
        db      'Format complete.', 13, 10, 0
        call    getlabel
        call    writefs
        jc      quit1
        mov     ax, 0x4C44              ; DOS must read it anew
        mov     bx, 2
        mov     dl, [drive]
        int     0x2F
        cmp     byte [system], 0
        je      .summary
        call    transfer
        jc      quit1
.summary:
        call    summary
        cmp     byte [disk], 0x80
        jae     quit0
        call    say
        db      13, 10, 'Format another (Y/N)? ', 0
        call    yesno
        jnz     quit0
        call    restore                 ; each diskette from the start:
        xor     ax, ax                  ; DOS's parameters, no bad
        mov     [quick], al             ; clusters, a label asked for anew
        mov     [nbad], ax              ; (unless /V gave it)
        mov     [percent], ax
        and     byte [haslabel], 2
        call    diskette.insert
        jmp     .go

quit0:  call    restore
        mov     ax, 0x4C00
        int     0x21
quit1:  call    restore
        mov     ax, 0x4C01
        int     0x21

usage:  call    say
        db      'FORMAT d: [/S] [/Q] [/V:label] [/F:size]', 13, 10
        db      '  /S  put the system on it   /Q  quick   /V  its label', 13, 10
        db      '  /F  diskette size in KB: 160 180 320 360 720 1200 1440', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21

; ---- the command line ----------------------------------------------------

options:
        mov     si, 0x81
        mov     byte [drive], 0xFF
.next:  lodsb
        cmp     al, ' '
        je      .next
        cmp     al, 9
        je      .next
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .switch
        cmp     byte [si], ':'
        jne     usage
        cmp     byte [drive], 0xFF
        jne     usage
        call    upper
        sub     al, 'A'
        cmp     al, 25
        ja      usage
        mov     [drive], al
        inc     si
        jmp     .next
.switch:
        lodsb
        call    upper
        cmp     al, 'S'
        je      .s
        cmp     al, 'Q'
        je      .q
        cmp     al, 'U'
        je      .next
        cmp     al, 'V'
        je      .v
        cmp     al, 'F'
        jne     usage
        cmp     byte [si], ':'
        jne     usage
        inc     si
        call    getdec
        jc      usage
        mov     bx, formats
.size:  cmp     word [bx], 0
        je      usage
        cmp     ax, [bx]
        je      .found
        add     bx, FMT
        jmp     .size
.found: mov     [fsize], bx
        jmp     .next
.s:     mov     byte [system], 1
        jmp     .next
.q:     mov     byte [quick], 1
        jmp     .next
.v:     cmp     byte [si], ':'
        jne     usage
        inc     si
        call    putlabel
        mov     byte [haslabel], 2      ; (/V: for each diskette)
        jmp     .next
.end:   cmp     byte [drive], 0xFF
        je      usage
        ret

; The label at SI, up to a blank or the end, in upper case to [label]
putlabel:
        mov     di, label
        mov     cx, 11
        mov     al, ' '
        rep     stosb
        mov     di, label
        mov     cx, 11
.char:  mov     al, [si]
        cmp     al, ' '
        jbe     .end
        cmp     al, '/'
        je      .end
        call    upper
        inc     si
        jcxz    .char                   ; too long: the rest is dropped
        stosb
        dec     cx
        jmp     .char
.end:   ret

; ---- what is to be formatted ---------------------------------------------

; A partition: its geometry from the BIOS, the parameters by its size
harddisk:
        mov     ah, 8
        mov     dl, [disk]
        int     0x13
        mov     al, cl
        and     ax, 0x3F
        mov     [spt], ax
        mov     al, dh
        xor     ah, ah
        inc     ax
        mov     [heads], ax
        mov     byte [media], 0xF8
        mov     word [rootents], 512
        mov     ax, [total]             ; FAT12 below 32680 sectors, with
        mov     dx, [total + 2]         ; clusters of 4 KB
        mov     byte [spc], 8
        or      dx, dx
        jnz     .fat16
        cmp     ax, 32680
        jb      .bpbhidden
.fat16: mov     byte [fat16], 1         ; FAT16 with clusters of 2 KB up to
        mov     byte [spc], 4           ; 128 MB, then twice that for each
        mov     cx, 4                   ; doubling
.big:   cmp     dx, cx
        jb      .bpbhidden
        jne     .double
        or      ax, ax
        jz      .bpbhidden
.double:
        cmp     byte [spc], 64          ; 32 KB clusters at most: 2 GB
        jae     .toobig
        shl     byte [spc], 1
        shl     cx, 1
        jmp     .big
.toobig:
        call    say
        db      'The partition is too big for FAT16', 13, 10, 0
        jmp     quit1
.bpbhidden:
        ; the boot sector counts from the table that describes it: the
        ; disk's for a primary partition, its own one for a logical drive
        mov     ax, [hidden]
        mov     dx, [hidden + 2]
        mov     [bpbhid], ax
        mov     [bpbhid + 2], dx
        xor     ax, ax
        xor     dx, dx
        mov     di, scratch
        call    readsec
        jc      .logical
        mov     si, scratch + 446
        mov     cx, 4
.entry: mov     ax, [si + 8]
        cmp     ax, [hidden]
        jne     .next
        mov     ax, [si + 10]
        cmp     ax, [hidden + 2]
        je      .confirm
.next:  add     si, 16
        loop    .entry
.logical:
        mov     ax, [spt]
        mov     [bpbhid], ax
        mov     word [bpbhid + 2], 0
.confirm:
        call    say
        db      13, 10, 'WARNING: everything on hard disk drive ', 0
        mov     al, [drive]
        add     al, 'A'
        call    putc
        call    say
        db      ': will be lost!', 13, 10, 'Proceed with Format (Y/N)? ', 0
        call    yesno
        jz      .yes
        jmp     quit1
.yes:   ret

; A diskette: the size asked for, or the drive's own
diskette:
        mov     bx, [fsize]
        or      bx, bx
        jnz     .chosen
        mov     ah, 8                   ; old BIOSes do not know this call:
        mov     dl, [disk]              ; then it is a 360 KB drive
        push    es
        int     0x13
        pop     es
        mov     al, 1
        jc      .type
        mov     al, bl
.type:  mov     bx, formats
.find:  cmp     word [bx], 0
        je      .default
        cmp     al, [bx + F_drive]
        je      .chosen
        add     bx, FMT
        jmp     .find
.default:
        mov     bx, f360
.chosen:
        mov     [fsize], bx
        mov     al, [bx + F_spt]
        cbw
        mov     [spt], ax
        mov     al, [bx + F_heads]
        mov     [heads], ax
        mov     al, [bx + F_spc]
        mov     [spc], al
        mov     al, [bx + F_root]
        mov     [rootents], ax
        mov     al, [bx + F_media]
        mov     [media], al
        mov     al, [bx + F_spt]
        mul     byte [bx + F_heads]
        mul     word [bx + F_cyls]
        mov     [total], ax
        mov     word [total + 2], 0
        xor     ax, ax
        mov     [bpbhid], ax
        mov     [bpbhid + 2], ax
.insert:
        call    say
        db      'Insert a new diskette for drive ', 0
        mov     al, [drive]
        add     al, 'A'
        call    putc
        call    say
        db      ':', 13, 10, 'and press ENTER when ready...', 0
.key:   mov     ah, 8
        int     0x21
        cmp     al, 13
        jne     .key
        jmp     nl

; Diskette formats: KB, drive type that has it, geometry, parameters
FMT     equ     12
F_kb    equ     0
F_drive equ     2
F_spt   equ     3
F_heads equ     4
F_cyls  equ     5
F_spc   equ     7
F_root  equ     8
F_media equ     9
F_spf   equ     10
F_gap   equ     11
%macro  fmt 10
        dw      %1
        db      %2, %3, %4
        dw      %5
        db      %6, %7, %8, %9, %10
%endmacro
formats:
f360:   fmt     360, 1, 9, 2, 40, 2, 112, 0xFD, 2, 0x50
        fmt     1200, 2, 15, 2, 80, 1, 224, 0xF9, 7, 0x54
        fmt     720, 3, 9, 2, 80, 2, 112, 0xF9, 3, 0x50
        fmt     1440, 4, 18, 2, 80, 1, 224, 0xF0, 9, 0x6C
        fmt     160, 0, 8, 1, 40, 1, 64, 0xFE, 1, 0x58
        fmt     180, 0, 9, 1, 40, 1, 64, 0xFC, 2, 0x50
        fmt     320, 0, 8, 2, 40, 2, 112, 0xFF, 1, 0x58
        dw      0

; ---- the parameters ------------------------------------------------------

; Sectors per FAT, first data sector and clusters, from [total], [spc],
; [rootents], [fat16]
layout:
        mov     ax, [rootents]          ; root directory sectors
        mov     cl, 4
        shr     ax, cl
        mov     [rootsecs], ax
        mov     bx, [fsize]             ; diskettes: from the table
        cmp     byte [disk], 0x80
        jae     .hard
        mov     al, [bx + F_spf]
        cbw
        mov     [spf], ax
        jmp     .data
.hard:  cmp     byte [fat16], 0
        je      .fat12
        ; FAT16: (total - reserved - root) / (256 * spc + 2), rounded up
        mov     ax, [total]
        mov     dx, [total + 2]
        sub     ax, 1
        sbb     dx, 0
        sub     ax, [rootsecs]
        sbb     dx, 0
        mov     bl, [spc]
        xor     bh, bh
        mov     cl, 8
        shl     bx, cl
        add     bx, 2
        add     ax, bx
        adc     dx, 0
        sub     ax, 1
        sbb     dx, 0
        call    divw
        mov     [spf], ax
        jmp     short .data
.fat12: mov     word [spf], 1           ; FAT12: the smallest that fits
.try:   call    .clusters
        mov     ax, [clusters]
        add     ax, 2
        mov     dx, ax
        shr     dx, 1
        add     ax, dx                  ; 1.5 bytes each
        add     ax, 511
        mov     cl, 9
        shr     ax, cl
        cmp     ax, [spf]
        jbe     .data
        inc     word [spf]
        jmp     .try
.data:  call    .clusters
        cmp     word [clusters], 65524  ; FAT16 numbers no more: FFF7h is a
        jbe     .ret                    ; bad one. The rest stays unused.
        mov     ax, 65524
        mov     bl, [spc]
        xor     bh, bh
        mul     bx
        add     ax, [datasec]
        adc     dx, 0
        mov     [total], ax
        mov     [total + 2], dx
        jmp     .data
.ret:   ret
.clusters:
        mov     ax, [spf]               ; first data sector
        shl     ax, 1
        add     ax, 1
        add     ax, [rootsecs]
        mov     [datasec], ax
        mov     cx, ax
        mov     ax, [total]
        mov     dx, [total + 2]
        sub     ax, cx
        sbb     dx, 0
        mov     bl, [spc]
        xor     bh, bh
        call    divw
        mov     [clusters], ax
        ret

; ---- writing -------------------------------------------------------------

; Sector DX:AX of the partition from SI. Carry on failure.
wrel:   add     ax, [hidden]
        adc     dx, [hidden + 2]
        call    writesec
        jnc     .ret
        call    say
        db      'Cannot write to the disk', 13, 10, 0
        stc
.ret:   ret

; Boot sector, FATs and root directory
writefs:
        call    makeserial
        mov     si, bootcode            ; the boot sector
        mov     di, scratch
        mov     cx, 256
        rep     movsw
        mov     word [scratch + 11], 512
        mov     al, [spc]
        mov     [scratch + 13], al
        mov     word [scratch + 14], 1
        mov     byte [scratch + 16], 2
        mov     ax, [rootents]
        mov     [scratch + 17], ax
        mov     ax, [total]
        mov     dx, [total + 2]
        mov     word [scratch + 19], 0
        mov     [scratch + 32], ax
        mov     [scratch + 34], dx
        or      dx, dx
        jnz     .big
        mov     [scratch + 19], ax
        mov     word [scratch + 32], 0
.big:   mov     al, [media]
        mov     [scratch + 21], al
        mov     ax, [spf]
        mov     [scratch + 22], ax
        mov     ax, [spt]
        mov     [scratch + 24], ax
        mov     ax, [heads]
        mov     [scratch + 26], ax
        mov     ax, [bpbhid]
        mov     [scratch + 28], ax
        mov     ax, [bpbhid + 2]
        mov     [scratch + 30], ax
        mov     al, [disk]
        and     al, 0x80
        mov     [scratch + 36], al
        mov     byte [scratch + 38], 0x29
        mov     ax, [serial]
        mov     [scratch + 39], ax
        mov     ax, [serial + 2]
        mov     [scratch + 41], ax
        mov     si, noname
        cmp     byte [label], ' '
        jbe     .nolabel
        mov     si, label
.nolabel:
        mov     di, scratch + 43
        mov     cx, 11
        rep     movsb
        mov     si, t_fat12
        cmp     byte [fat16], 0
        je      .type
        mov     si, t_fat16
.type:  mov     di, scratch + 54
        mov     cx, 8
        rep     movsb
        mov     si, scratch
        xor     ax, ax
        xor     dx, dx
        call    wrel
        jc      .ret
        ; the FATs, sector by sector
        mov     word [fatcopy], 2
        mov     word [fsect], 1
.fat:   mov     word [fatsec], 0
.fatsec:
        call    fatsector
        mov     ax, [fsect]
        xor     dx, dx
        mov     si, scratch
        call    wrel
        jc      .ret
        inc     word [fsect]
        inc     word [fatsec]
        mov     ax, [fatsec]
        cmp     ax, [spf]
        jb      .fatsec
        dec     word [fatcopy]
        jnz     .fat
        ; the root directory: empty but for the label
        mov     cx, [rootsecs]
.root:  push    cx
        call    clearscratch
        cmp     cx, [rootsecs]
        jne     .empty
        cmp     byte [label], ' '
        jbe     .empty
        mov     si, label
        mov     di, scratch
        mov     cx, 11
        rep     movsb
        mov     byte [scratch + 11], 8
        call    dostime
        mov     [scratch + 22], cx
        mov     [scratch + 24], dx
.empty: mov     ax, [fsect]
        xor     dx, dx
        mov     si, scratch
        call    wrel
        pop     cx
        jc      .ret
        inc     word [fsect]
        loop    .root
        clc
.ret:   ret

clearscratch:
        push    cx
        mov     di, scratch
        mov     cx, 256
        xor     ax, ax
        rep     stosw
        pop     cx
        ret

; Sector [fatsec] of a FAT to scratch: the media byte, the end marker of
; cluster 1, and bad clusters
fatsector:
        call    clearscratch
        cmp     word [fatsec], 0
        jne     .bad
        mov     al, [media]
        mov     ah, 0xFF
        mov     [scratch], ax
        mov     byte [scratch + 2], 0xFF
        cmp     byte [fat16], 0
        je      .bad
        mov     byte [scratch + 3], 0xFF
.bad:   mov     si, badlist             ; clusters with bad sectors
        mov     cx, [nbad]
        jcxz    .ret
.each:  lodsw
        push    si
        push    cx
        call    markbad
        pop     cx
        pop     si
        loop    .each
.ret:   ret

; Cluster AX is bad: if its entry is in sector [fatsec], mark it there
markbad:
        cmp     byte [fat16], 0
        jne     .fat16
        mov     cx, 0x0FF7              ; FAT12: 1.5 bytes from 1.5 * AX on,
        test    al, 1                   ; which may span two sectors
        jz      .even
        mov     cx, 0xFF70
.even:  mov     bx, ax
        shr     bx, 1
        add     bx, ax
        call    .put
        inc     bx
        mov     cl, ch
.put:   mov     ax, bx                  ; CL to byte BX of the FAT
        push    cx
        mov     cl, 9
        shr     ax, cl
        pop     cx
        cmp     ax, [fatsec]
        jne     .ret
        push    bx
        and     bx, 511
        or      [scratch + bx], cl
        pop     bx
.ret:   ret
.fat16: mov     bx, ax                  ; FAT16: 256 entries a sector
        mov     al, ah
        xor     ah, ah
        cmp     ax, [fatsec]
        jne     .ret
        xor     bh, bh
        shl     bx, 1
        mov     word [scratch + bx], 0xFFF7
        ret

; ---- low-level formatting and checking -----------------------------------

lowlevel:
        cmp     byte [disk], 0x80
        jb      .floppy
        jmp     verifyhd
.floppy:
        jmp     formatfd

; Format and check each track of the diskette
formatfd:
        call    setdpt
        mov     word [cyl], 0
.cyl:   mov     byte [head], 0
.head:  mov     di, fields              ; C H R N of each sector
        mov     cx, [spt]
        mov     dl, 1
.field: mov     al, [cyl]
        stosb
        mov     al, [head]
        stosb
        mov     al, dl
        stosb
        mov     al, 2
        stosb
        inc     dl
        loop    .field
        mov     si, fields              ; through dmabuf: DMA must reach it
        mov     di, [dmabuf]
        mov     cx, 18 * 4
        rep     movsb
        mov     byte [tries], 3
.again: mov     ah, 5
        mov     al, [spt]
        call    trackcall
        jnc     .verify
        dec     byte [tries]
        jnz     .again
        jmp     short .badtrack
.verify:
        mov     ah, 4
        mov     al, [spt]
        call    trackcall
        jnc     .next
.badtrack:
        call    badtrack
        jc      .ret
.next:  call    progress
        inc     byte [head]
        mov     al, [head]
        cmp     al, [heads]
        jb      .head
        inc     word [cyl]
        mov     bx, [fsize]
        mov     ax, [cyl]
        cmp     ax, [bx + F_cyls]
        jb      .cyl
        mov     ax, 100
        call    progress.full
        call    nl
        clc
.ret:   ret

; INT 13h AH with AL sectors at [cyl], [head], sector 1, buffer dmabuf
trackcall:
        push    ax
        mov     ch, [cyl]
        mov     cl, [cyl + 1]
        ror     cl, 1
        ror     cl, 1
        or      cl, 1
        mov     dh, [head]
        mov     dl, [disk]
        mov     bx, [dmabuf]
        pop     ax
        cmp     ah, 4
        jne     .buf
        mov     bx, [vbuf]
.buf:   push    ax
        int     0x13
        pop     bx
        jnc     .ret
        push    bx
        xor     ah, ah
        mov     dl, [disk]
        int     0x13
        pop     ax
        stc
.ret:   ret

; The diskette parameters for this format: from the BIOS (AT), or ours (XT)
setdpt: push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:0x1E * 4]
        mov     [olddpt], ax
        mov     ax, [es:0x1E * 4 + 2]
        mov     [olddpt + 2], ax
        pop     es
        mov     bx, [fsize]
        mov     ah, 0x18                ; set the media type
        mov     ch, [bx + F_cyls]
        dec     ch
        mov     cl, [bx + F_spt]
        mov     dl, [disk]
        push    es
        push    di
        int     0x13
        jc      .own
        or      ah, ah
        jnz     .own
        mov     si, di                  ; its table, to change the gap
        push    ds
        push    es
        pop     ds
        mov     di, dpt
        push    cs
        pop     es
        mov     cx, 11
        rep     movsb
        pop     ds
        pop     di
        pop     es
        jmp     short .gap
.own:   pop     di
        pop     es
        push    ds
        lds     si, [olddpt]
        mov     di, dpt
        mov     cx, 11
        rep     movsb
        pop     ds
.gap:   mov     bx, [fsize]
        mov     al, [bx + F_spt]
        mov     [dpt + 4], al
        mov     al, [bx + F_gap]
        mov     [dpt + 7], al
        mov     byte [dpt + 8], 0xF6
        push    es
        xor     ax, ax
        mov     es, ax
        cli
        mov     word [es:0x1E * 4], dpt
        mov     [es:0x1E * 4 + 2], cs
        sti
        pop     es
        mov     byte [dptset], 1
        ret

; Back to the diskette parameters of DOS
restore:
        cmp     byte [dptset], 0
        je      .ret
        push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [olddpt]
        mov     bx, [olddpt + 2]
        cli
        mov     [es:0x1E * 4], ax
        mov     [es:0x1E * 4 + 2], bx
        sti
        pop     es
        mov     byte [dptset], 0
.ret:   ret

; Check each track of the partition
verifyhd:
        mov     ax, [hidden]
        mov     dx, [hidden + 2]
        mov     [pos], ax
        mov     [pos + 2], dx
        mov     ax, [total]
        mov     dx, [total + 2]
        mov     [left], ax
        mov     [left + 2], dx
.next:  mov     ax, [left]
        or      ax, [left + 2]
        jz      .done
        mov     ax, [pos]               ; to the end of this track
        mov     dx, [pos + 2]
        mov     bx, [spt]
        call    divw                    ; BX = sector - 1
        mov     cx, [spt]
        sub     cx, bx
        cmp     word [left + 2], 0
        jne     .count
        cmp     cx, [left]
        jbe     .count
        mov     cx, [left]
.count: mov     [count], cx
        mov     ax, [pos]
        mov     dx, [pos + 2]
        call    chsof                   ; CX, DH
        mov     byte [tries], 3
.again: mov     ah, 4
        mov     al, [count]
        mov     dl, [disk]
        mov     bx, [dmabuf]
        push    cx
        push    dx
        int     0x13
        pop     dx
        pop     cx
        jnc     .good
        push    cx
        push    dx
        xor     ah, ah
        mov     dl, [disk]
        int     0x13
        pop     dx
        pop     cx
        dec     byte [tries]
        jnz     .again
        call    badsectors
        jc      .ret
.good:  mov     ax, [count]
        add     [pos], ax
        adc     word [pos + 2], 0
        sub     [left], ax
        sbb     word [left + 2], 0
        call    progress
        jmp     .next
.done:  mov     ax, 100
        call    progress.full
        call    nl
        clc
.ret:   ret

; CHS of sector DX:AX of the disk: CX and DH as INT 13h wants them
chsof:  push    ax
        push    bx
        mov     bx, [spt]
        call    divw
        inc     bx
        mov     cx, bx
        mov     bx, [heads]
        call    divw
        mov     dh, bl
        mov     ch, al
        ror     ah, 1
        ror     ah, 1
        or      cl, ah
        pop     bx
        pop     ax
        ret

; The [count] sectors at [pos] are bad; carry if they hold the system area
badsectors:
        mov     ax, [pos]
        mov     dx, [pos + 2]
        sub     ax, [hidden]
        sbb     dx, [hidden + 2]
        mov     cx, [count]
        jmp     short markrange

; The track at [cyl], [head] of a diskette is bad
badtrack:
        mov     ax, [cyl]
        mul     word [heads]
        add     al, [head]
        adc     ah, 0
        mul     word [spt]
        mov     cx, [spt]

; CX sectors from DX:AX of the partition are bad: note their clusters.
; Carry if they hold the system area.
markrange:
        mov     [mr_pos], ax
        mov     [mr_pos + 2], dx
        mov     [mr_left], cx
.sector:
        mov     ax, [mr_pos]
        mov     dx, [mr_pos + 2]
        or      dx, dx
        jnz     .data
        cmp     ax, [datasec]
        jae     .data
        call    say
        db      13, 10, 'The system area of the disk is bad: it cannot be used', 13, 10, 0
        stc
        ret
.data:  sub     ax, [datasec]
        sbb     dx, 0
        mov     bl, [spc]
        xor     bh, bh
        call    divw
        add     ax, 2
        mov     bx, [clusters]
        inc     bx
        cmp     ax, bx
        ja      .next
        mov     di, badlist             ; not twice
        mov     cx, [nbad]
        jcxz    .add
        repne   scasw
        je      .next
.add:   mov     di, [nbad]
        cmp     di, MAXBAD
        jb      .room
        call    say                     ; (more would be left free)
        db      13, 10, 'Too many bad sectors: the disk cannot be used', 13, 10, 0
        stc
        ret
.room:  shl     di, 1
        mov     [badlist + di], ax
        inc     word [nbad]
.next:  add     word [mr_pos], 1
        adc     word [mr_pos + 2], 0
        dec     word [mr_left]
        jnz     .sector
        clc
        ret

; "nn percent done" now and then: [done] of [steps]
progress:
        cmp     byte [disk], 0x80
        jae     .hard
        mov     bx, [fsize]             ; tracks
        mov     ax, [bx + F_cyls]
        mul     word [heads]
        mov     bx, ax
        mov     ax, [cyl]
        mul     word [heads]
        add     al, [head]
        adc     ah, 0
        inc     ax
        mov     cx, 100
        mul     cx
        div     bx
        jmp     short .show
.hard:  mov     ax, [total]             ; sectors, in hundredths
        mov     dx, [total + 2]
        mov     bx, 100
        call    divw
        mov     bx, ax
        inc     bx
        mov     ax, [total]
        mov     dx, [total + 2]
        sub     ax, [left]
        sbb     dx, [left + 2]
        call    divw
.show:  cmp     ax, 100
        jbe     .max
.full:
        mov     ax, 100
.max:   cmp     ax, [percent]
        je      .ret
        mov     [percent], ax
        mov     al, 13
        call    putc
        mov     ax, [percent]
        xor     dx, dx
        mov     cx, 3
        call    putdec
        call    say
        db      ' percent done', 0
.ret:   ret

; "720K" or "31.5M"
putcapacity:
        mov     ax, [total]
        mov     dx, [total + 2]
        or      dx, dx
        jnz     .mb
        cmp     ax, 20480
        jae     .mb
        shr     ax, 1
        call    putdecw
        mov     al, 'K'
        jmp     putc
.mb:    mov     bx, 2048
        call    divw
        call    putdecw
        mov     ax, bx                  ; and tenths
        mov     cx, 10
        mul     cx
        mov     cx, 2048
        div     cx
        or      ax, ax
        jz      .whole
        push    ax
        mov     al, '.'
        call    putc
        pop     ax
        call    putdecw
.whole: mov     al, 'M'
        jmp     putc

getlabel:
        cmp     byte [haslabel], 0
        jne     .ret
        call    say
        db      13, 10, 'Volume label (11 characters, ENTER for none)? ', 0
        call    getline
        call    putlabel
        mov     byte [haslabel], 1      ; (asked: again for the next)
.ret:   ret

; A serial number from the date and time, as MS-DOS makes it
makeserial:
        mov     ah, 0x2A
        int     0x21
        push    cx
        push    dx
        mov     ah, 0x2C
        int     0x21
        pop     ax                      ; month and day
        add     ax, dx                  ; seconds and hundredths
        mov     [serial], ax
        pop     ax                      ; year
        add     ax, cx                  ; hours and minutes
        mov     [serial + 2], ax
        ret

; The time and date now, as directory entries have them: CX and DX
dostime:
        mov     ah, 0x2C
        int     0x21
        mov     al, ch                  ; hours << 11 | minutes << 5 | s / 2
        xor     ah, ah
        mov     bx, ax
        mov     al, cl
        mov     cl, 6
        shl     bx, cl
        or      bl, al
        mov     cl, 5
        shl     bx, cl
        mov     al, dh
        shr     al, 1
        or      bl, al
        push    bx
        mov     ah, 0x2A
        int     0x21
        sub     cx, 1980                ; year << 9 | month << 5 | day
        mov     al, dh
        mov     dh, cl
        shl     dh, 1
        xor     ah, ah
        push    cx
        mov     cl, 5
        shl     ax, cl
        pop     cx
        or      al, dl
        mov     dl, al
        or      dh, ah
        pop     cx
        ret

; What DOS now sees on the disk
summary:
        mov     ah, 0x36
        mov     dl, [drive]
        inc     dl
        int     0x21
        cmp     ax, 0xFFFF
        je      .ret
        push    dx                      ; clusters
        mul     cx                      ; bytes per cluster
        mov     [unit], ax
        mov     [avail], bx
        pop     dx
        mul     dx
        call    nl
        call    .bytes
        call    say
        db      ' bytes total disk space', 13, 10, 0
        mov     ax, [nbad]
        or      ax, ax
        jz      .nobad
        mul     word [unit]
        call    .bytes
        call    say
        db      ' bytes in bad sectors', 13, 10, 0
.nobad: cmp     byte [system], 0
        je      .free
        mov     ah, 0x36                ; total - free - bad
        mov     dl, [drive]
        inc     dl
        int     0x21
        sub     dx, bx
        sub     dx, [nbad]
        mov     ax, [unit]
        mul     dx
        call    .bytes
        call    say
        db      ' bytes used by the system', 13, 10, 0
.free:  mov     ax, [avail]
        mul     word [unit]
        call    .bytes
        call    say
        db      ' bytes available on disk', 13, 10, 13, 10, 0
        mov     ax, [unit]
        xor     dx, dx
        call    .bytes
        call    say
        db      ' bytes in each allocation unit.', 13, 10, 0
        mov     ax, [avail]
        xor     dx, dx
        call    .bytes
        call    say
        db      ' allocation units available on disk.', 13, 10, 13, 10
        db      'Volume Serial Number is ', 0
        mov     ax, [serial + 2]
        call    .hex
        mov     al, '-'
        call    putc
        mov     ax, [serial]
        call    .hex
        jmp     nl
.bytes: mov     cx, 11
        jmp     putdec
.hex:   push    ax
        mov     al, ah
        call    puthex
        pop     ax
        call    puthex
.ret:   ret

%define EOFEXIT quit1                   ; (INT 1Eh restored)
        %include "lib.inc"
        %include "system.inc"

bootcode:       incbin "build/boot.bin"
noname:         db 'NO NAME    '
t_fat12:        db 'FAT12   '
t_fat16:        db 'FAT16   '

MAXBAD  equ     512

        align   2
bss:
        absolute bss
olddpt:         resw 2
hidden:         resw 2                  ; first sector of the partition
total:          resw 2                  ; its sectors
bpbhid:         resw 2                  ; hidden sectors as the BPB says
serial:         resw 2
pos:            resw 2
left:           resw 2
mr_pos:         resw 2
mr_left:        resw 1
spt:            resw 1
heads:          resw 1
rootents:       resw 1
rootsecs:       resw 1
spf:            resw 1
datasec:        resw 1
clusters:       resw 1
fsize:          resw 1                  ; the diskette format
cyl:            resw 1
count:          resw 1
fsect:          resw 1
fatsec:         resw 1
fatcopy:        resw 1
nbad:           resw 1
percent:        resw 1
unit:           resw 1
avail:          resw 1
dmabuf:         resw 1
drive:          resb 1
disk:           resb 1
head:           resb 1
spc:            resb 1
media:          resb 1
fat16:          resb 1
quick:          resb 1
system:         resb 1
haslabel:       resb 1
dptset:         resb 1
tries:          resb 1
s_cmd:          resb 1
label:          resb 12
src:            resb 128
dst:            resb 128
hsrc:           resw 1
hdst:           resw 1
got:            resw 1
chunk:          resw 1
dpt:            resb 12
                alignb 2
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
fields:         resb 4 * 18
badlist:        resw MAXBAD
scratch:        resb 512
bss_end:
dmabufs:        resb 1024
vbuf:           resw 1
vbufs:          resb 2 * 18 * 512
