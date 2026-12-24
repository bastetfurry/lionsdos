; SPDX-License-Identifier: GPL-3.0-only
; LSBLK: the disks, their partitions and drive letters (LionsDOS's own,
; after Linux's lsblk).
;
;   LSBLK
;
; #0, #1, ...: the diskette drives, the hard disks, the CD-ROM drives
; (through MSCDEX or CDEX.KMD), as DISKCOPY takes them; #1:2 is partition 2
; of disk #1 (1 to 4 the primary ones, 5 on the logical ones). The size of
; a diskette drive is what its drive takes; that of a CD the disc's. Drive
; letters of hard disks only on LionsDOS (INT 2Fh AX=4C44h).
        cpu     8086
        org     0x100

MAXL    equ     26

start:  cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     si, 0x81                ; /? only
.arg:   lodsb
        cmp     al, ' '
        je      .arg
        cmp     al, 9
        je      .arg
        cmp     al, 13
        je      .mem
        cmp     al, '/'
        jne     .usage
        cmp     byte [si], '?'
        jne     .usage
        mov     si, m_help
        call    puts
        mov     ax, 0x4C00
        int     0x21
.usage: mov     si, m_usage
        call    puts
        mov     ax, 0x4C01
        int     0x21
.mem:   mov     ax, bss_end + 15        ; a buffer on 2 KB: no 64 KB line
        mov     cl, 4                   ; through it
        shr     ax, cl
        mov     dx, cs
        add     ax, dx
        add     ax, 0x7F
        and     al, 0x80
        mov     [dk_bseg], ax
        add     ax, 0x80
        cmp     ax, [2]
        jbe     .room
        mov     si, m_memory
        call    puts
        mov     ax, 0x4C01
        int     0x21

.room:  call    letters
        call    dk_scan
        mov     si, m_head
        call    puts
        mov     si, dk_tab
        xor     bx, bx                  ; the disk's number
.disk:  cmp     bx, [dk_n]
        jae     .end
        mov     [num], bx
        mov     al, '#'
        call    putc
        mov     ax, bx
        xor     dx, dx
        call    putdec
        call    tab
        mov     al, [si + DK.kind]
        mov     ah, 0
        mov     di, ax
        shl     di, 1
        push    si
        mov     si, [kinds + di]
        call    puts
        pop     si
        mov     ax, [si + DK.size]
        mov     dx, [si + DK.size + 2]
        cmp     byte [si + DK.kind], K_CD
        jne     .size
        mov     cx, 2                   ; 2048 bytes a sector: 4 of 512
.x4:    shl     ax, 1
        rcl     dx, 1
        loop    .x4
.size:  call    putsize
        cmp     byte [si + DK.kind], K_CD
        jne     .ours
        mov     al, [si + DK.unit]
        call    putdrv
        jmp     short .line
.ours:  mov     al, [si + DK.unit]
        xor     cx, cx
        xor     dx, dx
        call    drives
.line:  call    nl
        cmp     byte [si + DK.kind], K_HARD
        jne     .next
        push    bx
        mov     word [dk_cb], part
        call    dk_parts
        pop     bx
.next:  add     si, DK_size
        inc     bx
        jmp     .disk
.end:   mov     ax, 0x4C00
        int     0x21

; A partition of disk [num] at SI, as dk_parts gives it
part:   push    si
        call    say
        db      '  #', 0
        mov     ax, [num]
        xor     dx, dx
        call    putdec
        mov     al, ':'
        call    putc
        mov     al, [dk_pnum]
        xor     ah, ah
        call    putdec
        call    tab
        mov     si, types               ; its type's name
.type:  lodsb
        cmp     al, [dk_ptype]
        je      .name
        or      al, al
        jz      .hex
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .type
.hex:   call    say
        db      'type ', 0
        mov     al, [dk_ptype]
        call    puthex
        mov     al, 'h'
        call    putc
        mov     cx, 5
        call    spaces
        jmp     short .sized
.name:  call    puts
.sized: pop     si
        push    si
        mov     ax, [dk_psize]
        mov     dx, [dk_psize + 2]
        call    putsize
        mov     al, [si + DK.unit]
        mov     cx, [dk_pstart]
        mov     dx, [dk_pstart + 2]
        call    drives
        call    nl
        pop     si
        ret

; The drive letters whose disk is BIOS unit AL from sector DX:CX on
drives: push    si
        push    bx
        mov     si, ltab
        xor     bx, bx
.each:  cmp     bl, [nlet]
        jae     .ret
        cmp     al, [si]
        jne     .next
        cmp     cx, [si + 1]
        jne     .next
        cmp     dx, [si + 3]
        jne     .next
        push    ax
        mov     al, bl
        call    putdrv
        pop     ax
.next:  add     si, 5
        inc     bx
        jmp     .each
.ret:   pop     bx
        pop     si
        ret

putdrv: push    ax                      ; "  X:" for drive AL
        call    say
        db      '  ', 0
        add     al, 'A'
        call    putc
        mov     al, ':'
        call    putc
        pop     ax
        ret

; Each drive's disk and first sector: ltab, nlet. On another DOS only the
; diskette drives.
letters:
        mov     ax, 0x4C44
        xor     bx, bx
        int     0x2F
        or      ax, ax
        jnz     .other
        mov     di, ltab
        xor     dx, dx
.each:  push    dx
        push    di
        mov     ax, 0x4C44
        mov     bx, 3
        int     0x2F
        pop     di
        pop     bx
        jc      .ret
        stosb
        mov     ax, cx
        stosw
        mov     ax, dx
        stosw
        mov     dx, bx
        inc     dx
        mov     [nlet], dl
        cmp     dl, MAXL
        jb      .each
.ret:   ret
.other: int     0x11                    ; A: and B:, units 0 and 1, or both
        test    al, 1                   ; on the one there is
        jz      .ret
        mov     byte [nlet], 2
        mov     byte [ltab + 5], 1
        test    al, 0xC0
        jnz     .ret
        mov     byte [ltab + 5], 0
        ret

; The size of DX:AX sectors of 512 bytes, in 9 places: KB, MB, GB
putsize:
        push    cx
        push    bx
        mov     cx, ax
        or      cx, dx
        jnz     .known
        mov     cx, 5
        call    spaces
        mov     al, '?'
        call    putc
        mov     cx, 3
        call    spaces
        jmp     short .ret
.known: shr     dx, 1                   ; KB
        rcr     ax, 1
        mov     bl, 'K'
        mov     cx, 10000
        call    .small
        jb      .put
        mov     bl, 'M'
        call    .div
        jb      .put
        mov     bl, 'G'
        call    .div
.put:   push    ax
        push    dx
        mov     cx, 6                   ; "  nnnn KB"
        call    numlen
        pop     dx
        pop     ax
        call    spaces
        call    putdec
        mov     al, ' '
        call    putc
        mov     al, bl
        call    putc
        mov     al, 'B'
        call    putc
.ret:   pop     bx
        pop     cx
        ret
.div:   push    bx                      ; / 1024; CF if under 10000
        mov     bx, 1024
        call    dk_div
        pop     bx
.small: or      dx, dx
        jnz     .big
        cmp     ax, cx
        ret
.big:   clc
        ret

; CX -= the digits of DX:AX (0 at least)
numlen: push    bx
.digit: mov     bx, 10
        call    dk_div
        jcxz    .some
        dec     cx
.some:  mov     bx, ax
        or      bx, dx
        jnz     .digit
        pop     bx
        ret

tab:    push    cx                      ; blanks up to column 9, one at least
        mov     cx, 9
        sub     cx, [col]
        ja      .some
        mov     cx, 1
.some:  call    spaces
        pop     cx
        ret

spaces: jcxz    .ret
        push    ax
.one:   mov     al, ' '
        call    putc
        loop    .one
        pop     ax
.ret:   ret

putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        inc     word [col]
        cmp     al, 10
        jne     .ret
        mov     word [col], 0
.ret:   ret

nl:     push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret

puts:   push    ax                      ; SI, ends with 0. Keeps SI.
        push    si
.next:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .next
.end:   pop     si
        pop     ax
        ret

say:    push    bp                      ; the text after the CALL. Keeps
        mov     bp, sp                  ; all.
        push    si
        push    ax
        mov     si, [bp + 2]
        call    puts
.skip:  lodsb
        or      al, al
        jnz     .skip
        mov     [bp + 2], si
        pop     ax
        pop     si
        pop     bp
        ret

putdec: push    ax                      ; DX:AX in decimal
        push    bx
        push    dx
        mov     bx, 10
        call    dk_div
        push    bx
        mov     bx, ax
        or      bx, dx
        jz      .last
        call    putdec
.last:  pop     ax
        add     al, '0'
        call    putc
        pop     dx
        pop     bx
        pop     ax
        ret

puthex: push    ax                      ; AL in two digits
        push    cx
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     cx
        pop     ax
        push    ax
        and     al, 15
        call    .digit
        pop     ax
        ret
.digit: add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 'A' - '9' - 1
.put:   jmp     putc

        %include "disks.inc"

kinds:  dw      k_floppy, k_hard, k_cd
k_floppy:       db 'diskette     ', 0
k_hard:         db 'hard disk    ', 0
k_cd:           db 'CD-ROM       ', 0
types:  db      0x01, 'FAT12        ', 0
        db      0x04, 'FAT16        ', 0
        db      0x06, 'FAT16        ', 0
        db      0x0E, 'FAT16 (LBA)  ', 0
        db      0x0B, 'FAT32        ', 0
        db      0x0C, 'FAT32 (LBA)  ', 0
        db      0x05, 'extended     ', 0
        db      0x0F, 'extended     ', 0
        db      0x85, 'extended     ', 0
        db      0x07, 'NTFS, exFAT  ', 0
        db      0x82, 'Linux swap   ', 0
        db      0x83, 'Linux        ', 0
        db      0
m_head: db      'Disk     Kind              Size  Drives', 13, 10, 0
m_usage:
        db      'LSBLK takes no parameters', 13, 10, 0
m_memory:
        db      'Insufficient memory', 13, 10, 0
m_help: db      'Lists the disks: diskette drives, hard disks and their partitions,', 13, 10
        db      'CD-ROM drives, with their drive letters.', 13, 10, 13, 10
        db      'LSBLK', 13, 10, 13, 10
        db      'DISKCOPY takes the numbers: #2 the whole disk #2, #2:1 its', 13, 10
        db      'partition 1 (5 on: the logical drives in its extended partition).', 13, 10, 0

        section .bss
bss:
        DISKS_BSS
num:    resw    1
col:    resw    1
nlet:   resb    1
ltab:   resb    5 * MAXL                ; BIOS unit, first sector
        resb    512
stack_top:
bss_end:
