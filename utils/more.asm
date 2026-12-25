; SPDX-License-Identifier: GPL-3.0-only
; MORE: standard input to standard output, a screen at a time.
;
;   MORE < file      command | MORE
;
; As MS-DOS 5's MORE: it counts screen rows as the BIOS fills them (a long
; line takes several, a line of exactly the width one more), stops after
; all rows but two with "-- More --", and goes on after any key. Tabs
; become blanks, ^Z ends the text.
        cpu     8086
        org     0x100

INSIZE  equ     4096
OUTSIZE equ     512

        %include "help.inc"
start:
        helpopt 'MORE', ' < file'
        cld
        mov     di, bss
        mov     cx, outbuf - bss
        xor     al, al
        rep     stosb
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ax, [0x44A]             ; columns
        mov     cl, [0x484]             ; rows - 1 on an EGA or VGA
        pop     ds
        or      ax, ax
        jnz     .cols
        mov     al, 80
.cols:  mov     [width], ax
        cmp     cl, 24
        jb      .rows25
        cmp     cl, 60
        jbe     .rows
.rows25:
        mov     cl, 24
.rows:  dec     cl                      ; all rows but two
        xor     ch, ch
        mov     [page], cx
        mov     word [outp], outbuf
        mov     si, m_crlf              ; as MS-DOS's MORE: a line first
        call    puts

.read:  mov     ah, 0x3F                ; the next part of the text
        xor     bx, bx
        mov     cx, INSIZE
        mov     dx, inbuf
        int     0x21
        jc      done
        or      ax, ax
        jz      done
        mov     si, inbuf
        mov     cx, ax
.char:  lodsb
        cmp     al, 0x1A
        je      done
        push    cx
        call    show
        pop     cx
        loop    .char
        jmp     .read

done:   call    flush
        mov     ax, 0x4C00
        int     0x21

; One character of the text
show:   cmp     al, 13
        je      .cr
        cmp     al, 10
        je      .lf
        cmp     al, 9
        je      .tab
        cmp     al, 8
        je      .bs
        cmp     al, 7
        je      .put
        call    put
        inc     word [col]              ; the BIOS goes on in the next row
        mov     ax, [col]
        cmp     ax, [width]
        jb      .ret
        mov     word [col], 0
        jmp     short row
.cr:    mov     word [col], 0
.put:   jmp     put
.bs:    cmp     word [col], 0
        je      .put
        dec     word [col]
        jmp     put
.lf:    call    put
        jmp     short row
.tab:   mov     al, ' '                 ; blanks to the next eighth column
        call    show
        test    word [col], 7
        jnz     .tab
.ret:   ret

; A row is full: perhaps the screen too
row:    inc     word [rows]
        mov     ax, [rows]
        cmp     ax, [page]
        jb      .ret
        push    si
        mov     si, m_more
        call    puts
        call    flush
        call    key
        mov     si, m_next
        call    puts
        pop     si
        mov     word [rows], 0
        mov     word [col], 0
.ret:   ret

; Wait for a key: any key, an extended one too, goes on. ^C stops.
key:    xor     ah, ah
        int     0x16
        cmp     al, 3
        jne     .ret
        mov     si, m_break
        call    puts
        call    flush
        int     0x23
        mov     ax, 0x4C00              ; if the handler comes back
        int     0x21
.ret:   ret

puts:   lodsb
        or      al, al
        jz      .ret
        call    put
        jmp     puts
.ret:   ret

put:    mov     di, [outp]
        mov     [di], al
        inc     di
        mov     [outp], di
        cmp     di, outbuf + OUTSIZE
        jae     flush
        ret

flush:  push    ax
        push    bx
        push    cx
        push    dx
        mov     cx, [outp]
        mov     dx, outbuf
        sub     cx, dx
        jz      .out
        mov     ah, 0x40
        mov     bx, 1
        int     0x21
        mov     word [outp], outbuf
.out:   pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

m_more:  db      '-- More --', 0
m_next:  db      13, 10
m_crlf:  db      13, 10, 0
m_break: db      '^C', 13, 10, 0

        align   2
bss:
        absolute bss
width:          resw 1
page:           resw 1
col:            resw 1
rows:           resw 1
outp:           resw 1
        alignb  2
outbuf:         resb OUTSIZE
inbuf:          resb INSIZE
