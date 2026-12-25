; SPDX-License-Identifier: GPL-3.0-only
; FDISK: the partition table of a hard disk, at a prompt in the manner of
; Linux's fdisk.
;
;   FDISK [n]        disk n, 1 = the first (default)
;   FDISK [n] /ALL   one partition over all of an empty disk (as much as FAT
;                    can have), to start from: what n, a and w would make
;                    with the defaults (LionsDOS's SETUP uses it). Errorlevel
;                    1 if the disk has partitions already, or it fails
;
; Partitions begin and end at cylinder boundaries, the first one a track into
; the disk, as MS-DOS does it. Logical drives live in one extended partition,
; each behind a table of its own one track before it. On LionsDOS the new
; drive letters are there at once; elsewhere the PC must be restarted.
        cpu     8086
        org     0x100

MAXLOG  equ     23                      ; logical drives, D: to Z:
LREC    equ     14                      ; one of them:
L_ebr   equ     0                       ;   sector of its table
L_start equ     4                       ;   first sector
L_size  equ     8                       ;   sectors
L_type  equ     12

        %include "help.inc"
start:
        helpopt 'FDISK', ' [n] [/ALL]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        call    dmainit
        mov     ax, [dmabuf]
        mov     [ps_buf], ax
        mov     [ps_ds], cs
        mov     si, 0x81
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        cmp     al, 13
        je      .disk
        cmp     al, '/'
        je      .all
        sub     al, '1'
        cmp     al, 3
        ja      usage
        add     [disk], al
.sep:   mov     al, [si]
        cmp     al, 13
        je      .disk
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        jmp     usage
.all:   lodsw                           ; /ALL
        and     ax, 0xDFDF
        cmp     ax, 'AL'
        jne     usage
        lodsb
        and     al, 0xDF
        cmp     al, 'L'
        jne     usage
        mov     word [script], allscript
        jmp     .sep
.disk:  mov     ah, 8
        mov     dl, 0x80
        int     0x13
        jc      .nodisk
        mov     al, [disk]
        and     al, 0x7F
        cmp     al, dl
        jb      .there
.nodisk:
        call    say
        db      'No such hard disk', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21
.there: mov     ah, 8
        mov     dl, [disk]
        int     0x13
        jc      .nodisk
        mov     al, cl
        and     ax, 0x3F
        mov     [spt], ax
        mov     al, dh
        xor     ah, ah
        inc     ax
        mov     [heads], ax
        mul     word [spt]
        mov     [cylsize], ax
        mov     al, ch
        mov     ah, cl
        rol     ah, 1
        rol     ah, 1
        and     ah, 3
        inc     ax
        mov     [cyls], ax
        xor     ax, ax
        xor     dx, dx
        mov     di, mbr
        call    readsec
        jnc     .read
        call    say
        db      'Cannot read the disk', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21
.read:  cmp     word [mbr + 510], 0xAA55
        je      .table
        call    say
        db      'The disk has no partition table yet.', 13, 10, 0
        call    cmd_o.empty
.table: cmp     word [script], 0        ; /ALL: only on an empty disk
        je      .any
        mov     bx, mbr + 446 + 4
.used:  cmp     byte [bx], 0
        jne     endscript
        add     bx, 16
        cmp     bx, mbr + 510
        jb      .used
.any:   call    readlogs
        call    say
        db      'LionsDOS FDISK', 13, 10, 0
        call    cmd_p

main:   call    say
        db      13, 10, 'Command (m for help): ', 0
        call    getline
        jz      main
        lodsb
        call    upper
        mov     bx, commands
.find:  cmp     byte [bx], 0
        je      .unknown
        cmp     al, [bx]
        je      .found
        add     bx, 3
        jmp     .find
.found: call    [bx + 1]
        jmp     main
.unknown:
        call    say
        db      'Unknown command', 13, 10, 0
        jmp     main

commands:
        db      'M'
        dw      cmd_m
        db      'P'
        dw      cmd_p
        db      'N'
        dw      cmd_n
        db      'D'
        dw      cmd_d
        db      'T'
        dw      cmd_t
        db      'A'
        dw      cmd_a
        db      'O'
        dw      cmd_o
        db      'W'
        dw      cmd_w
        db      'Q'
        dw      cmd_q
        db      0

usage:  call    say
        db      'FDISK [n]        the partitions of hard disk n (1 = the first)', 13, 10
        db      'FDISK [n] /ALL   all of an empty disk one partition, to start from', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21

; /ALL: the answers, each ending with 0; then, or when it goes elsewhere,
; it failed
allscript:
        db      'n', 0, 0, 0, 0                 ; primary, first and last cylinder
        db      'a', 0, '1', 0                  ; active
        db      'w', 0                          ; written, and the end
        db      0xFF
endscript:
        call    say
        db      'FDISK /ALL: the disk has partitions already, or it went wrong', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21

cmd_m:  call    say
        db      '  p   print the partitions', 13, 10
        db      '  n   new partition', 13, 10
        db      '  d   delete a partition', 13, 10
        db      '  t   change the type of a partition', 13, 10
        db      '  a   make a partition the one to start from, or not', 13, 10
        db      '  o   new empty partition table', 13, 10
        db      '  w   write the table and quit', 13, 10
        db      '  q   quit without writing', 13, 10, 0
        ret

cmd_q:  call    say
        db      'Nothing was written.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

; ---- the table -----------------------------------------------------------

cmd_p:  call    say
        db      'Disk ', 0
        mov     al, [disk]
        and     ax, 0x7F
        inc     ax
        call    putdecw
        call    say
        db      ': ', 0
        mov     ax, [cyls]
        call    putdecw
        call    say
        db      ' cylinders of ', 0
        mov     ax, [heads]
        call    putdecw
        call    say
        db      ' x ', 0
        mov     ax, [spt]
        call    putdecw
        call    say
        db      ' sectors, ', 0
        mov     ax, [cyls]
        mul     word [cylsize]
        mov     cx, 1
        call    putsize.width
        call    nl
        mov     byte [shown], 0
        mov     si, mbr + 446
        mov     cx, 1
.prim:  cmp     byte [si + 4], 0
        je      .pnext
        call    header
        mov     ax, cx
        mov     bl, [si]
        mov     bh, [si + 4]
        push    cx
        push    si
        mov     cx, [si + 12]
        mov     di, [si + 14]
        mov     dx, [si + 10]
        mov     si, [si + 8]
        call    row
        pop     si
        pop     cx
.pnext: add     si, 16
        inc     cx
        cmp     cx, 4
        jbe     .prim
        mov     si, logs
        mov     cx, [nlog]
        jcxz    .end
        mov     ax, 5
.log:   call    header
        push    ax
        push    cx
        push    si
        xor     bl, bl
        mov     bh, [si + L_type]
        mov     cx, [si + L_size]
        mov     di, [si + L_size + 2]
        mov     dx, [si + L_start + 2]
        mov     si, [si + L_start]
        call    row
        pop     si
        pop     cx
        pop     ax
        inc     ax
        add     si, LREC
        loop    .log
.end:   cmp     byte [shown], 0
        jne     .ret
        call    say
        db      'No partitions.', 13, 10, 0
.ret:   ret

header: cmp     byte [shown], 0
        jne     .ret
        inc     byte [shown]
        call    say
        db      13, 10, ' #  Boot   Start    End      Size  Type', 13, 10, 0
.ret:   ret

; One line: number AX, status BL, type BH, first sector DX:SI, sectors DI:CX
row:    mov     [r_start], si
        mov     [r_start + 2], dx
        mov     [r_size], cx
        mov     [r_size + 2], di
        mov     [r_flags], bx
        xor     dx, dx
        mov     cx, 2
        call    putdec
        call    say
        db      '    ', 0
        mov     al, ' '
        test    byte [r_flags], 0x80
        jz      .boot
        mov     al, '*'
.boot:  call    putc
        mov     ax, [r_start]
        mov     dx, [r_start + 2]
        call    cylof
        xor     dx, dx
        mov     cx, 8
        call    putdec
        mov     ax, [r_start]
        mov     dx, [r_start + 2]
        add     ax, [r_size]
        adc     dx, [r_size + 2]
        sub     ax, 1
        sbb     dx, 0
        call    cylof
        xor     dx, dx
        mov     cx, 7
        call    putdec
        mov     ax, [r_size]
        mov     dx, [r_size + 2]
        call    putsize
        call    say
        db      '  ', 0
        mov     al, [r_flags + 1]
        call    puthex
        mov     bh, al
        mov     al, ' '
        call    putc
        call    typename
        jmp     nl

; Sectors DX:AX as "  20160K" or "    123M"
putsize:
        push    cx
        mov     cx, 9
        call    .width
        pop     cx
        ret
.width: push    ax                      ; CX places
        push    bx
        push    cx
        push    dx
        push    cx
        mov     bl, 'K'
        mov     cx, 1
        cmp     dx, 3
        jb      .kb
        mov     bl, 'M'
        mov     cx, 11
.kb:    shr     dx, 1
        rcr     ax, 1
        loop    .kb
        pop     cx
        call    putdec
        mov     al, bl
        call    putc
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

typename:                               ; BH = type
        mov     si, types
.next:  lodsb
        cmp     al, bh
        je      .found
        or      al, al
        jz      .found                  ; the last one: "unknown"
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .next
.found: jmp     puts

types:  db      1, 'FAT12', 0
        db      4, 'FAT16 up to 32M', 0
        db      5, 'Extended', 0
        db      6, 'FAT16', 0
        db      7, 'NTFS or HPFS', 0
        db      0x0B, 'FAT32', 0
        db      0x0C, 'FAT32 (LBA)', 0
        db      0x0E, 'FAT16 (LBA)', 0
        db      0x0F, 'Extended (LBA)', 0
        db      0x82, 'Linux swap', 0
        db      0x83, 'Linux', 0
        db      0, 'unknown', 0

; Cylinder of sector DX:AX to AX. Keeps all else.
cylof:  push    bx
        push    dx
        mov     bx, [cylsize]
        call    divw
        or      dx, dx
        jz      .ok
        mov     ax, 0xFFFF
.ok:    pop     dx
        pop     bx
        ret

; The extended partition's entry to BX; carry if there is none
findext:
        mov     bx, mbr + 446
.next:  cmp     byte [bx + 4], 5
        je      .ok
        cmp     byte [bx + 4], 0x0F
        je      .ok
        add     bx, 16
        cmp     bx, mbr + 446 + 64
        jb      .next
        stc
        ret
.ok:    clc
        ret

; The logical drives, from the chain of tables in the extended partition
readlogs:
        mov     word [nlog], 0
        call    findext
        jc      .ret
        mov     ax, [bx + 8]
        mov     dx, [bx + 10]
        mov     [extstart], ax
        mov     [extstart + 2], dx
        mov     byte [hops], 64
.next:  push    ax
        push    dx
        mov     di, ebr
        call    readsec
        pop     dx
        pop     ax
        jc      .ret
        cmp     word [ebr + 510], 0xAA55
        jne     .ret
        mov     si, ebr + 446
        cmp     byte [si + 4], 0
        je      .link
        cmp     word [nlog], MAXLOG
        jae     .ret
        push    ax
        mov     ax, LREC
        mul     word [nlog]
        add     ax, logs
        mov     di, ax
        pop     ax
        mov     [di + L_ebr], ax
        mov     [di + L_ebr + 2], dx
        push    ax
        push    dx
        add     ax, [si + 8]
        adc     dx, [si + 10]
        mov     [di + L_start], ax
        mov     [di + L_start + 2], dx
        mov     ax, [si + 12]
        mov     [di + L_size], ax
        mov     ax, [si + 14]
        mov     [di + L_size + 2], ax
        mov     al, [si + 4]
        mov     [di + L_type], al
        pop     dx
        pop     ax
        inc     word [nlog]
.link:  add     si, 16
        cmp     byte [si + 4], 5
        je      .on
        cmp     byte [si + 4], 0x0F
        jne     .ret
.on:    mov     ax, [extstart]
        mov     dx, [extstart + 2]
        add     ax, [si + 8]
        adc     dx, [si + 10]
        dec     byte [hops]
        jnz     .next
.ret:   ret

; ---- new partitions ------------------------------------------------------

cmd_n:  call    say
        db      'p primary, e extended, l logical (default p): ', 0
        call    getline
        mov     al, 'P'
        jz      .kind
        lodsb
        call    upper
.kind:  cmp     al, 'L'
        je      .logical
        mov     [kind], al
        cmp     al, 'P'
        je      .entry
        cmp     al, 'E'
        jne     .what
        call    findext
        jc      .entry
        call    say
        db      'There is an extended partition already.', 13, 10, 0
        ret
.what:  call    say
        db      'Which kind?', 13, 10, 0
        ret
.entry: mov     bx, mbr + 446           ; the first free entry
.free:  cmp     byte [bx + 4], 0
        je      .primary
        add     bx, 16
        cmp     bx, mbr + 446 + 64
        jb      .free
        call    say
        db      'All four entries of the table are taken.', 13, 10, 0
        ret
.primary:
        mov     [entry], bx
        mov     byte [mode], 0
        mov     word [lo], 0
        mov     ax, [cyls]
        dec     ax
        mov     [hi], ax
        jmp     .range
.logical:
        mov     [kind], al
        call    findext
        jnc     .inext
        call    say
        db      'There is no extended partition.', 13, 10, 0
        ret
.inext: cmp     word [nlog], MAXLOG
        jb      .room
        call    say
        db      'No more logical drives.', 13, 10, 0
        ret
.room:  mov     byte [mode], 1
        mov     ax, [bx + 8]
        mov     dx, [bx + 10]
        mov     [extstart], ax
        mov     [extstart + 2], dx
        call    cylof
        mov     [lo], ax
        mov     ax, [bx + 8]
        add     ax, [bx + 12]
        adc     dx, [bx + 14]
        mov     [extend], ax            ; (where it ends: not always at a
        mov     [extend + 2], dx        ; cylinder)
        sub     ax, 1
        sbb     dx, 0
        call    cylof
        mov     [hi], ax
.range: mov     ax, [lo]                ; the first free cylinder
.first: call    isfree
        jnc     .found
        inc     ax
        cmp     ax, [hi]
        jbe     .first
        call    say
        db      'No free space.', 13, 10, 0
        ret
.found: mov     [first], ax
        call    say
        db      'First cylinder (', 0
        mov     ax, [lo]
        call    putdecw
        mov     al, '-'
        call    putc
        mov     ax, [hi]
        call    putdecw
        call    say
        db      ', default ', 0
        mov     ax, [first]
        call    putdecw
        call    say
        db      '): ', 0
        call    getline
        jz      .last
        call    getdec
        jc      .range_err
        or      dx, dx
        jnz     .range_err
        cmp     byte [si], 0
        jne     .range_err
        call    isfree
        jc      .range_err
        mov     [first], ax
.last:  mov     ax, [first]             ; free from there up to
.up:    inc     ax
        cmp     ax, [hi]
        ja      .top
        call    isfree
        jnc     .up
.top:   dec     ax
        mov     [last], ax
        mov     [maxlast], ax
        cmp     byte [kind], 'E'        ; FAT16 ends at 2 GB, as MS-DOS's
        je      .nocap                  ; FDISK knows
        mov     ax, [first]
        mul     word [cylsize]
        add     dx, 64                  ; + 4194304 sectors
        mov     bx, [cylsize]
        call    divw
        or      dx, dx
        jnz     .nocap
        dec     ax
        cmp     ax, [maxlast]
        jae     .nocap
        mov     [maxlast], ax
        mov     [last], ax
.nocap:
        call    say
        db      'Last cylinder or +size K or M (', 0
        mov     ax, [first]
        call    putdecw
        mov     al, '-'
        call    putc
        mov     ax, [maxlast]
        call    putdecw
        call    say
        db      ', default ', 0
        mov     ax, [maxlast]
        call    putdecw
        call    say
        db      '): ', 0
        call    getline
        jz      .make
        cmp     byte [si], '+'
        je      .size
        call    getdec
        jc      .range_err
        cmp     byte [si], 0
        jne     .range_err
        jmp     short .check
.size:  inc     si
        call    getdec
        jc      .range_err
        mov     cx, 1                   ; K: 2 sectors each
        mov     bl, [si]
        or      bl, bl
        jz      .shift
        push    ax
        mov     al, bl
        call    upper
        mov     bl, al
        pop     ax
        inc     si
        cmp     byte [si], 0
        jne     .range_err
        cmp     bl, 'K'
        je      .shift
        cmp     bl, 'M'
        jne     .range_err
        mov     cx, 11
.shift: shl     ax, 1
        rcl     dx, 1
        jc      .range_err
        loop    .shift
        mov     bx, [cylsize]           ; whole cylinders, rounded up
        add     ax, bx
        adc     dx, 0
        sub     ax, 1
        sbb     dx, 0
        call    divw
        or      dx, dx
        jnz     .range_err
        or      ax, ax
        jz      .range_err
        add     ax, [first]
        jc      .range_err
        dec     ax
        xor     dx, dx
.check: or      dx, dx
        jnz     .range_err
        cmp     ax, [first]
        jb      .range_err
        cmp     ax, [maxlast]
        ja      .range_err
        mov     [last], ax
.make:  jmp     makepart
.range_err:
        call    say
        db      'Out of range.', 13, 10, 0
        ret

; Cylinder AX taken, or outside [lo, hi]? Carry if so. Keeps all.
isfree: push    ax
        push    bx
        push    cx
        push    dx
        push    si
        cmp     ax, [lo]
        jb      .used
        cmp     ax, [hi]
        ja      .used
        mov     bx, ax
        cmp     byte [mode], 0
        jne     .logs
        mov     si, mbr + 446
        mov     cx, 4
.entry: cmp     byte [si + 4], 0
        je      .enext
        mov     ax, [si + 8]
        mov     dx, [si + 10]
        call    cylof
        cmp     bx, ax
        jb      .enext
        mov     ax, [si + 8]
        mov     dx, [si + 10]
        add     ax, [si + 12]
        adc     dx, [si + 14]
        sub     ax, 1
        sbb     dx, 0
        call    cylof
        cmp     bx, ax
        jbe     .used
.enext: add     si, 16
        loop    .entry
        jmp     short .free
.logs:  mov     si, logs
        mov     cx, [nlog]
        jcxz    .free
.log:   mov     ax, [si + L_ebr]
        mov     dx, [si + L_ebr + 2]
        call    cylof
        cmp     bx, ax
        jb      .lnext
        mov     ax, [si + L_start]
        mov     dx, [si + L_start + 2]
        add     ax, [si + L_size]
        adc     dx, [si + L_size + 2]
        sub     ax, 1
        sbb     dx, 0
        call    cylof
        cmp     bx, ax
        jbe     .used
.lnext: add     si, LREC
        loop    .log
.free:  clc
        jmp     short .out
.used:  stc
.out:   pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; Make the partition [kind] from cylinder [first] to [last]
makepart:
        mov     ax, [last]              ; [end] = the sector after it
        inc     ax
        mul     word [cylsize]
        mov     [pend], ax
        mov     [pend + 2], dx
        mov     ax, [first]
        mul     word [cylsize]
        cmp     byte [mode], 0
        jne     .logical
        or      ax, ax                  ; not in the track of the table
        jnz     .pstart
        or      dx, dx
        jnz     .pstart
        mov     ax, [spt]
.pstart:
        mov     di, [entry]
        mov     byte [di], 0
        mov     [di + 8], ax
        mov     [di + 10], dx
        push    ax
        push    dx
        lea     di, [di + 1]
        call    chs
        pop     dx
        pop     ax
        call    lengthto                ; DX:AX = sectors
        mov     di, [entry]
        mov     [di + 12], ax
        mov     [di + 14], dx
        mov     bl, 5
        cmp     byte [kind], 'E'
        je      .ptype
        call    sizetype
.ptype: mov     [di + 4], bl
        mov     ax, [pend]
        mov     dx, [pend + 2]
        sub     ax, 1
        sbb     dx, 0
        add     di, 5
        call    chs
        mov     ax, di
        sub     ax, mbr + 446 + 5
        mov     cl, 4
        shr     ax, cl
        inc     ax
        jmp     .made
.logical:
        push    dx
        push    ax
        mov     ax, [extend]            ; not past the extended partition
        mov     dx, [extend + 2]
        cmp     dx, [pend + 2]
        ja      .in
        jb      .clip
        cmp     ax, [pend]
        jae     .in
.clip:  mov     [pend], ax
        mov     [pend + 2], dx
.in:    pop     ax
        pop     dx
        cmp     dx, [extstart + 2]      ; its table: at the cylinder, but not
        ja      .table                  ; in front of the extended partition
        jb      .atext
        cmp     ax, [extstart]
        jae     .table
.atext: mov     ax, [extstart]
        mov     dx, [extstart + 2]
.table: mov     [lebr], ax
        mov     [lebr + 2], dx
        add     ax, [spt]
        adc     dx, 0
        mov     [lstart], ax
        mov     [lstart + 2], dx
        call    lengthto
        or      dx, dx                  ; nothing left after its table
        js      .none
        jnz     .size
        or      ax, ax
        jnz     .size
.none:  call    say
        db      'No free space.', 13, 10, 0
        ret
.size:  mov     [lsize], ax
        mov     [lsize + 2], dx
        call    sizetype
        mov     [ltype], bl
        ; in order of their tables
        mov     si, logs
        mov     cx, [nlog]
        jcxz    .place
.where: mov     ax, [si + L_ebr + 2]
        cmp     ax, [lebr + 2]
        ja      .place
        jb      .after
        mov     ax, [si + L_ebr]
        cmp     ax, [lebr]
        ja      .place
.after: add     si, LREC
        loop    .where
.place: push    si                      ; make room at SI
        mov     ax, LREC
        mul     word [nlog]
        add     ax, logs
        mov     di, ax
        add     di, LREC - 1
        mov     cx, ax
        sub     cx, si
        lea     si, [di - LREC]
        std
        rep     movsb
        cld
        pop     di
        push    di
        mov     si, lrec
        mov     cx, LREC
        rep     movsb
        inc     word [nlog]
        pop     ax
        sub     ax, logs
        mov     bl, LREC
        div     bl
        xor     ah, ah
        add     ax, 5
.made:  push    ax
        call    say
        db      'Partition ', 0
        pop     ax
        call    putdecw
        call    say
        db      ' made.', 13, 10, 0
        ret

; DX:AX = [pend] - DX:AX
lengthto:
        sub     ax, [pend]
        sbb     dx, [pend + 2]
        not     ax
        not     dx
        add     ax, 1
        adc     dx, 0
        ret

; BL = the type for a FAT partition of DX:AX sectors, as MS-DOS chooses it
sizetype:
        mov     bl, 6
        or      dx, dx
        jnz     .ret
        mov     bl, 4
        cmp     ax, 32680
        jae     .ret
        mov     bl, 1
.ret:   ret

; Sector DX:AX as head, sector and cylinder to the three bytes at DI
chs:    push    ax
        push    bx
        push    cx
        push    dx
        mov     bx, [spt]
        call    divw
        inc     bx
        mov     cl, bl
        mov     bx, [heads]
        call    divw
        or      dx, dx
        jnz     .big
        cmp     ax, 1023
        jbe     .ok
.big:   mov     ax, 1023                ; beyond what CHS can say
        mov     bx, [heads]
        dec     bx
        mov     cl, [spt]
.ok:    mov     [di], bl
        mov     [di + 2], al
        ror     ah, 1
        ror     ah, 1
        or      cl, ah
        mov     [di + 1], cl
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; ---- changes -------------------------------------------------------------

; Partition number from the line to AX: primary BX = its entry, carry clear;
; logical SI = its record, carry set. Returns to the command's caller if
; there is no such partition.
number: call    say
        db      'Partition number: ', 0
        call    getline
        jz      .none
        call    getdec
        jc      .none
        or      dx, dx
        jnz     .none
        cmp     byte [si], 0
        jne     .none
        cmp     ax, 1
        jb      .none
        cmp     ax, 4
        ja      .logical
        mov     bx, ax
        dec     bx
        mov     cl, 4
        shl     bx, cl
        add     bx, mbr + 446
        cmp     byte [bx + 4], 0
        je      .none
        clc
        ret
.logical:
        sub     ax, 5
        cmp     ax, [nlog]
        jae     .none
        push    ax
        mov     dx, LREC
        mul     dx
        add     ax, logs
        mov     si, ax
        pop     ax
        add     ax, 5
        stc
        ret
.none:  call    say
        db      'No such partition.', 13, 10, 0
        pop     ax                      ; back to the main loop
        ret

cmd_d:  call    number
        jc      .logical
        cmp     byte [bx + 4], 5
        je      .ext
        cmp     byte [bx + 4], 0x0F
        jne     .clear
.ext:   mov     word [nlog], 0          ; its logical drives go with it
.clear: mov     di, bx
        mov     cx, 8
        xor     ax, ax
        rep     stosw
        jmp     short .done
.logical:
        mov     di, si                  ; close the gap
        add     si, LREC
        mov     ax, LREC
        mul     word [nlog]
        add     ax, logs
        mov     cx, ax
        sub     cx, si
        rep     movsb
        dec     word [nlog]
.done:  call    say
        db      'Deleted.', 13, 10, 0
        ret

cmd_t:  call    number
        pushf
        cmp     byte [bx + 4], 5        ; (BX is no entry for logical drives)
        je      .notext
        cmp     byte [bx + 4], 0x0F
        je      .notext
.ask:   call    say
        db      'Type (hexadecimal): ', 0
        push    si
        push    bx
        call    getline
        call    gethex
        pop     bx
        pop     si
        jc      .bad
        cmp     al, 5
        je      .bad
        cmp     al, 0x0F
        je      .bad
        or      al, al
        jz      .bad
        popf
        jc      .logical
        mov     [bx + 4], al
        ret
.logical:
        mov     [si + L_type], al
        ret
.notext:
        popf
        jc      .ask2
        call    say
        db      'Not for the extended partition.', 13, 10, 0
        ret
.ask2:  pushf
        jmp     .ask
.bad:   popf
        call    say
        db      'Not that type.', 13, 10, 0
        ret

cmd_a:  call    number
        jnc     .primary
        call    say
        db      'Only primary partitions can be started from.', 13, 10, 0
        ret
.primary:
        mov     al, [bx]
        xor     al, 0x80
        mov     si, mbr + 446           ; only one at a time
.clear: mov     byte [si], 0
        add     si, 16
        cmp     si, mbr + 446 + 64
        jb      .clear
        mov     [bx], al
        ret

; The first disk with a DOS partition but none active cannot be started
; from: ask before writing. Carry to go back to the prompt.
startable:
        cmp     byte [disk], 0x80
        jne     .ok
        mov     si, mbr + 446
        xor     bl, bl                  ; a DOS partition seen
.entry: test    byte [si], 0x80
        jnz     .ok
        mov     al, [si + 4]
        cmp     al, 1
        je      .dos
        cmp     al, 4
        je      .dos
        cmp     al, 6
        jne     .next
.dos:   inc     bl
.next:  add     si, 16
        cmp     si, mbr + 446 + 64
        jb      .entry
        or      bl, bl
        jz      .ok
        call    say
        db      'WARNING: no partition is active, so the computer will not start', 13, 10
        db      'from this disk. "a" sets one active.', 13, 10
        db      'Write the table anyway (Y/N)? ', 0
        call    yesno
        jz      .ok
        stc
        ret
.ok:    clc
        ret

cmd_o:  call    say
        db      'New empty partition table.', 13, 10, 0
.empty: mov     di, mbr + 446
        mov     cx, 32
        xor     ax, ax
        rep     stosw
        mov     word [mbr + 510], 0xAA55
        mov     [nlog], ax
        mov     byte [newmbr], 1
        ret

; ---- writing -------------------------------------------------------------

cmd_w:  call    startable
        jnc     .go
        ret
.go:    cmp     byte [newmbr], 0
        je      .code
        mov     si, mbrcode             ; our start code, too
        mov     di, mbr
        mov     cx, 446
        rep     movsb
.code:  mov     si, mbr
        xor     ax, ax
        xor     dx, dx
        call    writesec
        jc      .error
        call    findext
        jc      .written
        mov     ax, [bx + 8]
        mov     dx, [bx + 10]
        mov     [extstart], ax
        mov     [extstart + 2], dx
        mov     si, logs
        mov     cx, [nlog]
        jcxz    .empty
        mov     ax, [si + L_ebr]        ; the first one's table not at the
        cmp     ax, [extstart]          ; start: one there that only links
        jne     .head                   ; to it
        mov     ax, [si + L_ebr + 2]
        cmp     ax, [extstart + 2]
        je      .log
.head:  call    clearebr
        call    linkto
        mov     ax, [extstart]
        mov     dx, [extstart + 2]
        push    si
        mov     si, ebr
        call    writesec
        pop     si
        jc      .error
.log:   call    clearebr
        mov     ax, [si + L_start]
        mov     dx, [si + L_start + 2]
        mov     bx, [si + L_size]
        mov     di, [si + L_size + 2]
        push    si
        mov     si, ebr + 446
        call    setentry
        pop     si
        mov     al, [si + L_type]
        mov     [ebr + 446 + 4], al
        mov     ax, [si + L_start]      ; relative to this table
        sub     ax, [si + L_ebr]
        mov     [ebr + 446 + 8], ax
        mov     ax, [si + L_start + 2]
        sbb     ax, [si + L_ebr + 2]
        mov     [ebr + 446 + 10], ax
        cmp     cx, 1
        je      .wlog
        add     si, LREC                ; the next one
        call    linkto
        sub     si, LREC
.wlog:  mov     ax, [si + L_ebr]
        mov     dx, [si + L_ebr + 2]
        push    si
        mov     si, ebr
        call    writesec
        pop     si
        jc      .error
        add     si, LREC
        loop    .log
        jmp     short .written
.empty: call    clearebr                ; an empty chain
        mov     ax, [extstart]
        mov     dx, [extstart + 2]
        mov     si, ebr
        call    writesec
        jc      .error
.written:
        call    say
        db      'The partition table has been written.', 13, 10, 0
        jmp     tell_dos
.error: call    say
        db      'Cannot write to the disk.', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21

; The second entry of [ebr]: the link to logical drive SI, as a whole
linkto: push    si
        mov     ax, [si + L_ebr]
        mov     dx, [si + L_ebr + 2]
        mov     bx, [si + L_start]
        mov     di, [si + L_start + 2]
        add     bx, [si + L_size]
        adc     di, [si + L_size + 2]
        sub     bx, ax
        sbb     di, dx
        mov     si, ebr + 446 + 16
        call    setentry
        pop     si
        mov     byte [ebr + 446 + 16 + 4], 5
        mov     ax, [si + L_ebr]        ; relative to the extended partition
        sub     ax, [extstart]
        mov     [ebr + 446 + 16 + 8], ax
        mov     ax, [si + L_ebr + 2]
        sbb     ax, [extstart + 2]
        mov     [ebr + 446 + 16 + 10], ax
        ret

clearebr:
        push    cx
        mov     di, ebr
        mov     cx, 256
        xor     ax, ax
        rep     stosw
        mov     word [ebr + 510], 0xAA55
        pop     cx
        ret

; Table entry SI for DI:BX sectors from DX:AX: CHS fields and size, as far
; as they do not depend on where the table is
setentry:
        push    cx
        mov     [si + 12], bx
        mov     [si + 14], di
        lea     di, [si + 1]
        call    chs
        add     ax, bx
        adc     dx, [si + 14]
        sub     ax, 1
        sbb     dx, 0
        lea     di, [si + 5]
        call    chs
        pop     cx
        ret

; Hand DOS the new partitions; show the drive letters they now have
tell_dos:
        mov     ax, 0x4C44
        xor     bx, bx
        int     0x2F
        or      ax, ax
        jnz     .restart
        mov     di, plist
        mov     cx, MAXLOG + 1
        call    ps_find
        mov     di, plist
        mov     ax, 0x4C44
        mov     bx, 1
        int     0x2F
        jc      .busy
        mov     dl, 2                   ; the hard disk drives
.drive: mov     ax, 0x4C44
        mov     bx, 3
        push    dx
        int     0x2F
        pop     bx
        jc      .done
        cmp     al, 0x80
        jb      .next
        cmp     al, 0xFE
        jae     .next
        push    bx
        push    ax
        mov     al, bl
        add     al, 'A'
        call    putc
        call    say
        db      ': disk ', 0
        pop     ax
        and     ax, 0x7F
        inc     ax
        call    putdecw
        mov     ax, di
        mov     dx, si
        call    putsize
        call    nl
        pop     bx
.next:  mov     dx, bx
        inc     dl
        jmp     .drive
.done:  mov     ax, 0x4C00
        int     0x21
.busy:  call    say
        db      'A file is open on a drive that changes.', 13, 10, 0
.restart:
        call    say
        db      'Restart the computer to use the new partitions.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

%define SCRIPT endscript              ; getline takes the /ALL answers
        %include "lib.inc"
        %include "partscan.inc"
PENT_bios       equ 0
PENT_hidden     equ 2
PENT_size       equ 6
PENT            equ 10

mbrcode:        incbin "build/mbr.bin", 0, 446

disk:           db 0x80
script:         dw 0                    ; /ALL: the next answer
newmbr:         db 0

        align   2
bss:
        absolute bss
ps_ds:          resw 1
ps_buf:         resw 1
p_base:         resd 1
p_this:         resd 1
p_left:         resw 1
p_tables:       resb 1
                alignb 2
dmabuf:         resw 1
s_cmd:          resb 1
shown:          resb 1
kind:           resb 1
mode:           resb 1                  ; 0 = primary, 1 = logical
hops:           resb 1
                alignb 2
cyls:           resw 1
heads:          resw 1
spt:            resw 1
cylsize:        resw 1
nlog:           resw 1
entry:          resw 1
lo:             resw 1
hi:             resw 1
first:          resw 1
last:           resw 1
maxlast:        resw 1
extstart:       resd 1
extend:         resd 1
pend:           resd 1
lrec:                                   ; the new logical drive
lebr:           resd 1
lstart:         resd 1
lsize:          resd 1
ltype:          resb 2
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
mbr:            resb 512
ebr:            resb 512
logs:           resb LREC * MAXLOG
plist:          resb PENT * (MAXLOG + 1)
r_start:        resd 1
r_size:         resd 1
r_flags:        resw 1
bss_end:
dmabufs:        resb 1024
