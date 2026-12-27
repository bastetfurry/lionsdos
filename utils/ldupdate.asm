; SPDX-License-Identifier: GPL-3.0-only
; LDUPDATE: a newer LionsDOS from the Internet, ours, not in MS-DOS. It needs
; TCPIP.KMD, and CURL.COM next to it (CURLS.EXE for https).
;
;   LDUPDATE [/SERVER url]
;
; Asks the server for latest.txt (made by tools/mkdist.py):
;
;   LionsDOS 0.6                            the version
;   lionsdos-0.6-1440k.img 1A2B3C4D         an image with all of it, its CRC-32
;   ...                                     what is new, shown before it asks
;
; If that is newer than the running kernel, and the user says yes: the image
; to C:\LDUPDATE.IMG, its CRC checked, MOUNT, SETUP /U from it (the system,
; C:\DOS and, where NETSETUP put TCPIP.KMD, the network), MOUNT /D, and the
; image deleted. CONFIG.SYS and AUTOEXEC.BAT stay.
;
; The server is https://bastetfurry.github.io/lionsdos/ unless /SERVER or a
; line SERVER=url in LDUPDATE.CFG next to LDUPDATE.COM names another, such as
; a proxy of one's own for an XT, which has no https:
;
;   SERVER=homeserver/retro.php?url=bastetfurry.github.io/lionsdos/
;
; The file names are put right behind it; http:// is put before it if it
; names no scheme, a / behind it unless it ends in / or =.
;
; Errorlevel 0: updated, or nothing newer; 1: not updated.
        cpu     8086
        org     0x100

BUFSIZE equ     0x2000                  ; for the image's CRC
TXTSIZE equ     0x0800                  ; latest.txt and LDUPDATE.CFG

%define NO_SECTORS
        %include "help.inc"
start:
        helpopt 'LDUPDATE', ' [/SERVER url]'
        cld
        mov     sp, stack_top
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     bx, stack_top + 15
        mov     cl, 4
        shr     bx, cl
        mov     ah, 0x4A                ; the rest for CURL, MOUNT and SETUP
        int     0x21
        mov     ax, 0x4C44              ; LionsDOS, and which?
        xor     bx, bx
        int     0x2F
        or      ax, ax
        jz      .lions
        call    say
        db      'LDUPDATE needs LionsDOS.', 13, 10, 0
        jmp     fail
.lions: mov     [ours], bx
        mov     dx, n_kernel            ; on C:?
        mov     ax, 0x4300
        int     0x21
        jnc     .there
        call    say
        db      'There is no LionsDOS on C: to update.', 13, 10, 0
        jmp     fail
.there: call    home
        mov     si, d_server
        mov     di, server
        call    copyz
        call    config
        call    args
        call    fixurl
        call    say
        db      'Asking ', 0
        mov     si, server
        call    puts
        call    nl

        mov     si, n_latest            ; latest.txt
        mov     dx, t_txt
        mov     al, 's'
        call    fetch
        mov     dx, t_txt + 3           ; (behind "-o ")
        mov     ax, 0x3D00
        int     0x21
        jc      bad
        mov     bx, ax
        mov     dx, txt
        mov     cx, TXTSIZE - 1
        mov     ah, 0x3F
        int     0x21
        jnc     .read
        xor     ax, ax
.read:  mov     si, ax
        mov     byte [txt + si], 0
        mov     ah, 0x3E
        int     0x21
        mov     dx, t_txt + 3
        mov     ah, 0x41
        int     0x21

        mov     si, txt                 ; LionsDOS x.y
        mov     di, n_lionsdos
.sig:   mov     al, [di]
        or      al, al
        jz      .ver
        cmp     al, [si]
        jne     bad
        inc     si
        inc     di
        jmp     .sig
.ver:   call    getdec
        jc      bad
        mov     bh, al
        lodsb
        cmp     al, '.'
        jne     bad
        push    bx
        call    getdec
        pop     bx
        jc      bad
        mov     bl, al
        mov     [newer], bx
        call    eol                     ; line 1 ends with a 0
        jc      bad
        mov     [image], si             ; the image's name
.name:  lodsb
        cmp     al, ' '
        ja      .name
        jne     bad
        mov     byte [si - 1], 0
.blank: lodsb
        cmp     al, ' '
        je      .blank
        dec     si
        call    hex32
        jc      bad
        mov     [crc], ax
        mov     [crc + 2], dx
        call    eol
        mov     [note], si
        mov     ax, [newer]
        cmp     ax, [ours]
        ja      .new
        call    say
        db      'Nothing newer: the server has ', 0
        mov     si, txt
        call    puts
        call    say
        db      '.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

.new:   call    nl
        mov     si, txt
        call    puts
        call    say
        db      ' is there.', 13, 10, 13, 10, 0
        mov     si, [note]
.note:  lodsb
        or      al, al
        jz      .ask
        cmp     al, 13
        je      .note
        cmp     al, 10
        jne     .char
        call    nl
        jmp     .note
.char:  call    putc
        jmp     .note
.ask:   cmp     byte [si - 2], 10       ; (the note's last line may lack
        je      .asked                  ; its end)
        call    nl
.asked: call    say
        db      13, 10, 'Update LionsDOS on C: to it (Y/N)? ', 0
        call    yesno
        je      .yes
        call    say
        db      'Nothing was changed.', 13, 10, 0
        jmp     fail

.yes:   mov     si, [image]             ; the image, with CURL's meter
        mov     dx, t_img
        mov     al, ' '
        call    fetch
        call    check
        mov     dl, 3                   ; a free letter from D: for it
.free:  inc     dx
        cmp     dl, 26
        ja      .mount                  ; (MOUNT says what is wrong)
        mov     bl, dl
        mov     ax, 0x4409
        int     0x21
        jnc     .free
        cmp     ax, 15
        jne     .free
.mount: mov     al, dl
        add     al, 'A' - 1
        mov     [t_mount], al
        mov     [t_umount], al
        mov     [p_setup], al
        mov     si, p_mount
        mov     di, t_mount
        call    run
        jnc     .setup
        call    say
        db      'MOUNT did not work.', 13, 10, 0
        jmp     short drop
.setup: mov     dx, p_setup             ; SETUP /U from the image
        mov     si, t_setup
        call    exec
        pushf
        mov     si, p_mount
        mov     di, t_umount
        call    run
        mov     dx, t_img + 3
        mov     ah, 0x41
        int     0x21
        popf
        jc      fail
        mov     ax, 0x4C00
        int     0x21

bad:    call    say
        db      'The server', 39, 's latest.txt is not one of LionsDOS.', 13, 10, 0
fail:   mov     ax, 0x4C01
        int     0x21

; The image away again, and fail
drop:   mov     dx, t_img + 3
        mov     ah, 0x41
        int     0x21
        jmp     fail

; SI on the next line, the end of this one made a 0. Carry if there is none.
eol:    lodsb
        or      al, al
        jz      .none
        cmp     al, 10
        je      .end
        cmp     al, 13
        jne     eol
        mov     byte [si - 1], 0
        cmp     byte [si], 10
        jne     .ok
        inc     si
.ok:    clc
        ret
.end:   mov     byte [si - 1], 0
        clc
        ret
.none:  dec     si
        stc
        ret

; Eight hex digits at SI to DX:AX; carry if they are not
hex32:  xor     ax, ax
        xor     dx, dx
        mov     cx, 8
.digit: mov     bl, [si]
        inc     si
        cmp     bl, '9'
        jbe     .num
        or      bl, 0x20
        sub     bl, 'a' - '0' - 10
.num:   sub     bl, '0'
        cmp     bl, 15
        ja      .bad
        push    cx
        mov     cl, 4
.shift: shl     ax, 1
        rcl     dx, 1
        dec     cl
        jnz     .shift
        pop     cx
        or      al, bl
        loop    .digit
        ret
.bad:   stc
        ret

; The CRC-32 of C:\LDUPDATE.IMG must be [crc]; else it goes and LDUPDATE
; fails
check:  call    say
        db      'Checking the image', 13, 10, 0
        xor     cx, cx                  ; the table, zlib's polynomial
        mov     di, crctab
.n:     mov     ax, cx
        xor     dx, dx
        mov     bl, 8
.b:     shr     dx, 1
        rcr     ax, 1
        jnc     .s
        xor     dx, 0xEDB8
        xor     ax, 0x8320
.s:     dec     bl
        jnz     .b
        stosw
        xchg    ax, dx
        stosw
        inc     cl
        jnz     .n
        mov     dx, t_img + 3
        mov     ax, 0x3D00
        int     0x21
        jc      .say
        mov     [handle], ax
        mov     ax, 0xFFFF
        mov     dx, ax
.block: push    dx
        push    ax
        mov     bx, [handle]
        mov     dx, buf
        mov     cx, BUFSIZE
        mov     ah, 0x3F
        int     0x21
        mov     cx, ax
        pop     ax
        pop     dx
        jc      .bad
        jcxz    .end
        mov     si, buf
.byte:  xor     al, [si]
        inc     si
        mov     bl, al
        xor     bh, bh
        shl     bx, 1
        shl     bx, 1
        mov     al, ah
        mov     ah, dl
        mov     dl, dh
        xor     dh, dh
        xor     ax, [crctab + bx]
        xor     dx, [crctab + bx + 2]
        loop    .byte
        jmp     .block
.end:   not     ax
        not     dx
        cmp     ax, [crc]
        jne     .bad
        cmp     dx, [crc + 2]
        jne     .bad
        mov     bx, [handle]
        mov     ah, 0x3E
        int     0x21
        ret
.bad:   mov     bx, [handle]
        mov     ah, 0x3E
        int     0x21
.say:   call    say
        db      'The image is damaged: start LDUPDATE again.', 13, 10, 0
        jmp     drop

; The file SI of the server to the tail DX ("-o file"), with CURL; AL = 's'
; for no meter. Fails if CURL does not get it.
fetch:  mov     [t_flags + 3], al
        mov     di, url
        push    si
        mov     si, t_flags
        call    copyz
        mov     si, dx
        call    copyz
        mov     al, ' '
        stosb
        mov     si, server
        call    copyz
        pop     si
        call    copyz
        mov     si, p_curl
        mov     di, url
        call    run
        jnc     .ret
        call    say
        db      'The download did not work.', 13, 10, 0
        jmp     drop
.ret:   ret

; Program SI, next to LDUPDATE.COM or else in C:\DOS, with the tail DI.
; Carry if it cannot start or its errorlevel is not 0
run:    push    di
        push    si
        mov     di, [homeend]
        call    copyz
        pop     si
        mov     dx, path
        mov     ax, 0x4300
        int     0x21
        jnc     .found
        mov     di, prog
        push    si
        mov     si, dosdir
        call    copyz
        pop     si
        call    copyz
        mov     dx, prog
.found: pop     si
; Program DX with the tail SI: as run
exec:   mov     di, tail + 1
        mov     al, ' '
        stosb
        call    copyz
        mov     ax, di
        sub     ax, tail + 1
        cmp     ax, 127
        jb      .fits
        call    say
        db      'The server', 39, 's address is too long.', 13, 10, 0
        jmp     drop
.fits:  mov     byte [di], 13
        mov     [tail], al
        mov     [pb + 4], cs
        mov     [pb + 8], cs
        mov     [pb + 12], cs
        mov     [stack], sp
        mov     bx, pb
        mov     ax, 0x4B00
        int     0x21
        cli
        push    cs
        pop     ss
        mov     sp, [cs:stack]
        sti
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        jc      .ret
        mov     ah, 0x4D
        int     0x21
        cmp     al, 1                   ; carry if 0
        cmc
.ret:   ret

; path = the directory LDUPDATE.COM is in, [homeend] where a name goes
home:   mov     es, [0x2C]              ; the environment, then its name
        xor     di, di
        xor     al, al
.var:   mov     cx, 0xFFFF
        repne   scasb
        cmp     [es:di], al
        jne     .var
        lea     si, [di + 3]
        push    ds
        push    es
        pop     ds
        pop     es
        mov     di, path
        mov     bx, di
.name:  lodsb
        stosb
        cmp     al, '\'
        jne     .end
        mov     bx, di                  ; behind the last backslash
.end:   or      al, al
        jnz     .name
        push    es
        pop     ds
        mov     [homeend], bx
        ret

; SERVER= from LDUPDATE.CFG next to LDUPDATE.COM, if there is one
config: mov     di, [homeend]
        mov     si, n_cfg
        call    copyz
        mov     dx, path
        mov     ax, 0x3D00
        int     0x21
        jc      .ret
        mov     bx, ax
        mov     dx, txt
        mov     cx, TXTSIZE - 1
        mov     ah, 0x3F
        int     0x21
        jnc     .read
        xor     ax, ax
.read:  mov     si, ax
        mov     byte [txt + si], 0
        mov     ah, 0x3E
        int     0x21
        mov     si, txt
.line:  mov     di, n_server            ; SERVER=, at a line's start
.cmp:   mov     ah, [di]
        or      ah, ah
        jz      .found
        lodsb
        call    upper
        inc     di
        cmp     al, ah
        je      .cmp
        dec     si
.skip:  lodsb                           ; the next line
        or      al, al
        jz      .ret
        cmp     al, 10
        jne     .skip
        jmp     .line
.found: mov     di, server
.copy:  lodsb
        cmp     al, ' '
        jb      .end
        stosb
        jmp     .copy
.end:   mov     byte [di], 0
.ret:   ret

; /SERVER url (or /SERVER:url, /SERVER="url")
args:   mov     si, 0x81
.next:  lodsb
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        jne     .next
        mov     di, n_server
.cmp:   lodsb
        call    upper
        cmp     al, [di]
        je      .same
        dec     si                      ; (it may be the CR)
        jmp     .next
.same:  inc     di
        cmp     byte [di], '='
        jne     .cmp
        lodsb                           ; a space, : or =
        cmp     al, 13
        je      .ret
.blank: lodsb
        cmp     al, ' '
        je      .blank
        mov     ah, ' '                 ; what ends it
        cmp     al, '"'
        jne     .first
        mov     ah, al
        lodsb
.first: mov     di, server
.copy:  cmp     al, 13
        je      .end
        cmp     al, ah
        je      .end
        stosb
        lodsb
        jmp     .copy
.end:   mov     byte [di], 0
.ret:   ret

; server: http:// before it without a scheme, a / behind it unless it ends
; in / or =
fixurl: mov     si, server
.scan:  lodsb
        or      al, al
        jz      .none
        cmp     al, '/'                 ; (a proxy's ...?url=http://...)
        je      .none
        cmp     al, ':'
        jne     .scan
        cmp     word [si], '//'
        je      .end
.none:  mov     si, server              ; move it up by 7
        mov     di, url
        call    copyz
        mov     si, http
        mov     di, server
        call    copyz
        mov     si, url
        call    copyz
.end:   mov     si, server
.last:  lodsb
        or      al, al
        jnz     .last
        mov     al, [si - 2]
        cmp     al, '/'
        je      .ret
        cmp     al, '='
        je      .ret
        mov     word [si - 1], '/'
.ret:   ret

; SI to DI with its 0; DI on the 0
copyz:  lodsb
        stosb
        or      al, al
        jnz     copyz
        dec     di
        ret

d_server:       db 'https://bastetfurry.github.io/lionsdos/', 0
http:           db 'http://', 0
n_server:       db 'SERVER='
                db 0
n_cfg:          db 'LDUPDATE.CFG', 0
n_latest:       db 'latest.txt', 0
n_lionsdos:     db 'LionsDOS ', 0
n_kernel:       db 'C:\LIONSDOS.SYS', 0
dosdir:         db 'C:\DOS\', 0
p_curl:         db 'CURL.COM', 0
p_mount:        db 'MOUNT.COM', 0
p_setup:        db 'D:\SETUP.COM', 0
t_flags:        db '-fLs ', 0           ; (the s becomes a space for the meter)
t_txt:          db '-o C:\LDUPDATE.TXT', 0
t_img:          db '-o C:\LDUPDATE.IMG', 0
t_mount:        db 'D: C:\LDUPDATE.IMG', 0
t_umount:       db 'D: /D', 0
t_setup:        db '/U', 0
pb:             dw 0, tail, 0, 0x5C, 0, 0x6C, 0

        %include "lib.inc"

section .bss
bss:
ours:           resw 1                  ; the running kernel's version
newer:          resw 1                  ; the server's
crc:            resw 2
image:          resw 1                  ; its name, in txt
note:           resw 1                  ; what is new, in txt
handle:         resw 1
homeend:        resw 1
stack:          resw 1
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
server:         resb 136
url:            resb 136
prog:           resb 80
tail:           resb 130
path:           resb 128
txt:            resb TXTSIZE
bss_end:
crctab:         resb 1024
buf:            resb BUFSIZE
                resb 512
stack_top:
