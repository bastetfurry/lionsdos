; SPDX-License-Identifier: GPL-3.0-only
; LABEL: set, change or delete the volume label of a disk.
;
;   LABEL [d:][label]
;
; Without a label it shows the current one and asks for the new one; an
; empty answer deletes the old label, after asking. The label goes into the
; root directory and, if the boot sector has a place for it, there too.
        cpu     8086
        org     0x100

%define LINEMAX 12                      ; 11 characters and the Enter

        %include "help.inc"
start:
        helpopt 'LABEL', ' [d:][name]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     si, 0x81                ; the command line, ends with 0
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 0
        call    skip
        cmp     byte [si + 1], ':'      ; a drive in front
        jne     .last
        call    drive
        jmp     short .rest
.last:  call    lastdrive               ; or as the last word
.rest:  mov     al, [drv]
        or      al, al
        jnz     .known
        mov     ah, 0x19
        int     0x21
        inc     ax
        mov     [drv], al
.known: mov     dl, al                  ; is it there?
        mov     ah, 0x36
        int     0x21
        cmp     ax, 0xFFFF
        jne     .there
        call    say
        db      'Invalid drive specification', 13, 10, 0
        jmp     quit1
.there: call    skip
        cmp     byte [si], 0
        je      .ask
        call    take                    ; from the command line
        jnc     .set
        call    nl
.ask:   call    show                    ; ask for it
.again: call    say
        db      'Volume label (11 characters, ENTER for none)? ', 0
        call    getline
        jz      .none
        call    take
        jnc     .set
        call    nl
        jmp     .again
.none:  cmp     byte [old], 0           ; nothing to delete?
        je      quit
        call    nl
.sure:  call    say
        db      'Delete current volume label (Y/N)? ', 0
        call    yesno
        jnz     quit
        call    remove
        mov     si, noname
        call    bootlabel
        jmp     short quit
.set:   call    remove
        mov     si, new                 ; the new one in the directory
        mov     di, xfcb + 8
        mov     cx, 11
        rep     movsb
        mov     dx, xfcb
        mov     ah, 0x16
        int     0x21
        or      al, al
        jnz     cannot
        mov     ah, 0x10
        int     0x21
        mov     si, new
        call    bootlabel
quit:   mov     ax, 0x4C00
        int     0x21
cannot: call    say
        db      'Cannot make directory entry', 13, 10, 0
quit1:  mov     ax, 0x4C01
        int     0x21

; ---- the command line ----------------------------------------------------

skip:   cmp     byte [si], ' '
        je      .next
        cmp     byte [si], 9
        jne     .ret
.next:  inc     si
        jmp     skip
.ret:   ret

drive:  lodsb                           ; "X:" at SI
        call    upper
        sub     al, 'A' - 1
        mov     [drv], al
        inc     si
        ret

; "X:" as the last word: the drive, and the end of the label
lastdrive:
        mov     di, si
.end:   cmp     byte [di], 0
        je      .back
        inc     di
        jmp     .end
.back:  cmp     di, si
        je      .ret
        cmp     byte [di - 1], ' '
        jne     .word
        dec     di
        jmp     .back
.word:  lea     bx, [di - 2]
        cmp     bx, si
        jb      .ret
        cmp     byte [di - 1], ':'
        jne     .ret
        cmp     bx, si                  ; a word of its own
        je      .take
        cmp     byte [bx - 1], ' '
        jne     .ret
.take:  push    si
        mov     si, bx
        call    drive
        mov     byte [bx], 0
        pop     si
.ret:   ret

; The label at SI into [new], in capitals and filled with blanks. Carry if
; it cannot be one, and the reason said.
take:   mov     di, new
        mov     cx, 11
        mov     al, ' '
        rep     stosb
        mov     di, new
.next:  lodsb
        or      al, al
        jz      .end
        call    upper
        mov     bx, bad
.bad:   cmp     byte [bx], 0
        je      .good
        cmp     al, [bx]
        je      .invalid
        inc     bx
        jmp     .bad
.good:  cmp     al, ' '
        jb      .invalid
        cmp     di, new + 11
        jae     .long
        stosb
        jmp     .next
.end:   clc
        ret
.long:  dec     si                      ; only blanks after it are fine
.tail:  lodsb
        cmp     al, ' '
        je      .tail
        or      al, al
        jz      .end
        call    say
        db      'Too many characters in volume label', 13, 10, 0
        stc
        ret
.invalid:
        call    say
        db      'Invalid characters in volume label', 13, 10, 0
        stc
        ret

; ---- the disk ------------------------------------------------------------

; "Volume in drive B is X", and the serial number; the old label to [old]
show:   mov     byte [xfcb], 0xFF
        mov     byte [xfcb + 6], 8
        mov     al, [drv]
        mov     [xfcb + 7], al
        mov     di, xfcb + 8
        mov     cx, 11
        mov     al, '?'
        rep     stosb
        mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        mov     dx, xfcb
        mov     ah, 0x11
        int     0x21
        push    ax
        call    say
        db      'Volume in drive ', 0
        mov     al, [drv]
        add     al, '@'
        call    putc
        pop     ax
        or      al, al
        jz      .named
        call    say
        db      ' has no label', 13, 10, 0
        jmp     short .serial
.named: mov     byte [old], 1
        call    say
        db      ' is ', 0
        mov     si, dta + 8             ; without the blanks at its end
        mov     cx, 11
.len:   mov     bx, cx
        cmp     byte [si + bx - 1], ' '
        jne     .put
        loop    .len
.put:   jcxz    .said
.char:  lodsb
        call    putc
        loop    .char
.said:  call    nl
.serial:
        mov     bl, [drv]
        mov     dx, media
        mov     ax, 0x6900
        int     0x21
        jc      .ret
        call    say
        db      'Volume Serial Number is ', 0
        mov     ax, [media + 4]
        call    hexword
        mov     al, '-'
        call    putc
        mov     ax, [media + 2]
        call    hexword
        call    nl
.ret:   ret

hexword:                                ; AX as four digits
        xchg    al, ah
        call    puthex
        xchg    al, ah
        jmp     puthex

; Delete the label in the root directory, if there is one
remove: mov     byte [xfcb], 0xFF
        mov     byte [xfcb + 6], 8
        mov     al, [drv]
        mov     [xfcb + 7], al
        mov     di, xfcb + 8
        mov     cx, 11
        mov     al, '?'
        rep     stosb
        mov     dx, xfcb
        mov     ah, 0x13
        int     0x21
        ret

; The 11 characters at SI into the boot sector, if it has a place for them
bootlabel:
        push    si
        mov     bl, [drv]
        mov     dx, media
        mov     ax, 0x6900
        int     0x21
        pop     si
        jc      .ret
        mov     di, media + 6
        mov     cx, 11
        rep     movsb
        mov     bl, [drv]
        mov     ax, 0x6901
        int     0x21
.ret:   ret

        %include "lib.inc"

bad:    db      '*?/\|.,;:+=<>[]()&^"', 0
noname: db      'NO NAME    '

        align   2
bss:
        absolute bss
drv:            resb 1
old:            resb 1
new:            resb 11
xfcb:           resb 44
media:          resb 25
dta:            resb 64
numbuf:         resb 11
numend:         resb 1
linebuf:        resb LINEMAX + 3
bss_end:
; lib.inc's sector calls are not used
disk:           resb 1
s_cmd:          resb 1
spt:            resw 1
heads:          resw 1
dmabuf:         resw 1
dmabufs:
