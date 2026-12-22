; SPDX-License-Identifier: GPL-3.0-only
; EMSTEST [d] [/F] [/D]: a program that uses EMS while a RAM disk in EMS
; (EMSDISK.SYS) works under it. Without d, the drive labelled EMSDISK.
;
; Takes 4 pages of its own and maps them into the page frame, filled with
; 40h, 41h, 42h, 43h. Then writes 20000 bytes from frame:1000h (its pages 0
; and 1) to d:\EMSTEST.DAT, reads them back to frame:8000h (pages 2 and 3)
; and checks the whole frame: what it wrote, and its own pages still mapped.
; Prints the free pages before, with its own and after, and "ok" or what
; went wrong.
;
; /F first says which EMS there is, and afterwards writes files of 1, 511,
; 512, 513, 16385 and 40000 bytes and reads them back, then fills the disk
; with files of 4 KB in d:\FILL (999 at most), reads all back and deletes
; them. /D only finds the drive: errorlevel 3 for C:, 0 for none.
; Errorlevel 0 if all went well, else 1.
        cpu     8086
        org     0x100

LEN     equ     20000
FILL    equ     4096

        mov     sp, stack_end
        mov     bx, (prog_end - $$ + 0x100 + 15) / 16  ; 64 KB of buffer behind us
        mov     ax, cs
        add     ax, bx
        mov     [bufseg], ax
        mov     si, 0x81                ; the arguments
.arg:   lodsb
        cmp     al, 13
        je      .args
        cmp     al, ' '
        jbe     .arg
        cmp     al, '/'
        je      .switch
        or      al, 0x20
        mov     [drive], al
        jmp     .arg
.switch:
        lodsb
        and     al, ~0x20
        cmp     al, 'F'
        jne     .d
        mov     byte [full], 1
        jmp     .arg
.d:     cmp     al, 'D'
        jne     .arg
        mov     byte [only], 1
        jmp     .arg
.args:  cmp     byte [drive], 0
        jne     .have
        call    find
.have:  cmp     byte [only], 0
        je      .test
        mov     al, [drive]             ; /D: errorlevel = the drive
        or      al, al
        jz      .none
        sub     al, 'a' - 1
.none:  mov     ah, 0x4C
        int     0x21
.test:  mov     al, [drive]
        or      al, al
        jnz     .named
        mov     dx, m_nodisk
        call    puts
        jmp     fail
.named: mov     [fname], al
        mov     [tname], al
        mov     [dname], al
        cmp     byte [full], 0
        je      frametest
        call    info

frametest:
        call    free
        mov     ah, 0x43                ; 4 pages
        mov     bx, 4
        int     0x67
        or      ah, ah
        jnz     emserr
        mov     [handle], dx
        mov     ah, 0x41
        int     0x67
        mov     [frame], bx
        xor     cx, cx                  ; map and fill them
.map:   mov     ax, 0x4400
        add     al, cl
        mov     bx, cx
        mov     dx, [handle]
        int     0x67
        or      ah, ah
        jnz     emserr
        inc     cx
        cmp     cx, 4
        jb      .map
        call    free
        mov     es, [frame]
        xor     di, di
        mov     ax, 0x4040
        mov     cx, 4
.fill:  push    cx
        mov     cx, 0x2000
        rep     stosw
        add     ax, 0x0101
        pop     cx
        loop    .fill

        mov     ah, 0x3C                ; write from the frame
        xor     cx, cx
        mov     dx, fname
        int     0x21
        jc      doserr
        mov     bx, ax
        push    ds
        mov     ds, [frame]
        mov     dx, 0x1000
        mov     cx, LEN
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      doserr
        mov     ah, 0x3E
        int     0x21
        mov     ax, 0x3D00              ; and back into it
        mov     dx, fname
        int     0x21
        jc      doserr
        mov     bx, ax
        push    ds
        mov     ds, [frame]
        mov     dx, 0x8000
        mov     cx, LEN
        mov     ah, 0x3F
        int     0x21
        pop     ds
        jc      doserr
        cmp     ax, LEN
        jne     doserr
        mov     ah, 0x3E
        int     0x21

        ; what the frame must hold now
        mov     es, [frame]
        xor     di, di
        mov     al, 0x40                ; pages 0 and 1 as filled
        mov     cx, 0x4000
        call    expect
        mov     al, 0x41
        mov     cx, 0x4000
        call    expect
        mov     al, 0x40                ; at 8000h: 1000h..3FFFh of page 0,
        mov     cx, 0x3000              ; then page 1's
        call    expect
        mov     al, 0x41
        mov     cx, LEN - 0x3000
        call    expect
        mov     al, 0x43                ; the rest of page 3
        mov     cx, 0
        sub     cx, di
        call    expect
        mov     dx, m_ok
        call    puts
        call    release
        call    free
        cmp     byte [full], 0
        je      done
        call    files
        jmp     done

; CX bytes at ES:DI must be AL
expect: repe    scasb
        jne     wrong
        ret

wrong:  dec     di
        mov     dx, m_wrong
        call    puts
        mov     ax, di
        call    hex4
        mov     al, ' '
        call    chr
        mov     al, [es:di]
        call    hex2
        call    nl
        jmp     fail
emserr: mov     dx, m_ems
        call    puts
        mov     al, ah
        call    hex2
        call    nl
        jmp     fail
doserr: mov     dx, m_dos
        call    puts
        call    hex2
        call    nl
fail:   call    release
        mov     byte [status], 1
        mov     dx, m_failed
        call    puts
done:   mov     al, [status]
        mov     ah, 0x4C
        int     0x21

release:
        mov     dx, [handle]            ; our pages back
        or      dx, dx
        jz      .ret
        mov     ah, 0x45
        int     0x67
        mov     word [handle], 0
.ret:   ret

free:   mov     ah, 0x42                ; "free 32 of 88"
        int     0x67
        push    dx
        push    bx
        mov     dx, m_free
        call    puts
        pop     ax
        call    dec
        mov     dx, m_of
        call    puts
        pop     ax
        call    dec
        jmp     nl

; "EMS 4.0, page frame D000, 88 pages, free 32, EMSDISK on C:"
info:   mov     dx, m_emsv
        call    puts
        mov     ah, 0x46
        int     0x67
        push    ax
        mov     cl, 4
        shr     al, cl
        add     al, '0'
        call    chr
        mov     al, '.'
        call    chr
        pop     ax
        and     al, 15
        add     al, '0'
        call    chr
        mov     dx, m_frame
        call    puts
        mov     ah, 0x41
        int     0x67
        mov     ax, bx
        call    hex4
        mov     ah, 0x42
        int     0x67
        push    bx
        push    dx
        mov     dx, m_comma
        call    puts
        pop     ax
        call    dec
        mov     dx, m_pages
        call    puts
        pop     ax
        call    dec
        mov     dx, m_on
        call    puts
        mov     al, [drive]
        and     al, ~0x20
        call    chr
        mov     al, ':'
        call    chr
        jmp     nl

; The drive whose label is EMSDISK, C: to Z:, to [drive]
find:   mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        mov     byte [pattern], 'C'
.next:  mov     ah, 0x4E
        mov     cx, 0x08
        mov     dx, pattern
        int     0x21
        jc      .other
        mov     si, dta + 30
        mov     di, label
        mov     cx, 7
        push    ds
        pop     es
        repe    cmpsb
        jne     .other
        mov     al, [pattern]
        or      al, 0x20
        mov     [drive], al
        ret
.other: inc     byte [pattern]
        cmp     byte [pattern], 'Z'
        jbe     .next
        ret

; ---- /F: files -------------------------------------------------------------
files:  mov     word [nameptr], tname
        mov     si, sizes
.one:   lodsw
        or      ax, ax
        jz      .sized
        push    si
        mov     [size], ax
        mov     [seed], ax
        inc     byte [tname + 4]        ; T1, T2, ...
        call    writeone
        jc      .err
        call    checkone
        jc      .err
        pop     si
        jmp     .one
.err:   pop     si
        jmp     ferr
.sized: mov     dx, m_sizes
        call    puts
        mov     byte [tname + 4], '0'   ; delete them
.del:   inc     byte [tname + 4]
        mov     ah, 0x41
        mov     dx, tname
        int     0x21
        jnc     .del

        mov     ah, 0x39                ; fill it with files of 4 KB
        mov     dx, dname
        int     0x21
        jc      ferrd
        mov     word [nameptr], fillnm
        mov     ax, [dname]
        mov     [fillnm], ax
        mov     word [size], FILL
        mov     word [count], 0
.write: mov     ax, [count]
        cmp     ax, 999
        jae     .written
        call    fillname
        mov     [seed], ax
        call    writeone
        jc      .full
        inc     word [count]
        jmp     .write
.full:  mov     ax, [count]             ; the one that did not fit goes
        call    fillname
        mov     ah, 0x41
        mov     dx, fillnm
        int     0x21
.written:
        cmp     word [count], 0
        je      ferr
        xor     ax, ax
.read:  cmp     ax, [count]
        jae     .readall
        push    ax
        call    fillname
        mov     [seed], ax
        call    checkone
        pop     ax
        jc      ferr
        inc     ax
        jmp     .read
.readall:
        xor     ax, ax
.erase: cmp     ax, [count]
        jae     .erased
        push    ax
        call    fillname
        mov     ah, 0x41
        mov     dx, fillnm
        int     0x21
        pop     ax
        jc      ferr
        inc     ax
        jmp     .erase
.erased:
        mov     ah, 0x3A
        mov     dx, dname
        int     0x21
        jc      ferrd
        mov     dx, m_filled
        call    puts
        mov     ax, [count]
        call    dec
        mov     dx, m_filled2
        call    puts
        call    free
        ret
ferrd:  mov     word [nameptr], dname
ferr:   mov     dx, m_file
        call    puts
        mov     si, [nameptr]
.name:  lodsb
        or      al, al
        jz      .named
        call    chr
        jmp     .name
.named: call    nl
        jmp     fail

; fillnm = d:\FILL\F<AX>.DAT, three digits. Keeps AX.
fillname:
        push    ax
        mov     bl, 100
        div     bl
        add     al, '0'
        mov     [fillnm + 9], al
        mov     al, ah
        xor     ah, ah
        mov     bl, 10
        div     bl
        add     ax, '00'
        mov     [fillnm + 10], ax
        pop     ax
        ret

; [size] bytes of [seed]'s pattern into the buffer, then to [nameptr].
; Carry if they do not all go.
writeone:
        call    pattern_
        mov     ah, 0x3C
        xor     cx, cx
        mov     dx, [nameptr]
        int     0x21
        jc      .ret
        mov     bx, ax
        push    ds
        mov     cx, [size]
        mov     ds, [bufseg]
        xor     dx, dx
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      .short
        cmp     ax, [size]
        jne     .short
        mov     ah, 0x3E
        int     0x21
        ret
.short: mov     ah, 0x3E
        int     0x21
        stc
.ret:   ret

; [nameptr] must hold [size] bytes of [seed]'s pattern, no more. Carry if
; not.
checkone:
        mov     ax, 0x3D00
        mov     dx, [nameptr]
        int     0x21
        jc      .ret
        mov     bx, ax
        push    ds
        mov     cx, [size]
        inc     cx
        mov     ds, [bufseg]
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        pushf
        push    ax
        mov     ah, 0x3E
        int     0x21
        pop     ax
        popf
        jc      .ret
        cmp     ax, [size]
        jne     .bad
        mov     es, [bufseg]            ; compare with the pattern
        xor     di, di
        mov     cx, [size]
        mov     ax, [seed]
.cmp:   call    next
        scasb
        jne     .bad
        loop    .cmp
        clc
.ret:   ret
.bad:   stc
        ret

; The buffer: [size] bytes of the pattern of [seed]
pattern_:
        mov     es, [bufseg]
        xor     di, di
        mov     cx, [size]
        mov     ax, [seed]
.byte:  call    next
        stosb
        loop    .byte
        ret

; AL = the next byte of the pattern, counted down in CX; at the first
; (CX = [size]) AX is the seed.
next:   cmp     cx, [size]
        jne     .on
        mov     [state], ax
.on:    push    dx
        mov     ax, [state]
        mov     dx, 25173
        mul     dx
        add     ax, 13849
        mov     [state], ax
        mov     al, ah
        pop     dx
        ret

; ---- output -----------------------------------------------------------------
dec:    mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.put:   pop     ax
        add     al, '0'
        call    chr
        loop    .put
        ret
hex4:   push    ax
        mov     al, ah
        call    hex2
        pop     ax
hex2:   push    ax
        push    cx
        mov     cl, 4
        shr     al, cl
        call    .dig
        pop     cx
        pop     ax
        push    ax
        and     al, 15
        call    .dig
        pop     ax
        ret
.dig:   add     al, '0'
        cmp     al, '9'
        jbe     chr
        add     al, 7
chr:    push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
nl:     mov     al, 13
        call    chr
        mov     al, 10
        jmp     chr
puts:   mov     ah, 9
        int     0x21
        ret

fname:          db 'C:\EMSTEST.DAT', 0
tname:          db 'C:\T0.DAT', 0
dname:          db 'C:\FILL', 0
fillnm:         db 'C:\FILL\F000.DAT', 0
pattern:        db 'C:\*.*', 0
label:          db 'EMSDISK'
sizes:          dw 1, 511, 512, 513, 16385, 40000, 0
nameptr:        dw tname
handle:         dw 0
frame:          dw 0
bufseg:         dw 0
drive:          db 0
full:           db 0
only:           db 0
status:         db 0
size:           dw 0
seed:           dw 0
state:          dw 0
count:          dw 0
m_free:         db 'free $'
m_of:           db ' of $'
m_ok:           db 'ok', 13, 10, '$'
m_wrong:        db 'wrong at $'
m_ems:          db 'EMS error $'
m_dos:          db 'DOS error $'
m_failed:       db 'FAILED', 13, 10, '$'
m_nodisk:       db 'no drive labelled EMSDISK', 13, 10, '$'
m_emsv:         db 'EMS $'
m_frame:        db ', page frame $'
m_comma:        db ', $'
m_pages:        db ' pages, free $'
m_on:           db ', EMSDISK on $'
m_sizes:        db 'files of 1, 511, 512, 513, 16385, 40000 bytes ok', 13, 10, '$'
m_filled:       db 'filled with $'
m_filled2:      db ' files of 4 KB, all ok', 13, 10, '$'
m_file:         db 'wrong: $'
dta:            times 128 db 0
                times 256 db 0
stack_end:
prog_end:
