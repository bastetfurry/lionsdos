; SPDX-License-Identifier: GPL-3.0-only
; EMSDISK.SYS: a RAM disk in expanded memory (EMS), for any EMM of LIM EMS
; 3.2 or later. Programs keep the rest of the EMS for themselves.
;
;   DEVICE=EMSDISK.SYS [KB]
;
; KB: 16 to 32752, rounded up to pages of 16 KB; without it 64. One FAT,
; 64 entries in the root directory, as MS-DOS's RAMDRIVE.SYS /A.
;
; A program may have its own pages in the page frame while DOS reads or
; writes this disk, its buffer even in the frame: for each sector the
; mapping is saved (AH=47h), the disk's page mapped where the sector's
; buffer is not, and the mapping put back (AH=48h).
        cpu     8086
        org     0

ROOT    equ     64                      ; entries of the root directory
ROOTSEC equ     ROOT * 32 / 512

header: dw      0xFFFF, 0xFFFF
        dw      0x0000                  ; a block device
        dw      strategy, interrupt
        db      1, 'EMSDISK'

request:        dd 0
handle:         dw 0
frame:          dw 0                    ; segment of the page frame
dir:            db 0                    ; 0: read, 1: write

bpb:            dw 512                  ; bytes per sector
spc:            db 1                    ; sectors per cluster
                dw 1                    ; reserved: the boot sector
                db 1                    ; FATs
                dw ROOT
total:          dw 0                    ; sectors
                db 0xF8                 ; media
fatsec:         dw 0
                dw 32, 1                ; sectors per track, heads
                dd 0, 0                 ; hidden, huge
bpbptr:         dw bpb

strategy:
        mov     [cs:request], bx
        mov     [cs:request + 2], es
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
        les     bx, [request]
        mov     al, [es:bx + 2]
        mov     dx, 0x0100              ; done
        cmp     al, 0
        je      .init
        cmp     al, 1
        je      .media
        cmp     al, 2
        je      .bpb
        cmp     al, 4
        je      .read
        cmp     al, 8
        je      .write
        cmp     al, 9
        je      .write
        mov     dl, 3                   ; unknown command
        jmp     short .error
.init:  call    init
        jmp     short .status
.media: mov     byte [es:bx + 14], 1    ; never changes
        jmp     short .status
.bpb:   mov     word [es:bx + 18], bpb
        mov     [es:bx + 20], cs
        jmp     short .status
.write: mov     byte [dir], 1
        jmp     short .io
.read:  mov     byte [dir], 0
.io:    mov     cx, [es:bx + 18]
        mov     ax, [es:bx + 20]
        cmp     ax, 0xFFFF              ; DOS 4 and later: 32 bits
        jne     .start
        cmp     word [es:bx + 28], 0
        jne     .range
        mov     ax, [es:bx + 26]
.start: mov     si, ax
        add     si, cx
        jc      .range
        cmp     si, [total]
        ja      .range
        les     di, [es:bx + 14]
        call    move
        jnc     .status
        mov     dl, 12                  ; general failure: the EMM refused
        jmp     short .none
.range: mov     dl, 8                   ; sector not found
.none:  les     bx, [request]
        mov     word [es:bx + 18], 0
.error: or      dh, 0x80
.status:
        les     bx, [request]
        mov     [es:bx + 3], dx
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

; CX sectors from sector AX between the disk and ES:DI, [dir] which way.
; Carry if the EMM fails. DS = CS.
move:   mov     dx, di                  ; ES:DI with the smallest offset
        push    cx
        mov     cl, 4
        shr     dx, cl
        pop     cx
        mov     bp, es
        add     bp, dx
        mov     es, bp
        and     di, 15
        mov     si, ax                  ; SI = sector
.next:  or      cx, cx
        jnz     .sector
        ret                             ; (CF clear)
.sector:
        mov     ah, 0x47                ; save the program's mapping
        mov     dx, [handle]
        int     0x67
        or      ah, ah
        jnz     .fail
        call    pick                    ; AL = a page away from ES:DI
        mov     bx, si                  ; BX = the disk's page
        push    cx
        mov     cl, 5
        shr     bx, cl
        pop     cx
        mov     ah, 0x44
        mov     dx, [handle]
        push    ax
        int     0x67
        or      ah, ah
        pop     ax
        jnz     .back
        mov     ah, al                  ; AX = page * 16 KB
        xor     al, al
        shl     ah, 1
        shl     ah, 1
        shl     ah, 1
        shl     ah, 1
        shl     ah, 1
        shl     ah, 1
        mov     bx, si                  ; and the sector in it
        and     bx, 31
        push    cx
        mov     cl, 9
        shl     bx, cl
        add     bx, ax
        mov     cx, 256
        push    si
        push    di
        push    ds
        cmp     byte [dir], 0
        mov     ds, [frame]
        mov     si, bx
        jne     .out
        rep     movsw                   ; read: frame to ES:DI
        jmp     short .moved
.out:   push    es                      ; write: ES:DI to the frame
        push    ds
        pop     es
        pop     ds
        xchg    si, di
        rep     movsw
        push    es
        push    ds
        pop     es
        pop     ds
.moved: pop     ds
        pop     di
        pop     si
        pop     cx
        mov     ah, 0x48                ; the program's mapping back, before
        mov     dx, [handle]            ; the next sector looks at the frame
        int     0x67
        or      ah, ah
        jnz     .fail
        mov     ax, es                  ; next sector, 32 paragraphs on
        add     ax, 32
        mov     es, ax
        inc     si
        dec     cx
        jmp     .next
.back:  mov     ah, 0x48
        mov     dx, [handle]
        int     0x67
.fail:  stc
        ret

; AL = a physical page that the 512 bytes at ES:DI do not touch. Keeps all
; else.
pick:   push    bx
        push    cx
        push    dx
        mov     ax, es                  ; DX:AX = ES:DI linear
        mov     dx, ax
        mov     cl, 4
        shl     ax, cl
        mov     cl, 12
        shr     dx, cl
        add     ax, di
        adc     dx, 0
        mov     bx, [frame]             ; less the frame's
        mov     cx, bx
        push    cx
        mov     cl, 4
        shl     bx, cl
        pop     cx
        push    bx
        mov     bx, cx
        mov     cl, 12
        shr     bx, cl
        mov     cx, bx
        pop     bx
        sub     ax, bx
        sbb     dx, cx
        js      .below
        jnz     .zero                   ; 64 KB or more above it
        test    ah, 0xC0                ; not in its first page
        jnz     .zero
        add     ax, 511                 ; the page after its last one
        mov     al, ah
        mov     cl, 6
        shr     al, cl
        inc     al
        jmp     short .out
.below: add     ax, 512                 ; does it reach into the frame?
        adc     dx, 0
        js      .zero
        or      ax, dx
        jz      .zero
        mov     al, 1
        jmp     short .out
.zero:  xor     al, al
.out:   pop     dx
        pop     cx
        pop     bx
        ret

resident_end:

; ---- start ---------------------------------------------------------------
; ES:BX = the request. Returns DX = status.
init:   mov     word [es:bx + 14], 0    ; nothing kept unless all goes well
        mov     [es:bx + 16], cs
        mov     byte [es:bx + 13], 0
        push    es
        push    bx
        mov     al, [es:bx + 22]        ; our drive letter
        add     [m_drive], al
        lds     si, [es:bx + 18]        ; the line, behind the file name
        call    size
        push    cs
        pop     ds
        mov     dx, m_size
        jc      .fail
        mov     [pages], ax
        mov     ax, 0x3567              ; an EMM there?
        int     0x21
        mov     di, 10
        mov     si, emmname
        mov     cx, 8
        repe    cmpsb
        mov     dx, m_noems
        jne     .fail
        mov     ah, 0x40
        int     0x67
        or      ah, ah
        jnz     .fail
        mov     ah, 0x46
        int     0x67
        or      ah, ah
        jnz     .fail
        mov     dx, m_version
        cmp     al, 0x32
        jb      .fail
        mov     [version], al
        mov     ah, 0x41
        int     0x67
        or      ah, ah
        jnz     .fail
        mov     [frame], bx
        mov     ah, 0x42
        int     0x67
        or      ah, ah
        jnz     .fail
        mov     dx, m_nomem
        cmp     bx, [pages]
        jb      .short
        mov     bx, [pages]
        mov     ah, 0x43
        int     0x67
        or      ah, ah
        jnz     .fail
        mov     [handle], dx
        cmp     byte [version], 0x40    ; EMS 4: a name for the handle
        jb      .named
        mov     ax, 0x5301
        mov     si, oem
        int     0x67
.named: call    format
        jc      .lost
        pop     bx
        pop     es
        mov     byte [es:bx + 13], 1
        mov     word [es:bx + 14], resident_end
        mov     word [es:bx + 18], bpbptr
        mov     [es:bx + 20], cs
        mov     ax, [pages]             ; "drive C:, 512 KB of EMS"
        mov     cl, 4
        shl     ax, cl
        mov     di, m_kb
        call    decimal
        mov     dx, m_ok
        call    puts
        mov     dx, 0x0100
        ret
.short: mov     ax, bx                  ; how much there is
        mov     cl, 4
        shl     ax, cl
        mov     di, m_free
        call    decimal
        mov     dx, m_nomem
        jmp     short .fail
.lost:  mov     ah, 0x45
        mov     dx, [handle]
        int     0x67
        mov     dx, m_failed
.fail:  call    puts
        pop     bx
        pop     es
        mov     dx, 0x810C              ; general failure: not installed
        ret

puts:   push    dx
        mov     dx, m_name
        mov     ah, 9
        int     0x21
        pop     dx
        mov     ah, 9
        int     0x21
        ret

; KB from the line at DS:SI, rounded up to pages: AX. Carry if bad.
size:   lodsb                           ; past the file name
        cmp     al, ' '
        ja      size
.blank: cmp     al, 13
        je      .default
        cmp     al, 10
        je      .default
        or      al, al
        je      .default
        cmp     al, ' '
        ja      .num
        lodsb
        jmp     .blank
.default:
        mov     ax, 64 / 16
        clc
        ret
.num:   dec     si
        xor     ax, ax
        xor     cx, cx                  ; CX = digits
.digit: mov     bl, [si]
        sub     bl, '0'
        jb      .end
        cmp     bl, 9
        ja      .end
        inc     si
        inc     cx
        mov     dx, 10
        mul     dx
        jc      .bad
        add     al, bl
        adc     ah, 0
        jc      .bad
        jmp     .digit
.end:   mov     bl, [si]                ; nothing but the number
        cmp     bl, ' '
        ja      .bad
        jcxz    .bad
        cmp     ax, 16
        jb      .bad
        cmp     ax, 32752
        ja      .bad
        add     ax, 15
        mov     cl, 4
        shr     ax, cl
        clc
        ret
.bad:   stc
        ret

; Lay the disk out and write boot sector, FAT and root directory. Carry
; if the EMM fails.
format: mov     ax, [pages]
        mov     cl, 5
        shl     ax, cl
        mov     [total], ax
        sub     ax, 1 + ROOTSEC         ; AX = room for FAT and data
        mov     bx, ax
        mov     cl, 0                   ; clusters of 2^CL sectors
.spc:   mov     ax, bx
        shr     ax, cl
        cmp     ax, 4084
        jbe     .spcok
        inc     cl
        jmp     .spc
.spcok: mov     dl, 1
        shl     dl, cl
        mov     [spc], dl
        add     ax, 2                   ; FAT12: 1.5 bytes each
        mov     dx, 3
        mul     dx
        add     ax, 1023
        adc     dx, 0
        mov     cx, 1024
        div     cx
        mov     [fatsec], ax

        push    cs
        pop     es
        mov     di, sector              ; boot sector
        xor     ax, ax
        mov     cx, 256
        rep     stosw
        mov     di, sector
        mov     ax, 0x3CEB              ; jmp short to a halt
        stosw
        mov     al, 0x90
        stosb
        mov     si, oem
        mov     cx, 8
        rep     movsb
        mov     si, bpb
        mov     cx, 19
        rep     movsb
        mov     word [sector + 0x3E], 0xFEEB
        mov     word [sector + 510], 0xAA55
        xor     ax, ax
        call    put
        jc      .ret
        mov     di, sector              ; the FAT
        xor     ax, ax
        mov     cx, 256
        rep     stosw
        mov     word [sector], 0xFFF8
        mov     byte [sector + 2], 0xFF
        mov     ax, 1
        mov     cx, [fatsec]
.fat:   call    put
        jc      .ret
        mov     word [sector], 0
        mov     byte [sector + 2], 0
        inc     ax
        loop    .fat
        mov     si, label               ; the root directory, with a label
        mov     di, sector
        mov     cx, 11
        rep     movsb
        mov     byte [sector + 11], 0x08
        mov     word [sector + 24], 0x0021      ; 1-1-1980
        mov     cx, ROOTSEC
.root:  call    put
        jc      .ret
        push    ax
        push    cx
        mov     di, sector
        xor     ax, ax
        mov     cx, 16
        rep     stosw
        pop     cx
        pop     ax
        inc     ax
        loop    .root
.ret:   ret

; The sector buffer to disk sector AX. Keeps AX, CX.
put:    push    ax
        push    cx
        push    es
        mov     byte [dir], 1
        push    cs
        pop     es
        mov     di, sector
        mov     cx, 1
        call    move
        pop     es
        pop     cx
        pop     ax
        ret

; AX in decimal at DI, ending in '$'
decimal:
        mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.put:   pop     ax
        add     al, '0'
        mov     [di], al
        inc     di
        loop    .put
        mov     si, m_kbtail
.tail:  lodsb
        mov     [di], al
        inc     di
        cmp     al, '$'
        jne     .tail
        ret

emmname:        db 'EMMXXXX0'
oem:            db 'EMSDISK '
label:          db 'EMSDISK    '
pages:          dw 0
version:        db 0
m_name:         db 'EMSDISK: $'
m_ok:           db 'drive '
m_drive:        db 'A:, '
m_kb:           times 12 db '$'
m_kbtail:       db ' KB', 13, 10, '$'
m_size:         db 'size: 16 to 32752 KB', 13, 10, '$'
m_noems:        db 'no EMS', 13, 10, '$'
m_version:      db 'needs EMS 3.2', 13, 10, '$'
m_nomem:        db 'not enough EMS free, only '
m_free:         times 12 db '$'
m_failed:       db 'the EMM failed', 13, 10, '$'
sector:         times 512 db 0
