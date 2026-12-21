; SPDX-License-Identifier: GPL-3.0-only
; EXE2BIN: an .EXE file to a memory image.
;
;   EXE2BIN [drive:][path]input [[drive:][path]output]
;
; As MS-DOS 5's: the program must start at 0000:0100 (a .COM: the image
; from 100h on, no relocations) or at 0000:0000 (a binary image: the
; relocations are made for a segment that is asked for), without a stack
; of its own. The input gets .EXE when it has no extension, the output .BIN;
; an output that is a directory gets the input's name. The image is read
; whole before the output is made, so input and output may be one file.
;
; Different: any header size is read right (MS-DOS 5's EXE2BIN reads the
; image as if the header filled whole 512 byte pages, as LINK writes it,
; and writes memory garbage otherwise); images of up to 64 KB - 1; a file
; shorter than its header says, or an image smaller than 100h for a .COM,
; "cannot be converted" (MS-DOS's writes garbage); errorlevel 1 after an
; error (MS-DOS's: always 0); input that ends while a segment is asked for
; ends EXE2BIN.
        cpu     8086
        org     0x100

start:  cld
        mov     sp, stack_top
        mov     di, tokat               ; the variables: 0
        mov     cx, hdr - tokat
        xor     al, al
        rep     stosb
        mov     bx, (stack_top - start + 0x100 + 15) >> 4
        mov     ah, 0x4A                ; the rest of memory: the image's
        int     0x21

        mov     si, 0x81                ; the arguments
        mov     [tokat], si
        call    token
        jc      noparm
        mov     di, inname
        call    name
        call    token
        jc      .args
        mov     di, outname
        call    name
        inc     byte [hasout]
        call    token
        jc      .args
        mov     dx, m_many
        jmp     argerr

.args:  mov     si, inname              ; .EXE when it has no extension
        call    lastpart
        call    hasdot
        jnc     .open
        mov     ax, '.E'
        stosw
        mov     ax, 'XE'
        stosw
        mov     byte [di], 0
.open:  mov     dx, inname
        mov     ax, 0x3D00
        int     0x21
        jc      .inerr
        mov     [handle], ax
        call    outpath

        mov     dx, hdr                 ; the header
        mov     cx, 28
        call    read
        cmp     ax, 28
        jb      cannot
        cmp     word [hdr], 'MZ'
        jne     cannot
        mov     ax, [hdr + 0x0E]        ; SS, SP, CS: 0; IP 0 or 100h
        or      ax, [hdr + 0x10]
        or      ax, [hdr + 0x16]
        jnz     cannot
        mov     ax, [hdr + 0x14]
        or      ax, ax
        jz      .ip
        cmp     ax, 0x100
        jne     cannot
        cmp     word [hdr + 6], 0       ; a .COM: no relocations
        jne     cannot
.ip:    mov     [ip], ax
        jmp     short imagesize
.inerr: mov     dx, inname
        jmp     doserr

noparm: mov     word [tokat], empty
        mov     dx, m_noparm
        jmp     argerr

; ---- the image ----------------------------------------------------------

imagesize:                              ; total - header, 32 bits
        mov     ax, [hdr + 4]
        or      ax, ax
        jz      cannot
        mov     cx, 512
        mul     cx                      ; DX:AX = pages * 512
        mov     cx, [hdr + 2]
        jcxz    .h
        sub     ax, 512                 ; the last page: CX bytes
        sbb     dx, 0
        add     ax, cx
        adc     dx, 0
.h:     mov     bx, ax                  ; CX:BX the total
        mov     cx, dx
        mov     ax, [hdr + 8]
        mov     dx, 16
        mul     dx                      ; DX:AX the header
        mov     [hdrlo], ax
        mov     [hdrhi], dx
        sub     bx, ax
        sbb     cx, dx
        jb      cannot                  ; a header past the end
        jcxz    .fits
        mov     dx, m_mem
        jmp     fail
.fits:  cmp     bx, [ip]
        jb      cannot                  ; less than 100h for a .COM
        mov     [size], bx
        mov     cl, 4                   ; and one byte more: a relocation's
        shr     bx, cl
        inc     bx
.alloc: mov     ah, 0x48
        int     0x21
        jnc     .got
        mov     dx, m_mem
        jmp     fail
.got:   mov     [image], ax
        mov     dx, [hdrlo]             ; the image from the file
        mov     cx, [hdrhi]
        call    seek
        push    ds
        mov     ds, [image]
        xor     dx, dx
        mov     cx, [cs:size]
        call    read
        pop     ds
        cmp     ax, [size]
        jb      cannot                  ; shorter than the header says

        mov     cx, [hdr + 6]           ; relocations
        jcxz    .write
        call    askseg
        mov     dx, [hdr + 0x18]
        xor     cx, cx
        call    seek
.batch: mov     cx, [hdr + 6]           ; up to 64 at a time
        sub     cx, [done]
        jz      .write
        cmp     cx, 64
        jbe     .some
        mov     cx, 64
.some:  add     [done], cx
        mov     bp, cx
        shl     cx, 1
        shl     cx, 1
        mov     dx, relocs
        call    read
        cmp     ax, cx
        jb      cannot
        mov     si, relocs
        mov     es, [image]
.reloc: lodsw                           ; offset
        mov     di, ax
        lodsw                           ; segment: the place, 20 bits
        mov     dx, ax
        mov     cl, 4
        shl     ax, cl
        mov     cl, 12
        shr     dx, cl
        add     di, ax
        adc     dx, 0
        jnz     .next                   ; past the image: as MS-DOS's,
        cmp     di, [size]              ; nothing happens
        jae     .next
        mov     ax, [size]
        dec     ax
        cmp     di, ax
        mov     ax, [base]
        je      .byte
        add     [es:di], ax
        jmp     short .next
.byte:  add     [es:di], al             ; the last byte: only it
.next:  dec     bp
        jnz     .reloc
        push    ds
        pop     es
        jmp     .batch

.write: mov     bx, [handle]
        mov     ah, 0x3E
        int     0x21
        mov     dx, outname
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jc      .outerr
        mov     [handle], ax
        mov     bx, ax
        mov     cx, [size]
        mov     dx, [ip]
        sub     cx, dx
        push    ds
        mov     ds, [image]
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      .full
        cmp     ax, cx
        jb      .full
        mov     ah, 0x3E
        int     0x21
        mov     ax, 0x4C00
        int     0x21
.full:  mov     ah, 0x3E
        int     0x21
        mov     dx, outname
        mov     ah, 0x41
        int     0x21
        mov     dx, m_full
        jmp     fail
.outerr:
        mov     dx, outname
        jmp     doserr

; the segment to relocate to, from the user
askseg: mov     dx, m_fixup
        call    print
        mov     ax, 0x4400              ; from a file at its end: done
        xor     bx, bx
        int     0x21
        jc      .read
        test    dl, 0x80
        jnz     .read
        mov     ax, 0x4406
        int     0x21
        jc      .read
        or      al, al
        jnz     .read
        mov     ax, 0x4C01
        int     0x21
.read:  mov     dx, kbuf
        mov     ah, 0x0A
        int     0x21
        mov     si, kbuf + 2
        mov     cl, [kbuf + 1]
        or      cl, cl
        jz      askseg
        xor     dx, dx
.digit: lodsb
        cmp     al, 13
        je      .done
        cmp     al, 'a'
        jb      .up
        sub     al, 'a' - 'A'
.up:    sub     al, '0'
        cmp     al, 10
        jb      .add
        sub     al, 'A' - '0' - 10
        cmp     al, 10
        jb      askseg
        cmp     al, 16
        jae     askseg
.add:   mov     cl, 4
        shl     dx, cl
        or      dl, al
        jmp     .digit
.done:  mov     [base], dx
        ret

cannot: mov     dx, m_cannot
        call    print
        mov     ax, 0x4C01
        int     0x21

; ---- names --------------------------------------------------------------

; the next word of the command line at SI: CF none. A switch: /? help,
; another an error. [tokat]: where its text starts, for the messages.
token:  mov     [tokat], si
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        dec     si
        cmp     al, 13
        je      .none
        cmp     al, '/'
        jne     .word
        cmp     word [si], '/?'
        je      help
        call    .word
        mov     dx, m_switch
        jmp     argerr
.word:  cmp     word [tokat], 0x81      ; (the first: with its blanks)
        je      .ok
        mov     [tokat], si
.ok:    clc
        ret
.none:  stc
        ret

; the word at SI upper case to DI, up to a blank or a switch
name:   lodsb
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .end
        cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 'a' - 'A'
.put:   cmp     di, inname + 78         ; (78 typed, at most)
        je      name
        cmp     di, outname + 78
        je      name
        stosb
        jmp     name
.end:   dec     si
        mov     byte [di], 0
        ret

; SI to the last part of the name at SI (after the last \ or :), DI to its end
lastpart:
        mov     bx, si
.next:  lodsb
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        jne     .end
.part:  mov     bx, si
        jmp     .next
.end:   or      al, al
        jnz     .next
        lea     di, [si - 1]
        mov     si, bx
        ret

; CF: no dot from SI to DI
hasdot: push    si
.next:  cmp     si, di
        je      .none
        lodsb
        cmp     al, '.'
        jne     .next
        pop     si
        clc
        ret
.none:  pop     si
        stc
        ret

; outname: given (a directory gets the input's name) or the input's with .BIN
outpath:
        cmp     byte [hasout], 0
        je      .own
        mov     si, outname
        call    lastpart
        cmp     si, di
        je      .dir                    ; ends with \ or :
        mov     dx, outname
        mov     ax, 0x4300
        int     0x21
        jc      .file
        test    cl, 0x10
        jz      .file
        mov     al, '\'
        stosb
.dir:   push    di                      ; the input's name there
        mov     si, inname
        call    lastpart
        pop     di
        jmp     short .copy
.file:  call    hasdot
        jnc     .ret
        jmp     short .ext
.own:   mov     di, outname             ; here: the input's name
        jmp     short .dir
.copy:  lodsb                           ; up to its extension
        cmp     al, '.'
        je      .ext
        or      al, al
        jz      .ext
        stosb
        jmp     .copy
.ext:   mov     ax, '.B'
        stosw
        mov     ax, 'IN'
        stosw
        mov     byte [di], 0
.ret:   ret

; ---- I/O ------------------------------------------------------------------

read:   mov     bx, [cs:handle]         ; CX bytes to DS:DX; AX read
        mov     ah, 0x3F
        int     0x21
        jnc     .ret
        xor     ax, ax
.ret:   ret

seek:   mov     bx, [handle]            ; to CX:DX
        mov     ax, 0x4200
        int     0x21
        ret

; the text at DX, ending with 0, to standard output
print:  mov     bx, 1
write:  mov     si, dx                  ; (handle BX)
.len:   lodsb
        or      al, al
        jnz     .len
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     ah, 0x40
        int     0x21
        ret

; the message at DX to standard output, errorlevel 1
fail:   call    print
        mov     dx, m_crlf
        call    print
        mov     ax, 0x4C01
        int     0x21

; DOS's error in AX for the name at DX: "Path not found - NAME"
doserr: mov     [errcode], al
        push    dx
        mov     si, errs
.find:  lodsb
        cmp     al, [errcode]
        je      .found
        cmp     al, 5                   ; (the last: anything else)
        je      .found
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .find
.found: mov     dx, si
        mov     bx, 2
        call    write
        mov     dx, m_dash
        call    write
        pop     dx
        call    write
        jmp     short argerr.crlf

; message DX, " - ", the word at [tokat] to standard error
argerr: mov     bx, 2
        call    write
        mov     dx, m_dash
        call    write
        mov     si, [tokat]
        mov     dx, si
.blank: lodsb                           ; (with the blanks before it)
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        cmp     al, 13
        je      .out
.end:   lodsb
        cmp     al, ' '
        je      .out
        cmp     al, 9
        je      .out
        cmp     al, 13
        je      .out
        cmp     al, '/'
        jne     .end
.out:   dec     si
        mov     cx, si
        sub     cx, dx
        mov     ah, 0x40
        int     0x21
.crlf:  mov     dx, m_crlf
        call    write
        mov     ax, 0x4C01
        int     0x21

help:   mov     dx, m_help
        call    print
        mov     ax, 0x4C00
        int     0x21

m_noparm:       db      'Required parameter missing', 0
m_many:         db      'Too many parameters', 0
m_switch:       db      'Invalid switch', 0
m_dash:         db      ' - ', 0
m_crlf:         db      13, 10, 0
empty:          db      13
m_cannot:       db      'File cannot be converted', 13, 10, 0
m_mem:          db      'Insufficient memory', 0
m_full:         db      'Insufficient disk space', 0
m_fixup:        db      'Fix-ups needed - base segment (hex):', 0
errs:           db      1, 'Invalid function', 0
                db      2, 'File not found', 0
                db      3, 'Path not found', 0
                db      4, 'Too many open files', 0
                db      5, 'Access denied ', 0
m_help: db      'Makes a memory image of an .EXE file: a .COM file, or a binary', 13, 10
        db      'image for a fixed segment.', 13, 10, 13, 10
        db      'EXE2BIN [drive:][path]input [[drive:][path]output]', 13, 10, 13, 10
        db      '  input   the .EXE file (.EXE when no extension is given)', 13, 10
        db      '  output  the file to write; its name: the input', 39, 's, .BIN', 13, 10, 13, 10
        db      'A program that starts at 0000:0100 becomes a .COM file; one that', 13, 10
        db      'starts at 0000:0000 an image, its relocations made for the segment', 13, 10
        db      'asked for. Neither may have a stack segment of its own.', 13, 10, 0
kbuf:   db      5, 0
        times 6 db 0

        absolute $
tokat:  resw    1
handle: resw    1
ip:     resw    1
size:   resw    1
image:  resw    1
base:   resw    1
done:   resw    1
hdrlo:  resw    1
hdrhi:  resw    1
errcode: resb   1
hasout: resb    1
hdr:    resb    28
inname: resb    78 + 5                  ; a name, .EXE
outname: resb   78 + 1 + 78 + 5         ; a directory, \, that name, .BIN
relocs: resb    256
        resb    256
stack_top:
