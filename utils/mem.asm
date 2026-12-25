; SPDX-License-Identifier: GPL-3.0-only
; MEM: how memory is used.
;
;   MEM        totals
;   MEM /V     everything in memory, and what each setting of CONFIG.SYS costs
;
; Upper memory (DOS=UMB) comes after the rest, as much again.
;
; Runs on other versions of DOS, too, which tell a little less.
        cpu     8086
        org     0x100

        %include "help.inc"
start:
        helpopt 'MEM', ' [/V]'
        cld
        mov     si, 0x81
.option:
        lodsb
        cmp     al, 13
        je      parsed
        cmp     al, ' '
        je      .option
        cmp     al, 9
        je      .option
        cmp     al, '/'
        jne     usage
        lodsb
        and     al, 0xDF
        cmp     al, 'V'
        jne     usage
        inc     byte [verbose]
        jmp     .option
usage:  mov     dx, t_usage
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21

parsed:
        mov     ah, 0x52
        int     0x21
        mov     [lol], bx
        mov     [lol + 2], es
        mov     ax, [es:bx - 2]
        mov     [firstmcb], ax
        push    word [es:bx + 0x66]     ; upper memory, from DOS 5 on
        mov     ah, 0x30
        int     0x21
        pop     bx
        cmp     al, 5
        jb      .noupper
        mov     [umb], bx
.noupper:
        int     0x12
        mov     cl, 6
        shl     ax, cl
        mov     [top], ax

        cmp     byte [verbose], 0
        je      .walk
        mov     dx, t_head
        call    puts
        mov     ax, 0x60                ; below it: vectors and BIOS data
        mov     si, t_bios
        call    line
        call    nl
        call    settings
.walk:  call    walk

        cmp     byte [verbose], 0
        je      .totals
        call    nl
.totals:
        mov     ax, [top]
        mov     si, t_total
        call    total
        mov     ax, [top]
        sub     ax, [free]
        mov     si, t_used
        call    total
        mov     ax, [free]
        mov     si, t_free
        call    total
        mov     ax, [largest]
        mov     si, t_largest
        call    total
        call    upper
        call    extended
        call    expanded
        mov     ax, 0x4C00
        int     0x21

; ---- DOS itself: from 0060 to the first memory block -------------------
settings:
        mov     ax, [firstmcb]
        sub     ax, 0x60
        mov     cl, 12                  ; DX:AX = bytes
        mov     dx, ax
        shr     dx, cl
        mov     cl, 4
        shl     ax, cl
        mov     es, [lol + 2]
        mov     si, t_lions
        mov     di, 8
        mov     cx, 4
        repe    cmpsw
        je      .ours
        mov     si, t_dos
        call    line32
        jmp     nl

.ours:  mov     [rest], ax
        mov     [rest + 2], dx
        les     bx, [lol]               ; files: add up the chain of tables
        les     bx, [es:bx + 4]
        xor     cx, cx
.table: add     cx, [es:bx + 4]
        les     bx, [es:bx]
        cmp     bx, -1
        jne     .table
        mov     [files], cx
        les     bx, [lol]
        mov     ax, [es:bx + 0x3F]
        mov     [buffers], ax
        ; take the three tables away, what is left is the kernel
        mov     di, files
        mov     bx, 0x10                ; bytes for each one
.away:  mov     ax, [di]
        cmp     di, drives
        jne     .count
        mov     al, [es:0x16]
        mov     ah, 0
        mov     [di], ax
.count: mul     word [es:bx]
        sub     [rest], ax
        sbb     [rest + 2], dx
        add     di, 2
        add     bx, 2
        cmp     bx, 0x16
        jb      .away
        call    farbytes                ; buffers elsewhere are not in it
        add     [rest], ax
        adc     [rest + 2], dx
        mov     ax, [rest]
        mov     dx, [rest + 2]
        mov     si, t_kernel
        call    line32
        call    nl

        mov     ax, [files]
        mul     word [es:0x10]
        mov     si, t_files
        call    line32
        mov     ax, [files]
        call    small
        mov     ax, [es:0x10]
        call    each
        call    farbytes
        mov     cx, ax
        mov     bx, dx
        mov     ax, [buffers]
        mul     word [es:0x12]
        sub     ax, cx
        sbb     dx, bx
        mov     si, t_buffers
        call    line32
        mov     ax, [buffers]
        call    small
        mov     ax, [es:0x18]
        or      ax, ax
        jnz     .far
        mov     ax, [es:0x12]
        call    each
        jmp     short .drives
.far:   mov     si, t_gap               ; BUFFERS=n,,HMA
        call    puts_si
        call    small
        mov     si, t_farhma
        cmp     byte [es:0x17], 0         ; far_hma
        jne     .where
        mov     si, t_farblock
.where: call    puts_si
        call    nl
.drives:
        mov     ax, [drives]
        mul     word [es:0x14]
        mov     si, t_drives
        call    line32
        mov     al, [drives]
        add     al, 'A' - 1
        call    putc
        mov     ax, [es:0x14]
        call    each_

        ; and now the part that nobody uses
        push    es
        les     bx, [lol]
        les     bx, [es:bx + 0x16]      ; directories, 88 bytes per drive
        mov     cx, [drives]
        xor     dx, dx
.drive: test    word [es:bx + 0x43], 0xC000
        jnz     .inuse
        inc     dx
.inuse: add     bx, 88
        loop    .drive
        pop     es
        mov     ax, dx
        or      ax, ax
        jz      .nl
        push    ax
        mov     si, t_unused
        call    puts_si
        call    small
        mov     si, t_equals
        call    puts_si
        pop     ax
        mul     word [es:0x14]
        call    small
        mov     si, t_wasted
        call    puts_si
.nl:    jmp     nl

; DX:AX = bytes of the buffers that are not with the kernel (BUFFERS=n,,HMA)
farbytes:
        mov     ax, 512
        mul     word [es:0x18]
        ret

each:   push    ax                      ; "   59 each", and the next line
        mov     si, t_gap
        call    puts_si
        pop     ax
        call    small
        mov     si, t_each
        call    puts_si
        jmp     nl
each_:  push    ax
        mov     si, t_gap
        call    puts_si
        pop     ax
        call    small
        mov     si, t_each
        jmp     puts_si

; ---- upper memory ------------------------------------------------------
upper:  mov     ax, [umb]
        cmp     ax, 0xFFFF
        je      .ret
        xor     bx, bx                  ; its own totals
        mov     [free], bx
        mov     [largest], bx
        mov     [size], bx
        mov     word [umb], 0xFFFF      ; (no end to stop at)
        mov     es, ax
        add     ax, [es:3]
        inc     ax
        push    ax
        call    nl
        pop     ax
        cmp     byte [verbose], 0
        je      .walk
        push    ax
        mov     dx, t_upper
        call    puts
        mov     dx, t_head
        call    puts
        pop     ax
.walk:  call    walk.from
        cmp     byte [verbose], 0
        je      .totals
        call    nl
.totals:
        mov     ax, [size]
        mov     si, t_utotal
        call    total
        mov     ax, [size]
        sub     ax, [free]
        mov     si, t_used
        call    total
        mov     ax, [free]
        mov     si, t_free
        call    total
        mov     ax, [largest]
        mov     si, t_ulargest
        call    total
.ret:   ret

; ---- memory blocks -----------------------------------------------------
walk:   mov     ax, [firstmcb]
.from:  cmp     ax, [umb]               ; upper memory begins: its first
        jne     .block                  ; header is DOS's
        cmp     byte [verbose], 0
        je      endrun
        call    endrun
        mov     ax, 1
        mov     si, t_system
        call    line
        jmp     nl
.block: mov     es, ax
        mov     [block], ax
        cmp     byte [es:0], 'M'
        je      .good
        cmp     byte [es:0], 'Z'
        je      .good
        mov     dx, t_broken
        jmp     puts
.good:  mov     dx, [es:3]
        inc     dx                      ; DX = paragraphs with the header
        cmp     word [es:1], 8          ; between two upper blocks: only its
        jne     .sized                  ; header is memory
        cmp     word [es:8], 'SC'
        jne     .sized
        cmp     word [block], 0xA000
        jb      .sized
        mov     dx, 1
.sized: add     [size], dx
        mov     ax, [es:1]
        or      ax, ax
        jz      .free
        mov     bx, cs
        cmp     ax, bx                  ; we are gone in a moment
        je      .free
        call    endrun
        cmp     byte [verbose], 0
        je      .next
        mov     ax, [es:1]
        cmp     ax, 8
        je      .dos
        mov     bx, [block]
        inc     bx
        cmp     ax, bx
        jne     .belongs
        mov     ax, dx
        mov     si, t_none
        call    line
        mov     bx, [block]
        call    name
        mov     si, t_program
        call    puts_si
        jmp     short .nl
.belongs:                               ; to the program at AX
        push    ax
        mov     ax, dx
        mov     si, t_none
        call    line
        pop     ax
        mov     bx, ax
        dec     bx
        call    name
        mov     si, t_environment
        mov     es, ax
        mov     bx, [block]
        inc     bx
        cmp     [es:0x2C], bx
        je      .what
        mov     si, t_data
.what:  call    puts_si
.nl:    call    nl
        jmp     short .next
.dos:   cmp     word [es:8], 'SD'
        jne     .system
        call    inside
        jmp     short .next
.system:
        mov     ax, dx
        mov     si, t_system
        cmp     word [es:8], 'LI'       ; DOS=HIGH: our code up there
        jne     .say
        mov     si, t_kernel
.say:   call    line
        jmp     .nl
.free:  add     [run], dx
.next:  mov     es, [block]
        mov     ax, [es:3]
        add     ax, [block]
        inc     ax
        cmp     byte [es:0], 'M'
        je      .from

; A run of free blocks ends: its first header is needed to use it
endrun: push    ax
        push    dx
        mov     ax, [run]
        or      ax, ax
        jz      .ret
        add     [free], ax
        dec     word [free]
        cmp     byte [verbose], 0
        je      .big
        mov     si, t_unusedmem
        call    line
        call    nl
        mov     ax, [run]
.big:   dec     ax
        cmp     ax, [largest]
        jbe     .small
        mov     [largest], ax
.small: mov     word [run], 0
.ret:   pop     dx
        pop     ax
        ret

; Drivers and tables inside of block ES, each with a header of its own
inside: mov     ax, [block]
        mov     bx, ax
        add     bx, [es:3]
        inc     bx
        mov     [blockend], bx
        inc     ax
        mov     cx, 1                   ; the outer header goes to the first
.part:  cmp     ax, [blockend]
        jae     .ret
        mov     es, ax
        mov     dx, [es:3]
        inc     dx
        push    ax
        push    dx
        mov     ax, dx
        add     ax, cx
        push    cx
        mov     si, t_none
        call    line
        mov     al, [es:0]
        cmp     al, 'D'
        je      .driver
        cmp     al, 'I'
        je      .driver
        mov     di, parts               ; MS-DOS keeps its tables here
.kind:  mov     si, [di + 1]
        cmp     al, [di]
        je      .known
        add     di, 3
        cmp     byte [di], 0
        jne     .kind
        mov     si, t_system
.known: call    puts_si
        jmp     short .nl
.driver:
        mov     bx, es
        call    name
        mov     si, t_driver
        call    puts_si
.nl:    call    nl
        pop     cx
        xor     cx, cx
        pop     dx
        pop     ax
        add     ax, dx
        jmp     .part
.ret:   ret

parts:  db      'F'
        dw      t_pfiles
        db      'X'
        dw      t_pfcbs
        db      'B'
        dw      t_pbuffers
        db      'L'
        dw      t_pdrives
        db      'S'
        dw      t_pstacks
        db      'E'
        dw      t_driver
        db      0

; Name in the memory block BX, padded. Keeps AX, ES.
name:   push    ax
        push    es
        mov     es, bx
        mov     bx, 8
.next:  mov     al, [es:bx]
        cmp     al, ' '
        jbe     .pad
        call    putc
        inc     bx
        cmp     bx, 16
        jb      .next
.pad:   cmp     bx, 18
        jae     .ret
        mov     al, ' '
        call    putc
        inc     bx
        jmp     .pad
.ret:   pop     es
        pop     ax
        ret

; ---- beyond 1 MB -------------------------------------------------------
extended:
        les     bx, [lol]
        mov     ax, [es:bx + 0x45]
        or      ax, ax
        jz      .ret
        mov     si, t_extended
        call    kbytes
        mov     ax, 0x4300
        int     0x2F
        cmp     al, 0x80
        jne     .ret
        mov     ax, 0x4310
        int     0x2F
        mov     [xms], bx
        mov     [xms + 2], es
        mov     ah, 8
        xor     bl, bl
        call    far [xms]
        mov     ax, dx
        mov     si, t_xms
        call    kbytes
        mov     ax, 0x3306              ; DOS=HIGH: DOS in the HMA
        int     0x21
        test    dh, 0x10
        jz      .ret
        mov     dx, t_hma
        jmp     puts
.ret:   ret

expanded:
        mov     ax, 0x3567
        int     0x21
        push    cs
        pop     ds
        mov     di, 10
        mov     si, t_emm
        mov     cx, 4
        repe    cmpsw
        jne     .ret
        mov     ah, 0x42
        int     0x67
        or      ah, ah
        jnz     .ret
        push    bx
        mov     ax, dx                  ; pages of 16 KB
        mov     cl, 4
        shl     ax, cl
        mov     si, t_expanded
        call    kbytes
        pop     ax
        mov     cl, 4
        shl     ax, cl
        mov     si, t_ems
        call    kbytes
.ret:   ret

; ---- output ------------------------------------------------------------
total:                                  ; AX paragraphs, text SI after them
        push    ax
        push    si
        call    bytes
        pop     si
        call    puts_si
        pop     ax
        mov     cl, 6
        shr     ax, cl
        call    small
        mov     si, t_kb
        call    puts_si
        jmp     nl
kbytes: push    ax                      ; AX KB likewise
        push    si
        mov     bx, 1024
        mul     bx
        call    number
        pop     si
        call    puts_si
        pop     ax
        call    small
        mov     si, t_kb
        call    puts_si
        jmp     nl
line:   push    si                      ; AX paragraphs and text SI
        call    bytes
        pop     si
        jmp     short puts_si
line32: push    si                      ; DX:AX bytes
        call    number
        pop     si
puts_si:
        push    ax
.next:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .next
.end:   pop     ax
        ret
bytes:  mov     cx, 16                  ; AX paragraphs
        mul     cx
; DX:AX in decimal, 9 wide
number: push    bx
        push    cx
        push    di
        mov     di, digits + 9
        mov     cx, 10
        mov     bx, ax                  ; DX:BX
.digit: mov     ax, dx
        xor     dx, dx
        div     cx
        xchg    ax, bx                  ; BX = new high word
        div     cx
        add     dl, '0'
        dec     di
        mov     [di], dl
        mov     dx, bx
        mov     bx, ax
        or      ax, dx
        jnz     .digit
.pad:   cmp     di, digits
        jbe     .show
        dec     di
        mov     byte [di], ' '
        jmp     .pad
.show:  push    si
        mov     si, digits
        call    puts_si
        pop     si
        pop     di
        pop     cx
        pop     bx
        ret
small:  push    ax                      ; AX in decimal, as it is
        push    bx
        push    cx
        push    dx
        mov     bx, 10
        xor     cx, cx
.digit: xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .digit
.show:  pop     ax
        add     al, '0'
        call    putc
        loop    .show
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret
nl:     mov     al, 13
        call    putc
        mov     al, 10
putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
puts:   mov     ah, 9
        int     0x21
        ret

t_usage:        db 'MEM      how much memory there is', 13, 10
                db 'MEM /V   what is in it, and what the settings of CONFIG.SYS cost', 13, 10, '$'
t_head:         db '    Bytes', 13, 10, '$'
t_bios:         db '  interrupts and BIOS data', 0
t_dos:          db '  DOS', 0
t_kernel:       db '  LIONSDOS.SYS', 0
t_files:        db '  FILES=', 0
t_buffers:      db '  BUFFERS=', 0
t_drives:       db '  LASTDRIVE=', 0
t_gap:          db ', ', 0
t_each:         db ' each', 0
t_farhma:       db ' of them in the HMA', 0
t_farblock:     db ' of them in a block of their own', 0
t_unused:       db '; unused: ', 0
t_equals:       db ' = ', 0
t_wasted:       db ' bytes wasted', 0
t_none:         db '  ', 0
t_program:      db 'program', 0
t_environment:  db 'environment', 0
t_data:         db 'data', 0
t_driver:       db 'driver', 0
t_system:       db '  system', 0
t_unusedmem:    db '  free', 0
t_pfiles:       db 'FILES=', 0
t_pfcbs:        db 'FCBS=', 0
t_pbuffers:     db 'BUFFERS=', 0
t_pdrives:      db 'LASTDRIVE=', 0
t_pstacks:      db 'STACKS=', 0
t_total:        db '  bytes of memory, ', 0
t_used:         db '  in use, ', 0
t_free:         db '  free, ', 0
t_largest:      db '  for the largest program, ', 0
t_extended:     db '  extended memory, ', 0
t_xms:          db '  of it free (XMS), ', 0
t_hma:          db '  DOS is in the high memory area', 13, 10, '$'
t_expanded:     db '  expanded memory (EMS), ', 0
t_ems:          db '  of it free, ', 0
t_kb:           db ' KB', 0
t_upper:        db 'Upper memory', 13, 10, '$'
t_utotal:       db '  bytes of upper memory, ', 0
t_ulargest:     db '  in the largest block, ', 0
t_broken:       db 'Memory blocks are damaged', 13, 10, '$'
t_lions:        db 'LIONSDOS'
t_emm:          db 'EMMXXXX0'
verbose:        db 0
        align   2, db 0
umb:            dw 0xFFFF               ; DOS's header in front of it
free:           dw 0                    ; paragraphs
largest:        dw 0
run:            dw 0
digits:         times 10 db 0
files:          dw 0                    ; keep these three together
buffers:        dw 0
drives:         dw 0

        absolute $
lol:            resw 2
firstmcb:       resw 1
top:            resw 1
rest:           resw 2
block:          resw 1
blockend:       resw 1
size:           resw 1
xms:            resw 2
