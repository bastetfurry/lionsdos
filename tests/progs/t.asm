; SPDX-License-Identifier: GPL-3.0-only
; Helper for the batch tests:
;   T args     show the arguments and the file names DOS made of them
;   T /Lx      write x and a newline to the debug port
;   T /Ennn    exit code
;   T /M       overwrite all free memory, then end
;   T /U       copy standard input to output in upper case
;   T /C       call DOS the CP/M way, through CALL 5
;   T /P       show the path this program was started with
;   T /F name  open name by FCB, show its first line (or "FCB?")
;   T /D name  open name with the direction flag set, show its first line
;   T /Q       PRINT's INT 2Fh 0104h, 0105h, 0107h: IF and CF after each
;   T /V       video mode, columns and rows from the BIOS data (hex)
;   T /S       COM1's line control register and baud rate divisor (hex)
;   T /A       the segment it was loaded at (hex)
        cpu     8086
        org     0x100
        cld
        mov     si, 0x81
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, '/'
        jne     args
        lodsb
        cmp     al, 'L'
        je      log
        cmp     al, 'E'
        je      exit
        cmp     al, 'M'
        je      hog
        cmp     al, 'U'
        je      up
        cmp     al, 'C'
        je      cpm
        cmp     al, 'P'
        je      path
        cmp     al, 'F'
        je      fcbline
        cmp     al, 'D'
        je      backline
        cmp     al, 'Q'
        je      queue2f
        cmp     al, 'V'
        je      video
        cmp     al, 'S'
        je      serial
        cmp     al, 'A'
        je      where
args:   mov     al, '['
        call    putc
        mov     si, 0x81
        mov     cl, [0x80]
        xor     ch, ch
        call    puts
        mov     al, ']'
        call    putc
        mov     si, 0x5C
        call    .fcb
        mov     si, 0x6C
        call    .fcb
        jmp     nl
.fcb:   lodsb
        add     al, '0'
        call    putc
        mov     al, ':'
        call    putc
        mov     cx, 11
        call    puts
        mov     al, '|'
        jmp     putc
puts:   jcxz    .ret
.next:  lodsb
        call    putc
        loop    .next
.ret:   ret
putc:   mov     dl, al
        mov     ah, 2
        int     0x21
        ret
nl:     mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        mov     ax, 0x4C00
        int     0x21
cpm:    mov     dx, cpmtext
        mov     cl, 9
        mov     bx, 5
        call    bx
        mov     ax, 0x4C00
        int     0x21
cpmtext: db     'Hello ', 'from CP/M', 13, 10, '$'
log:    lodsb
        cmp     al, 13
        je      .end
        out     0xE9, al
        jmp     log
.end:   mov     al, 10
        out     0xE9, al
        mov     ax, 0x4C00
        int     0x21
exit:   xor     bx, bx
.digit: lodsb
        sub     al, '0'
        cmp     al, 9
        ja      .end
        mov     cl, al
        mov     al, 10
        mul     bl
        add     al, cl
        mov     bl, al
        jmp     .digit
.end:   mov     al, bl
        mov     ah, 0x4C
        int     0x21
path:   mov     es, [0x2C]
        xor     di, di
        xor     al, al
.skip:  mov     cx, 0x7FFF
        repne   scasb
        scasb
        jne     .skip
        inc     di
        inc     di
.show:  mov     al, [es:di]
        inc     di
        or      al, al
        jz      nl
        call    putc
        jmp     .show
up:     mov     ah, 0x3F
        xor     bx, bx
        mov     cx, 1
        mov     dx, char
        int     0x21
        or      ax, ax
        jz      .end
        mov     al, [char]
        cmp     al, 0x1A
        je      .end
        cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 32
.put:   call    putc
        jmp     up
.end:   mov     ax, 0x4C00
        int     0x21
fcbline:
        mov     si, 0x6C                ; the name, as DOS parsed it
        mov     di, fcb
        mov     cx, 16
        rep     movsb
        mov     dx, record
        mov     ah, 0x1A
        int     0x21
        mov     dx, fcb
        mov     ah, 0x0F
        int     0x21
        or      al, al
        jnz     .no
        mov     ah, 0x14
        int     0x21
        mov     si, record
.char:  lodsb
        cmp     al, 13
        je      .end
        cmp     al, 0x1A
        je      .end
        call    putc
        cmp     si, record + 128
        jb      .char
.end:   jmp     nl
.no:    mov     al, '?'
        call    putc
        jmp     nl

queue2f:
        mov     bx, 0x0104
        call    .one
        mov     bx, 0x0105
        call    .one
        mov     bx, 0x0107
        call    .one
        jmp     nl
.one:   push    ds
        sti
        mov     ax, bx
        int     0x2F
        pushf
        pop     dx
        pop     ds
        mov     al, dh                  ; 02: IF, 01: CF
        and     al, 2
        and     dl, 1
        or      al, dl
        call    hex
        mov     al, ' '
        jmp     putc

backline:
        lodsb
        cmp     al, ' '
        je      backline
        lea     dx, [si - 1]            ; the name, ended by a blank or CR
.name:  cmp     al, ' '
        je      .end
        cmp     al, 13
        je      .end
        lodsb
        jmp     .name
.end:   mov     byte [si - 1], 0
        std                             ; a caller may: DOS must not mind
        mov     ax, 0x3D00
        int     0x21
        cld
        jc      fcbline.no
        mov     bx, ax
        mov     dx, record
        mov     cx, 128
        mov     ah, 0x3F
        int     0x21
        mov     si, record
        jmp     fcbline.char

video:  push    ds
        mov     ax, 0x40
        mov     ds, ax
        mov     al, [0x49]
        mov     bl, [0x4A]
        mov     bh, [0x84]
        pop     ds
        call    hex
        mov     al, ' '
        call    putc
        mov     al, bl
        call    hex
        mov     al, ' '
        call    putc
        mov     al, bh
        inc     ax
        call    hex
        jmp     nl

serial: push    ds                      ; all read first: putc takes DX
        mov     ax, 0x40
        mov     ds, ax
        mov     dx, [0]
        pop     ds
        add     dx, 3                   ; line control
        in      al, dx
        mov     bl, al
        or      al, 0x80                ; the divisor latch
        out     dx, al
        sub     dx, 3
        in      al, dx
        mov     cl, al
        inc     dx
        in      al, dx
        mov     ch, al
        add     dx, 2
        mov     al, bl
        out     dx, al
        mov     al, bl
        call    hex
        mov     al, ' '
        call    putc
        mov     al, ch
        call    hex
        mov     al, cl
        call    hex
        jmp     nl

where:  mov     ax, cs
        push    ax
        mov     al, ah
        call    hex
        pop     ax
        call    hex
        jmp     nl

hex:    push    cx                      ; AL as two digits
        push    ax
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     ax
        pop     cx
        and     al, 15
.digit: add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   jmp     putc

hog:    mov     bx, [2]                 ; up to the top of memory
        mov     ax, cs
        add     ax, 0x40
        mov     sp, 0x400
.seg:   mov     es, ax
        xor     di, di
        mov     cx, 8
        push    ax
        mov     ax, 0xA55A
        rep     stosw
        pop     ax
        inc     ax
        cmp     ax, bx
        jb      .seg
        mov     ax, 0x4C00
        int     0x21
char:   db      0
fcb:    times 37 db 0
record: times 128 db 0
