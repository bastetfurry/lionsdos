; SPDX-License-Identifier: GPL-3.0-only
; ASSIGN: one drive letter for another.
;
;   ASSIGN                  every drive is itself again
;   ASSIGN x=y [x=y ...]    x: means y: ("x: = y:" too; "x=x" undoes it)
;   ASSIGN /S[TATUS]        lists them
;
; As MS-DOS 5's, but the kernel does the work: ASSIGN writes into the drive
; table (CDS, the byte after the cluster) and stays out of memory. Errors go
; to standard error and give errorlevel 1 (MS-DOS's leaves any number).
        cpu     8086
        org     0x100

CDS_SIZE        equ 0x58
CDS_ATTR        equ 0x43
CDS_ASSIGN      equ 0x4B

start:  cld
        mov     ah, 0x52                ; the drive table
        int     0x21
        mov     al, [es:bx + 0x21]
        mov     [last], al
        les     di, [es:bx + 0x16]
        mov     [cds], di
        mov     [cds + 2], es
        push    ds
        pop     es
        mov     di, table               ; what each drive will be + 1
        mov     cx, 26
        xor     al, al
        rep     stosb
        mov     [status], al
        mov     [items], al
        xor     dx, dx                  ; the present ones
.now:   cmp     dl, [last]
        jae     .parse
        call    cdsof
        mov     al, [es:bx + CDS_ASSIGN]
        mov     bx, dx
        mov     [table + bx], al
        inc     dx
        jmp     .now

.parse: push    ds
        pop     es
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
.next:  call    skip
        je      .parsed
        mov     [item], si
        cmp     al, '/'
        je      .switch
        cmp     al, '='
        je      .missing
        lodsb                           ; x
        call    upper
        mov     [x], al
        call    colon
        call    skip
        cmp     al, '='
        jne     .noeq
        inc     si
        mov     [eq], si
        call    skip
        cmp     al, '='
        je      .missing
        call    issep
        je      .noy
        cmp     al, '/'
        je      .noy
        lodsb                           ; y
        call    upper
        mov     [y], al
        call    colon
        mov     al, [x]                 ; both drives there?
        sub     al, 'A'
        cmp     al, 26
        jae     .notallowed
        call    valid
        jc      .badx
        mov     dl, al
        mov     al, [y]
        sub     al, 'A'
        call    valid
        jc      .bady
        mov     bl, dl
        xor     bh, bh
        cmp     al, dl                  ; x=x: itself again
        mov     al, 0
        je      .set
        mov     al, [y]
        sub     al, 'A' - 1
.set:   mov     [table + bx], al
        inc     byte [items]
        jmp     .next

.switch:
        mov     dx, si                  ; /S or /STATUS
.sw:    inc     si
        call    issep
        je      .swend
        cmp     al, '/'
        jne     .sw
.swend: mov     cx, si
        sub     cx, dx
        mov     bx, dx
        mov     al, [bx + 1]
        cmp     al, '?'
        jne     .notq
        cmp     cx, 2
        je      help
.notq:  push    si
        mov     si, m_status
        dec     cx
        cmp     cx, 1
        je      .cmp
        cmp     cx, 6
        jne     .badsw
.cmp:   mov     al, [bx + 1]
        call    upper
        cmp     al, [si]
        jne     .badsw
        inc     bx
        inc     si
        loop    .cmp
        pop     si
        mov     byte [status], 1
        jmp     .next
.badsw: pop     si
        mov     ax, m_switch
        jmp     short .word

.missing:                               ; a "=" without a drive
        mov     [item + 2], si
        inc     si
        mov     ax, m_missing
        jmp     short .report
.noeq:  mov     ax, m_param             ; no "=": the whole word
.word:  xchg    ax, di
.char:  call    issep
        je      .ended
        inc     si
        jmp     .char
.ended: xchg    ax, di
        jmp     short .from
.noy:   mov     si, [eq]                ; "x=" and nothing
        mov     ax, m_param
        jmp     short .from
.notallowed:
        mov     ax, m_value
        jmp     short .upto
.badx:  mov     ax, m_param
.upto:  mov     si, [eq]                ; "x="
        jmp     short .from
.bady:  mov     ax, m_param             ; "x=y"
.from:  mov     dx, [item]
        mov     [item + 2], dx
.report:                                ; AX, then [item + 2] up to SI; the
        mov     dx, [item + 2]          ; first one with the blanks before it
        cmp     byte [items], 0
        jne     .err
        cmp     dx, [item]
        jne     .err
        mov     dx, 0x81
.err:   mov     cx, si
        sub     cx, dx
        push    dx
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
        mov     ax, 0x4C01
        int     0x21

.parsed:
        cmp     byte [items], 0         ; nothing: all undone
        jne     .write
        cmp     byte [status], 0
        jne     list
        mov     di, table
        mov     cx, 26
        xor     al, al
        rep     stosb
.write: xor     dx, dx                  ; all at once, or nothing
.each:  cmp     dl, [last]
        jae     quit
        call    cdsof
        mov     si, dx
        mov     al, [table + si]
        mov     [es:bx + CDS_ASSIGN], al
        inc     dx
        jmp     .each

list:   xor     dx, dx
.drive: cmp     dl, [last]
        jae     quit
        mov     bx, dx
        mov     al, [table + bx]
        or      al, al
        jz      .other
        add     al, 'A' - 1
        mov     [m_to + 1], al
        mov     al, dl
        add     al, 'A'
        mov     [m_from + 1], al
        mov     si, m_orig
        mov     bx, 1
        push    dx
        call    putsz
        pop     dx
.other: inc     dx
        jmp     .drive

help:   mov     si, m_help
        mov     bx, 1
        call    putsz
quit:   mov     ax, 0x4C00
        int     0x21

; ---- helpers --------------------------------------------------------------

; Drive AL (0 = A:) there, not JOINed? Carry if not.
valid:  cmp     al, [last]
        jae     .no
        push    dx
        push    ax
        mov     dl, al
        call    cdsof
        mov     ah, [es:bx + CDS_ATTR + 1]
        push    ds
        pop     es
        test    ah, 0x20
        jnz     .not
        test    ah, 0x50
        jz      .not
        pop     ax
        pop     dx
        clc
        ret
.not:   pop     ax
        pop     dx
.no:    stc
        ret

cdsof:  mov     al, CDS_SIZE            ; DL's CDS to ES:BX
        mul     dl
        les     bx, [cds]
        add     bx, ax
        ret

colon:  cmp     byte [si], ':'          ; past a ":"
        jne     .ret
        inc     si
.ret:   ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 0x20
.ret:   ret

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
.ret:   ret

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

m_status:       db 'STATUS'
m_switch:       db 'Invalid switch - ', 0
m_param:        db 'Invalid parameter - ', 0
m_missing:      db 'Required parameter missing - ', 0
m_value:        db 'Parameter value not allowed - ', 0
m_orig:         db 'Original'
m_from:         db ' ?: set to'
m_to:           db ' ?:'
m_crlf:         db 13, 10, 0
m_help:         db 'Lets one drive letter mean another.', 13, 10, 13, 10
                db 'ASSIGN [x=y [...]]', 13, 10
                db 'ASSIGN /STATUS', 13, 10, 13, 10
                db '  x=y      x: means y: from now on; x=x undoes it', 13, 10
                db '  /STATUS  lists what is assigned', 13, 10, 13, 10
                db 'ASSIGN alone undoes them all.', 13, 10, 0

        section .bss
cds:    resd 1
item:   resw 2                          ; where it starts, and what to show
eq:     resw 1                          ; after its "="
last:   resb 1
status: resb 1
items:  resb 1
x:      resb 1
y:      resb 1
table:  resb 26
