; SPDX-License-Identifier: GPL-3.0-only
; FCB calls, run in place of COMMAND.COM on LionsDOS and MS-DOS 5.
        cpu     8086
        org     0x100
%include "log.inc"
%macro CALLF 1-2 fcb                    ; function, FCB; logs the result
        mov     dx, %2
        mov     ah, %1
        int     0x21
        mov     [v_res], al
        call    show
%endmacro
%macro NAME 2                           ; new FCB: drive, "NAME    EXT"
        mov     si, %%n
        mov     al, %1
        call    setname
        jmp     %%go
%%n:    db      %2
%%go:   LOG     10, '--- ', %2, 10
%endmacro
%macro DTA 1
        mov     dx, %1
        mov     ah, 0x1A
        int     0x21
%endmacro

start:  mov     sp, stack_top
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     di, pattern
        xor     ax, ax
        mov     cx, PATTERN / 2
.fill:  stosw
        add     ax, 0x4D3B
        loop    .fill
        xor     ax, ax
        mov     cx, 4096                ; readbuf follows
        rep     stosw
        mov     cx, 1992
        mov     dx, 0x0315
        mov     ah, 0x2B
        int     0x21
        mov     cx, 0x0C22              ; a fixed time, not near midnight
        mov     dx, 0x0B00              ; MS-DOS rounds down, so an odd second
        mov     ah, 0x2D
        int     0x21
        DTA     pattern

        NAME    0, 'NOFILE  DAT'
        CALLF   0x0F                    ; open
        CALLF   0x11                    ; search
        CALLF   0x13                    ; delete
        CALLF   0x23                    ; size
        NAME    0, 'one     dat'        ; lower case
        CALLF   0x16                    ; create
        CALLF   0x15                    ; write three records
        CALLF   0x15
        CALLF   0x15
        CALLF   0x10                    ; close
        NAME    1, 'ONE     DAT'
        CALLF   0x0F
        DTA     readbuf
        mov     cx, 5                   ; read past the end
.seq:   push    cx
        CALLF   0x14
        call    sum
        pop     cx
        loop    .seq
        mov     word [fcb + 12], 0      ; back to record 1
        mov     byte [fcb + 32], 1
        CALLF   0x14
        call    sum
        CALLF   0x24                    ; current position as random record
        CALLF   0x10
        CALLF   0x14                    ; after closing
        ; records of another size
        NAME    0, 'RAN     DAT'
        CALLF   0x16
        mov     word [fcb + 14], 100
        DTA     pattern + 10
        mov     word [fcb + 33], 5      ; leaves a gap
        CALLF   0x22
        CALLF   0x22
        mov     word [fcb + 33], 300    ; block 2
        CALLF   0x22
        CALLF   0x10
        CALLF   0x23
        CALLF   0x0F
        mov     word [fcb + 14], 100
        DTA     readbuf
        mov     word [fcb + 33], 300
        CALLF   0x21
        call    sum
        CALLF   0x14
        call    sum
        mov     word [fcb + 33], 301
        CALLF   0x21
        mov     word [fcb + 14], 70     ; a partial record at the end
        mov     word [fcb + 33], 429
        CALLF   0x21
        call    sum
        mov     word [fcb + 33], 430
        CALLF   0x21
        call    sum
        CALLF   0x10
        ; blocks
        NAME    0, 'BLOCK   DAT'
        CALLF   0x16
        mov     word [fcb + 14], 7
        DTA     pattern
        mov     cx, 1000
        CALLF   0x28
        mov     cx, 3
        CALLF   0x28
        CALLF   0x10
        CALLF   0x0F
        mov     word [fcb + 14], 64
        mov     word [fcb + 33], 0
        mov     byte [fcb + 35], 0
        DTA     readbuf
        mov     cx, 30
        CALLF   0x27
        call    sum
        mov     cx, 100
        CALLF   0x27
        call    sum
        mov     cx, 100
        CALLF   0x27
        mov     cx, 0
        CALLF   0x27
        mov     word [fcb + 33], 20     ; cut it to 20 records
        mov     cx, 0
        CALLF   0x28
        CALLF   0x10
        mov     word [fcb + 14], 1      ; four byte record numbers
        CALLF   0x23
        mov     word [fcb + 14], 0
        CALLF   0x23
        ; the end of the segment
        CALLF   0x0F
        mov     word [fcb + 33], 0
        DTA     0xFFC0
        CALLF   0x14
        CALLF   0x21
        mov     cx, 3
        CALLF   0x27
        DTA     0xFF00
        mov     word [fcb + 33], 0
        mov     cx, 3
        CALLF   0x27
        DTA     readbuf
        ; a file opened twice through copies of the FCB
        NAME    0, 'COPY    DAT'
        CALLF   0x16
        DTA     pattern
        CALLF   0x15
        mov     si, fcb
        mov     di, fcb2
        mov     cx, 37
        rep     movsb
        CALLF   0x15, fcb2
        CALLF   0x10, fcb2
        ; search
        mov     cx, 3
.more:  push    cx
        add     cl, '0'
        mov     [.n + 7], cl
        mov     si, .n
        mov     al, 0
        call    setname
        mov     dx, fcb
        mov     ah, 0x16
        int     0x21
        mov     dx, fcb
        mov     ah, 0x10
        int     0x21
        pop     cx
        loop    .more
        jmp     .created
.n:     db      'FIND   0TXT'
.created:
        DTA     readbuf
        NAME    0, 'FIND????TXT'
        CALLF   0x11
        call    showdta
        CALLF   0x12
        call    showdta
        CALLF   0x12
        call    showdta
        CALLF   0x12
        CALLF   0x12
        ; rename with wildcards
        NAME    0, 'FIND????TXT'
        mov     si, .new
        mov     di, fcb + 17
        mov     cx, 11
        rep     movsb
        CALLF   0x17
        NAME    0, 'FOUN   1???'
        mov     si, .taken
        mov     di, fcb + 17
        mov     cx, 11
        rep     movsb
        CALLF   0x17
        NAME    0, 'NOTHERE ???'
        CALLF   0x17
        ; odd new names, and the directory's own entries
        NAME    0, 'ODD     DAT'
        CALLF   0x16
        CALLF   0x10
        mov     bx, .odd
.oddone:
        NAME    0, 'ODD     DAT'
        mov     si, bx
        mov     di, fcb + 17
        mov     cx, 11
        rep     movsb
        CALLF   0x17
        add     bx, 11
        cmp     bx, .oddend
        jb      .oddone
        NAME    0, 'ODD     DAT'
        CALLF   0x13
        jmp     .renamed
.new:   db      'FOUN?????AB'
.taken: db      'FOUN   2XAB'
.odd:   db      'NUL        ', '           ', 'A B     TXT'
.oddend:
.renamed:
        NAME    0, 'FOUN   ????'
        CALLF   0x13
        CALLF   0x13
        ; attributes
        mov     dx, p_ro
        mov     cx, 1
        mov     ax, 0x4301
        int     0x21
        mov     dx, p_hid
        mov     cx, 2
        mov     ax, 0x4301
        int     0x21
        mov     dx, p_dir
        mov     ah, 0x39
        int     0x21
        NAME    0, 'ONE     DAT'
        CALLF   0x13                    ; read-only
        CALLF   0x16
        CALLF   0x0F
        CALLF   0x15
        CALLF   0x14
        NAME    0, 'COPY    DAT'        ; hidden
        CALLF   0x11
        CALLF   0x0F
        CALLF   0x23
        CALLF   0x13
        NAME    0, 'COPY    DAT'
        CALLF   0x16
        NAME    0, 'DIR        '
        CALLF   0x11
        CALLF   0x0F
        CALLF   0x13
        CALLF   0x16
        ; extended FCBs
        mov     byte [xfcb], 0xFF
        mov     byte [xfcb + 6], 0x16
        NAME    0, 'DIR        '
        CALLF   0x11, xfcb
        call    showdta
        NAME    0, 'COPY    DAT'
        CALLF   0x11, xfcb
        call    showdta
        CALLF   0x13, xfcb
        mov     byte [xfcb + 6], 2
        NAME    0, 'HIDDEN  NEW'
        CALLF   0x16, xfcb
        CALLF   0x10, xfcb
        mov     byte [xfcb + 6], 8      ; volume label
        NAME    0, '???????????'
        CALLF   0x11, xfcb
        NAME    0, 'MY LABEL   '
        CALLF   0x16, xfcb
        CALLF   0x10, xfcb
        NAME    0, 'ANOTHER ONE'
        CALLF   0x16, xfcb
        NAME    0, '???????????'
        CALLF   0x11, xfcb
        call    showdta
        ; drives, devices, other directories
        NAME    9, 'ONE     DAT'
        CALLF   0x0F
        NAME    0, 'NUL        '
        CALLF   0x0F
        CALLF   0x15
        CALLF   0x14
        CALLF   0x10
        mov     dx, p_dir
        mov     ah, 0x3B
        int     0x21
        NAME    0, '..         '
        mov     si, dots
        mov     di, fcb + 17
        mov     cx, 11
        rep     movsb
        CALLF   0x17
        NAME    0, 'ONE     DAT'
        CALLF   0x0F
        CALLF   0x16
        CALLF   0x10
        mov     dx, p_root
        mov     ah, 0x3B
        int     0x21
        ; doubled slashes in paths
        mov     si, slashes
.path:  cmp     byte [si], 0
        je      .paths
        mov     dx, si
        mov     ax, 0x4300
        int     0x21
        SHOW    'attr', cf
        mov     dx, si
        mov     ah, 0x3B                ; only says whether the path is good
        int     0x21
        SHOW    'chdir', ax, cf
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .path
.paths:
        mov     dx, p_ran               ; its gap holds old data
        mov     ah, 0x41
        int     0x21
        SHOW    'delete', cf
        NAME    0, '???????????'        ; fsck complains about a label
        CALLF   0x13, xfcb
        LOG     'END', 10
.halt:  hlt
        jmp     .halt

; FCB with name SI, drive AL, rest zero
setname:
        mov     di, fcb
        stosb
        mov     cx, 11
        rep     movsb
        xor     al, al
        mov     cx, 28
        rep     stosb
        ret
; Result, CX, and the documented part of the FCB
show:   pushf
        push    ax
        mov     [v_c], cx
        xor     ah, ah
        mov     al, [v_res]
        mov     cx, [v_c]
        SHOW    'al', ax, cx
        mov     si, fcb
        mov     cx, 24
        call    dump
        mov     si, fcb + 32
        mov     cx, 5
        call    dump
        LOG     10
        mov     cx, [v_c]
        pop     ax
        popf
        ret
dump:   lodsb
        push    ax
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
        loop    dump
        mov     al, ' '
        out     0xE9, al
        ret
.digit: add     al, 0x90
        daa
        adc     al, 0x40
        daa
        out     0xE9, al
        ret
; Checksum of the read buffer
sum:    mov     si, readbuf
        mov     cx, 4096
        xor     bx, bx
.add:   lodsw
        rol     bx, 1
        add     bx, ax
        loop    .add
        SHOW    'sum', bx
        ret
; Entry found; without the clusters, which need not match
showdta:
        mov     si, readbuf
        mov     cx, 7
        call    dump
        mov     si, readbuf + 7
        mov     cx, 13
        call    dump
        LOG     10
        ret
        log_code
v_res:  db      0
v_c:    dw      0
dots:   db      'DOTS       '
slashes:
        db      '\\ONE.DAT', 0
        db      'A:\\ONE.DAT', 0
        db      'DIR\\ONE.DAT', 0
        db      'A:\DIR\\ONE.DAT', 0
        db      '\DIR//ONE.DAT', 0
        db      '//ONE.DAT', 0
        db      '\/ONE.DAT', 0
        db      'A:/DIR/ONE.DAT', 0
        db      '\\', 0
        db      'A:\\', 0
        db      0
p_ran:  db      'RAN.DAT', 0
p_ro:   db      'ONE.DAT', 0
p_hid:  db      'COPY.DAT', 0
p_dir:  db      'DIR', 0
p_root: db      '\', 0
PATTERN equ     16000
xfcb:   db      0, 0, 0, 0, 0, 0, 0
fcb:    times 40 db 0
fcb2:   times 40 db 0
bss:
        absolute bss
        alignb  2
pattern: resb   PATTERN
readbuf: resb   8192
        resb    1024
stack_top:
