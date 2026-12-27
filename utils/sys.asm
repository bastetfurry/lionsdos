; SPDX-License-Identifier: GPL-3.0-only
; SYS: make a formatted disk start LionsDOS.
;
;   SYS [source] d:
;
; Copies LIONSDOS.SYS and COMMAND.COM to its root and gives it our boot
; sector, keeping the disk's own parameters. As MS-DOS 5's, they come from
; the directory source if one is given (SETUP /U updates C: so), else from
; the root of the drive DOS started from and COMSPEC; a file already where
; it is to go stays as it is. The files may be anywhere on the
; disk: the boot sector looks for LIONSDOS.SYS by name.
        cpu     8086
        org     0x100

        %include "help.inc"
start:
        helpopt 'SYS', ' [source] d:'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     si, 0x81
        call    nextword                ; one word or two
        jc      usage
        push    si
        push    bx
        mov     si, bx
        call    nextword
        pop     cx                      ; the first one: CX its end
        pop     dx
        jc      .one
        push    si                      ; two: the first is the source
        push    bx
        mov     si, dx
        sub     cx, dx
        cmp     cx, 100
        ja      usage
        mov     di, srcdir
        rep     movsb
        cmp     byte [di - 1], '\'      ; (no \ at its end)
        jne     .cut
        dec     di
.cut:   mov     byte [di], 0
        pop     bx
        pop     si
        push    si
        push    bx
        mov     si, bx                  ; no third
        call    nextword
        pop     bx
        pop     si
        jnc     usage
        jmp     short .drv
.one:   mov     si, dx
        mov     bx, cx
.drv:   mov     ax, bx                  ; d:
        sub     ax, si
        cmp     ax, 2
        jne     usage
        cmp     byte [si + 1], ':'
        jne     usage
        lodsb
        call    upper
        sub     al, 'A'
        cmp     al, 25
        ja      usage
        mov     [drive], al
        mov     ah, 0x36                ; is it there, and which FAT?
        mov     dl, [drive]
        inc     dl
        int     0x21
        cmp     ax, 0xFFFF
        jne     .there
        call    say
        db      'Invalid drive specification', 13, 10, 0
        jmp     quit1
.there: mov     [clusters], dx
        mov     ax, 0                   ; its boot sector
        call    bootsec
        jc      .cannot
        call    transfer
        jc      quit1
        mov     si, bootcode            ; our code around its parameters
        mov     di, boot
        movsw
        movsb
        mov     cx, 8                   ; the name of the system
        rep     movsb
        cmp     byte [boot + 38], 0x29  ; parameters of DOS 4 and later?
        je      .newbpb
        mov     al, 0                   ; else they are made up here
        cmp     byte [boot + 21], 0xF8
        jne     .drive
        mov     al, 0x80
.drive: mov     [boot + 36], al
        mov     byte [boot + 37], 0
        mov     byte [boot + 38], 0x29
        mov     ah, 0x2A                ; a serial number as FORMAT makes it
        int     0x21
        push    cx
        push    dx
        mov     ah, 0x2C
        int     0x21
        pop     ax
        add     ax, dx
        mov     [boot + 39], ax
        pop     ax
        add     ax, cx
        mov     [boot + 41], ax
        mov     si, noname
        mov     di, boot + 43
        mov     cx, 11
        rep     movsb
.newbpb:
        mov     si, t_fat12             ; the boot sector trusts this
        cmp     word [clusters], 4085
        jb      .type
        mov     si, t_fat16
.type:  mov     di, boot + 54
        mov     cx, 8
        rep     movsb
        mov     si, bootcode + 62
        mov     di, boot + 62
        mov     cx, 512 - 62
        rep     movsb
        mov     ax, 1
        call    bootsec
        jc      .cannot
        mov     ax, 0x4C00
        int     0x21
.cannot:
        call    say
        db      'Cannot use the boot sector', 13, 10, 0
quit1:  mov     ax, 0x4C01
        int     0x21

usage:  call    say
        db      'SYS [source] d:   make drive d: start LionsDOS', 13, 10, 0
        jmp     quit1

; The next word at SI: SI its start, BX its end; carry if there is none
nextword:
        lodsb
        cmp     al, ' '
        je      nextword
        cmp     al, 9
        je      nextword
        dec     si
        cmp     al, 13
        stc
        je      .ret
        mov     bx, si
.char:  mov     al, [bx]
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        inc     bx
        jmp     .char
.end:   clc
.ret:   ret

; Read (AX = 0) or write (1) the boot sector of [drive] at boot. Carry on
; failure.
bootsec:
        mov     word [packet], 0        ; sector 0
        mov     word [packet + 2], 0
        mov     word [packet + 4], 1
        mov     word [packet + 6], boot
        mov     [packet + 8], ds
        mov     cx, 0xFFFF
        mov     bx, packet
        push    bp
        or      ax, ax
        mov     al, [drive]
        jnz     .write
        int     0x25
        jmp     short .done
.write: int     0x26
.done:  pop     bx                      ; the flags it left
        pop     bp
        ret

%define SRCDIR
        %include "lib.inc"
        %include "system.inc"

bootcode:       incbin "build/boot.bin"
noname:         db 'NO NAME    '
t_fat12:        db 'FAT12   '
t_fat16:        db 'FAT16   '

        align   2
bss:
        absolute bss
packet:         resw 5
clusters:       resw 1
hsrc:           resw 1
hdst:           resw 1
got:            resw 1
chunk:          resw 1
drive:          resb 1
disk:           resb 1                  ; (lib.inc's sectors are not used)
spt:            resw 1
heads:          resw 1
                alignb 2
src:            resb 128
dst:            resb 128
srcdir:         resb 128                ; SYS source d:, 0: none
truesrc:        resb 128
truedst:        resb 128
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
boot:           resb 512
bss_end:
dmabuf:         resw 1
dmabufs:
s_cmd:          resb 1
