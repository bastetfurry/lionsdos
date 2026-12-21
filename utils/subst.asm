; SPDX-License-Identifier: GPL-3.0-only
%ifndef JOIN
; SUBST: a directory as a drive of its own.
;
;   SUBST                   lists them
;   SUBST d: [d:]path       d: shows path
;   SUBST d: /D             d: is gone again
%else
; JOIN: a drive as a directory on another drive.
;
;   JOIN                    lists them
;   JOIN d: [d:]path        d: is seen in path, an empty directory that is
;                           made if it is not there, and is no drive itself
;   JOIN d: /D              d: is a drive again
%endif
;
; As MS-DOS 5's, both change the drive table (CDS) the kernel reads, and
; stay out of memory. Errors go to standard error and give errorlevel 1.
        cpu     8086
        org     0x100

CDS_SIZE        equ 0x58
CDS_ATTR        equ 0x43                ; 4000h a disk, 2000h JOINed, 1000h SUBST
CDS_DPB         equ 0x45
CDS_ROOT        equ 0x4F

start:  cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     ah, 0x52                ; the drive table
        int     0x21
        lea     ax, [bx + 0x34]         ; JOINed drives, counted
        mov     [njoined], ax
        mov     [njoined + 2], es
        mov     al, [es:bx + 0x21]
        mov     [last], al
        les     di, [es:bx + 0x16]
        mov     [cds], di
        mov     [cds + 2], es
        mov     ah, 0x19
        int     0x21
        mov     [cur], al
        mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        push    ds
        pop     es
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13

; ---- the command line: up to two parameters and /D -------------------------
        mov     di, args
.next:  call    skip
        je      .parsed
        cmp     al, '/'
        jne     .param
        mov     dx, si                  ; a switch, up to the next one
.sw:    inc     si
        call    issep
        je      .swend
        cmp     al, '/'
        jne     .sw
.swend: mov     cx, si
        sub     cx, dx
        cmp     cx, 2
        jne     .badsw
        mov     bx, dx
        mov     al, [bx + 1]
        cmp     al, '?'
        je      help
        and     al, 0xDF
        cmp     al, 'D'
        jne     .badsw
%ifdef JOIN
        dec     bx                      ; right behind a parameter: MS-DOS's
        xchg    bx, si                  ; JOIN will not have it, its SUBST
        call    issep                   ; will
        xchg    bx, si
        jne     .attached
%endif
        mov     byte [del], 1
        jmp     .next
.badsw: mov     ax, m_switch
        jmp     bad
%ifdef JOIN
.attached:
        mov     dx, m_d
        mov     cx, 2
        jmp     badparam
%endif
.param: mov     dx, si                  ; a parameter
.par:   inc     si
        call    issep
        je      .parend
        cmp     al, '/'
        jne     .par
.parend:
        cmp     di, args_end
        jae     .third
        mov     [di], dx
        mov     [di + 2], si
        add     di, 4
        jmp     .next
.third: cmp     word [extra], 0
        jne     .next
        mov     [extra], dx
        mov     [extra + 2], si
        jmp     .next

.parsed:
        sub     di, args                ; DI = 4 * parameters
        cmp     byte [del], 0
        jne     delete
        or      di, di
        jz      list
        cmp     word [extra], 0
        je      .two
        mov     dx, [extra]
        mov     cx, [extra + 2]
        sub     cx, dx
        jmp     short delete.many
.two:   cmp     di, 8
        je      make
        jmp     arg1bad

; ---- SUBST d: /D, JOIN d: /D -------------------------------------------------
delete: cmp     di, 4
        je      .one
        mov     dx, m_d                 ; MS-DOS names the switch
        mov     cx, 2
.many:  mov     ax, m_many
        jmp     bad
.one:   call    drive
        jc      arg1bad
        test    byte [es:bx + CDS_ATTR + 1], KIND
        jz      arg1bad
%ifndef JOIN
        cmp     dl, [cur]
        je      arg1bad
        xor     ax, ax                  ; no drive at all
%else
        push    es
        les     si, [njoined]
        dec     byte [es:si]
        pop     es
        mov     ax, 0x4000              ; a disk again
%endif
        mov     [es:bx + CDS_ATTR], ax
        mov     di, bx
        mov     al, dl
        add     al, 'A'
        stosb
        mov     ax, ':\'
        stosw
        xor     ax, ax
        stosb
        mov     word [es:bx + CDS_ROOT], 2
        mov     word [es:bx + CDS_DPB + 4], ax ; the cluster
quit:   mov     ax, 0x4C00
        int     0x21

; ---- SUBST d: path, JOIN d: path ---------------------------------------------
%ifndef JOIN
make:   call    drvarg                  ; as MS-DOS's: the path is checked
        jc      arg1bad                 ; before the drive
%else
make:   call    drive
        jc      arg1bad
        cmp     byte [es:bx + CDS_ATTR + 1], 0x40 ; a disk, not the current one
        jne     arg1bad
        cmp     dl, [cur]
        je      arg1bad
%endif
        mov     [drv], dl
        push    ds
        pop     es
        mov     si, [args + 4]          ; the path, to name
        mov     cx, [args + 6]
        sub     cx, si
        cmp     cx, 66
        ja      pathbad
        mov     di, name
        rep     movsb
        mov     byte [di], 0
        mov     si, name
.wild:  lodsb
        cmp     al, '?'
        je      pathbad
        cmp     al, '*'
        je      pathbad
        or      al, al
        jnz     .wild
        mov     si, name
        mov     di, path
        mov     ah, 0x60
        int     0x21
        jc      pathbad
        mov     di, path                ; its end
        xor     al, al
        mov     cx, -1
        repne   scasb
        dec     di
        mov     cx, di
        sub     cx, path                ; CX = its length
        cmp     cx, 3
%ifndef JOIN
        je      .dir                    ; a root
%else
        jbe     pathbad                 ; a root
        mov     al, [path]              ; not on the drive itself
        sub     al, 'A'
        cmp     al, [drv]
        je      pathbad
%endif
        cmp     byte [di - 1], '\'
        je      pathbad
        push    cx
        mov     dx, path
        mov     cx, 0x16
        mov     ah, 0x4E
        int     0x21
        pop     cx
%ifndef JOIN
        jc      pathbad
        test    byte [dta + 21], 0x10
        jz      arg2bad
%else
        jnc     .there
        mov     dx, path                ; make it
        mov     ah, 0x39
        int     0x21
        jc      arg2bad
        jmp     short .dir
.there: test    byte [dta + 21], 0x10
        jz      arg2bad
        mov     word [di], '\*'         ; empty?
        mov     word [di + 2], '.*'
        mov     byte [di + 4], 0
        push    cx
        mov     dx, path
        mov     cx, 0x16
        mov     ah, 0x4E
.entry: int     0x21
        jc      .empty
        mov     ah, 0x4F
        cmp     byte [dta + 30], '.'
        je      .entry
        mov     ax, m_full
        mov     dx, [args + 4]
        mov     cx, [args + 6]
        sub     cx, dx
        jmp     bad
.empty: pop     cx
        xor     ax, ax                  ; without the "\*.*" again
        mov     [di], ax
        mov     [di + 2], ax
        mov     [di + 4], al
        mov     ah, 0x0D                ; nothing of it in the buffers
        int     0x21
%endif
.dir:   cmp     cx, 66                  ; more than a drive's path holds
        ja      arg2bad
%ifndef JOIN
        call    drive                   ; the drive now
        jc      arg1bad
        mov     al, [es:bx + CDS_ATTR + 1]
        test    al, 0x10
        jz      .free
        mov     si, m_already
        call    errsz
        jmp     fail
.free:  test    al, 0xF0                ; a drive already
        jnz     arg1bad
%endif
%ifndef JOIN
        mov     dl, [path]              ; the drive it is on
        sub     dl, 'A'
%else
        mov     dl, [drv]               ; its own (DOS finds it by number)
%endif
        call    cdsof
        les     ax, [es:bx + CDS_DPB]
        mov     [dpbp], ax
        mov     [dpbp + 2], es
        mov     dl, [drv]
        call    cdsof
        mov     di, bx
        mov     si, path                ; the path (zeros behind it in
        push    cx                      ; the bss) and the drive's DPB
        mov     cx, 67
        rep     movsb
        lea     di, [bx + CDS_DPB]
        mov     si, dpbp
        movsw
        movsw
        xor     ax, ax
        stosw                           ; the cluster, and the rest unused
        stosw
        stosw
        pop     cx
%ifndef JOIN
        cmp     cl, 3
        jne     .sub
        dec     cx                      ; "C:\": the root ends at 2
.sub:   mov     ax, 0x5000
%else
        push    es
        les     si, [njoined]
        inc     byte [es:si]
        pop     es
        mov     ax, 0x6000
%endif
        mov     [es:bx + CDS_ATTR], ax
        mov     [es:bx + CDS_ROOT], cx
        jmp     quit

; ---- SUBST, JOIN: the list ---------------------------------------------------
list:   xor     dx, dx
.drive: cmp     dl, [last]
        jae     quit
        call    cdsof
        test    byte [es:bx + CDS_ATTR + 1], KIND
        jz      .other
        mov     al, dl
        add     al, 'A'
        mov     [line], al
        mov     di, line + 6
        mov     cx, [es:bx + CDS_ROOT]
        cmp     cx, 3
        jae     .copy
        mov     cl, 3
.copy:  mov     al, [es:bx]
        inc     bx
        mov     [di], al
        inc     di
        loop    .copy
        mov     word [di], 0x0A0D
        inc     di
        inc     di
        mov     cx, di
        push    dx
        mov     dx, line
        sub     cx, dx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        pop     dx
.other: inc     dx
        jmp     .drive

; ---- helpers --------------------------------------------------------------

; The first parameter as a drive: DL = it (0 = A:), ES:BX = its CDS. Carry
; if it is none or beyond LASTDRIVE; drvarg only reads it.
drive:  call    drvarg
        jc      .no
        cmp     dl, [last]
        jb      cdsof
.no:    stc
        ret
drvarg: mov     si, [args]
        mov     ax, [args + 2]
        sub     ax, si
        cmp     ax, 2
        jne     .no
        cmp     byte [si + 1], ':'
        jne     .no
        mov     dl, [si]
        and     dl, 0xDF
        sub     dl, 'A'
        cmp     dl, 26
        cmc
        ret
.no:    stc
        ret
cdsof:  mov     al, CDS_SIZE            ; DL's CDS to ES:BX
        mul     dl
        les     bx, [cds]
        add     bx, ax
        clc
        ret


; Past blanks and separators: AL = the next character, ZF at the end
skip:   call    issep
        jne     .ret
        cmp     al, 13
        je      .ret
        inc     si
        jmp     skip
.ret:   ret
issep:  mov     al, [si]                ; ZF if [SI] ends a parameter
        cmp     al, 13
        je      .ret
        cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, ';'
        je      .ret
        cmp     al, '"'
.ret:   ret

help:   mov     si, m_help
        mov     bx, 1
        call    putsz
        jmp     quit

arg2bad:
%ifdef JOIN
pathbad:
%endif
        mov     dx, [args + 4]
        mov     cx, [args + 6]
        jmp     short span
%ifndef JOIN
pathbad:
        mov     ax, m_path
        mov     dx, [args + 4]
        mov     cx, [args + 6]
        sub     cx, dx
        jmp     short bad
%endif
arg1bad:
        mov     dx, [args]
        mov     cx, [args + 2]
span:   sub     cx, dx
badparam:
        mov     ax, m_param
bad:    push    dx                      ; message AX, then CX at DX
        push    cx
        mov     si, ax
        call    errsz
        pop     cx
        pop     dx
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        mov     si, m_crlf
        call    errsz
fail:   mov     ax, 0x4C01
        int     0x21

errsz:  mov     bx, 2
putsz:  mov     dx, si                  ; SI to handle BX, ends with 0
.end:   lodsb
        or      al, al
        jnz     .end
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     ah, 0x40
        int     0x21
        ret

m_switch:       db 'Invalid switch - ', 0
m_param:        db 'Invalid parameter - ', 0
m_d:            db '/D'
m_crlf:         db 13, 10, 0
line:           db '?: => '
%ifndef JOIN
KIND equ 0x10
m_many:         db 'Incorrect number of parameters - ', 0
m_path:         db 'Path not found - ', 0
m_already:      db 'Drive already SUBSTed', 13, 10, 0
m_help:         db 'Shows a directory as a drive of its own.', 13, 10, 13, 10
                db 'SUBST [d: [d:]path]', 13, 10
                db 'SUBST d: /D', 13, 10, 13, 10
                db '  d:    the new drive', 13, 10
                db '  path  the directory it shows', 13, 10
                db '  /D    takes the drive away again', 13, 10, 13, 10
                db 'SUBST alone lists them.', 13, 10, 0
%else
KIND equ 0x20
m_many:         db 'Too many parameters - ', 0
m_full:         db 'Directory not empty - ', 0
m_help:         db 'Shows a drive as a directory on another one.', 13, 10, 13, 10
                db 'JOIN [d: [d:]path]', 13, 10
                db 'JOIN d: /D', 13, 10, 13, 10
                db '  d:    the drive, which then is no drive of its own', 13, 10
                db '  path  an empty directory to see it in, made if needed;', 13, 10
                db '        not a root', 13, 10
                db '  /D    makes it a drive again', 13, 10, 13, 10
                db 'JOIN alone lists them.', 13, 10, 0
%endif

        section .bss
bss:
args:   resw 4                          ; start and end of two parameters
args_end:
extra:  resw 2                          ; a third one
cds:    resd 1
last:   resb 1
cur:    resb 1
drv:    resb 1
del:    resb 1
name:   resb 68
path:   resb 128 + 5                    ; (AH=60h, then JOIN's "\*.*")
dpbp:   resd 1
njoined: resd 1
dta:    resb 43
bss_end:
