; SPDX-License-Identifier: GPL-3.0-only
; MODE: the serial and parallel ports, the screen and the keyboard.
;
;   MODE COMn[:] baud[,parity[,data[,stop[,retry]]]]
;   MODE COMn[:] BAUD=b [PARITY=p] [DATA=d] [STOP=s] [RETRY=r]
;   MODE LPTn[:] [cols][,lines][,retry]      or COLS=c LINES=l RETRY=r
;   MODE LPTn[:]=COMm[:]                     the printer's output to COMm
;   MODE 40|80|BW40|BW80|CO40|CO80|MONO[,R|L|lines][,T]
;   MODE CON[:] [COLS=c] [LINES=l] [RATE=r DELAY=d]
;   MODE [device] [/STATUS]
;
; As MS-DOS 5's. LionsDOS extensions: the serial port is set on the chip,
; not through the BIOS, so 19200 to 115200 baud and mark and space parity
; work, and the status of a serial port shows its settings. Retries and
; rerouting need a resident part, which is copied into its own PSP: 256
; bytes, once. There are no code pages (MODE CON CP ...).
        cpu     8086
        org     0x100

        section .text
start:  jmp     main

; ---- resident: copied down to PSP:60h -----------------------------------
        section res align=16 follows=.text vstart=0x60
IMAGE   equ     section.res.start

lpts:   dw      0, 0, 0                 ; LPT1-3: low COMm + 1 it goes to,
                                        ; high retry ('B', 'E', 'R' or 0)
comtry: db      0, 0, 0, 0              ; COM1-4: retry
old14:  dd      0
old17:  dd      0
old2f:  dd      0

new2f:  cmp     ax, 0x4C4D              ; "MODE here?": AX = 4D4Ch, ES = it
        jne     .on
        push    cs
        pop     es
        xchg    ah, al
        iret
.on:    jmp     far [cs:old2f]

new14:  cmp     ah, 1                   ; sending a byte
        jne     .on
        cmp     dx, 4
        jae     .on
        push    bx
        mov     bx, dx
        mov     bl, [cs:bx + comtry]
        mov     bh, al
        or      bl, bl
        jnz     .again
        pop     bx
.on:    jmp     far [cs:old14]
.again: sti                             ; a long wait: the clock goes on
        mov     al, bh
        mov     ah, 1
        pushf
        call    far [cs:old14]
        test    ah, 0x80                ; timed out
        jz      .done
        cmp     bl, 'B'
        je      .again
        cmp     bl, 'R'
        jne     .done
        and     ah, 0x7F                ; as if it went
.done:  pop     bx
        iret

new17:  cmp     dx, 3
        jae     .on
        cmp     ah, 1
        je      .on                     ; initialising: the BIOS's
        push    bx
        mov     bx, dx
        shl     bx, 1
        mov     bx, [cs:bx + lpts]
        or      bl, bl
        jnz     .serial
        or      bh, bh
        jnz     .retry
        pop     bx
.on:    jmp     far [cs:old17]
.serial:
        or      ah, ah                  ; status: ready
        mov     ah, 0x90
        jnz     .back
        push    dx                      ; printing: to the serial port
        mov     dl, bl
        dec     dx                      ; (DH = 0)
        mov     ah, 1
        int     0x14
        pop     dx
        shl     ah, 1
        mov     ah, 0x90
        jnc     .back
        mov     ah, 0x09                ; time-out, I/O error
.back:  pop     bx
        iret
.retry: push    ax
.again: sti                             ; a long wait: the clock goes on
        pushf
        call    far [cs:old17]
        mov     bl, ah                  ; BL = printer status
        pop     ax
        push    ax
        or      ah, ah
        jnz     .status
        test    bl, 1                   ; printing: timed out?
        jz      .done
        cmp     bh, 'B'
        je      .again
        jmp     short .busy
.status:
        test    bl, 0x80                ; not busy
        jnz     .done
        cmp     bh, 'B'
        je      .done
.busy:  cmp     bh, 'R'
        jne     .error
        mov     bl, 0x90
        jmp     short .done
.error: or      bl, 0x08
.done:  pop     ax
        mov     ah, bl
        pop     bx
        iret
RESEND:

; ---- the rest goes away -------------------------------------------------
        section tool follows=res

; What the first word is: 4 characters, the kind, a number
L_LPT   equ     1
L_COM   equ     2
L_CON   equ     3
L_SCR   equ     4
devices:
        db      'LPT1', L_LPT, 0, 'LPT2', L_LPT, 1, 'LPT3', L_LPT, 2
        db      'COM1', L_COM, 0, 'COM2', L_COM, 1, 'COM3', L_COM, 2
        db      'COM4', L_COM, 3, 'CON', 0, L_CON, 0
        db      'BW40', L_SCR, 0, 'CO40', L_SCR, 1, 'BW80', L_SCR, 2
        db      'CO80', L_SCR, 3, 'MONO', L_SCR, 7
        db      '40', 0, 0, L_SCR, 0x40, '80', 0, 0, L_SCR, 0x80
        db      0

; The keywords of each kind, in the order of their places
keys_lpt:
        db      'COLS', 0, 'LINES', 0, 'RETRY', 0, 0
keys_com:
        db      'BAUD', 0, 'PARITY', 0, 'DATA', 0, 'STOP', 0, 'RETRY', 0, 0
keys_con:
        db      'COLS', 0, 'LINES', 0, 'RATE', 0, 'DELAY', 0, 0

; Baud rates: the divisor of 115200, the name. Two digits are enough.
bauds:  dw      1047
        db      '110', 0
        dw      768
        db      '150', 0
        dw      384
        db      '300', 0
        dw      192
        db      '600', 0
        dw      96
        db      '1200', 0
        dw      48
        db      '2400', 0
        dw      24
        db      '4800', 0
        dw      12
        db      '9600', 0
        dw      6
        db      '19200', 0
        dw      3
        db      '38400', 0
        dw      2
        db      '57600', 0
        dw      1
        db      '115200', 0
        dw      0

main:   cld
        mov     di, bss_start
        mov     cx, bss_end - bss_start
        xor     ax, ax
        rep     stosb
        mov     ax, 0x4C4D              ; already resident?
        int     0x2F
        cmp     ax, 0x4D4C
        je      .there
        mov     ax, IMAGE - 0x60        ; no: the copy waiting here
        mov     cl, 4                   ; (IMAGE: on a paragraph)
        shr     ax, cl
        mov     bx, cs
        add     ax, bx
        mov     es, ax
        mov     byte [mine], 1
.there: mov     [resseg], es
        push    ds
        pop     es
        mov     si, 0x81
        mov     bl, [0x80]
        mov     bh, 0
        mov     [si + bx], bh
.first: call    blanks
        jz      .status
        cmp     al, '/'
        jne     .device
        call    switch
        jmp     .first
.status:
        jmp     statall

.device:
        mov     [devtok], si
        call    getword                 ; the device or screen
        mov     si, devices
.find:  cmp     byte [si], 0
        je      .bad
        mov     di, dname
        mov     cx, 4
        push    si
        repe    cmpsb
        pop     si
        jne     .other
        cmp     byte [dname + 4], 0
        je      .found
.other: add     si, 6
        jmp     .find
.bad:   mov     si, [devtok]
        jmp     badtok
.found: mov     ax, [si + 4]
        mov     [kind], al
        mov     [port], ah
        mov     si, [wordend]
        cmp     byte [si], ':'
        jne     .comma
        inc     si
        jmp     short .lptis
.comma: call    blanks
        cmp     al, ','
        jne     .lptis
        inc     si
.lptis: cmp     byte [kind], L_LPT
        jne     .fields
        push    si
        call    blanks
        cmp     al, '='
        pop     ax
        je      reroute
        mov     si, ax
.fields:
        mov     [rest], si
        mov     bl, [kind]
        mov     bh, 0
        shl     bx, 1
        jmp     [bx + .kinds - 2]
.kinds: dw      lpt, com, con, screen

; ---- the command line ----------------------------------------------------

; Blanks at SI skipped; AL = the next character, ZF at the end
blanks: lodsb
        cmp     al, ' '
        je      blanks
        cmp     al, 9
        je      blanks
        dec     si
        or      al, al
        ret

; AL: a blank, ',', '/' or the end? ZF if so
isend:  or      al, al
        jz      .ret
        cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, '/'
.ret:   ret

; The letters and digits at SI to "word", in capitals; wordend after them
getword:
        mov     di, dname
        mov     cx, 5
        xor     ax, ax
        rep     stosw
        mov     di, dname
.next:  lodsb
        call    upper
        cmp     al, '0'
        jb      .end
        cmp     al, '9'
        jbe     .keep
        cmp     al, 'A'
        jb      .end
        cmp     al, 'Z'
        ja      .end
.keep:  cmp     di, dname + 8
        jae     .next
        stosb
        jmp     .next
.end:   dec     si
        mov     [wordend], si
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 'a' - 'A'
.ret:   ret

; A switch at SI: /STATUS, or as much of it as was typed
switch: mov     di, si
        inc     si
        mov     bx, m_status
.next:  lodsb
        call    isend
        je      .end
        call    upper
        cmp     al, [bx]
        jne     .bad
        inc     bx
        jmp     .next
.end:   dec     si
        cmp     bx, m_status
        je      .bad
        or      byte [status], 1
        ret
.bad:   cmp     al, '?'
        jne     .no
        lea     ax, [di + 2]
        cmp     si, ax
        jne     .no
        mov     al, [si]
        call    isend
        je      help
.no:    mov     si, di
        mov     dx, m_badswitch
        jmp     failtok

; The rest of the line into places: "value" fills the next one, "KEY=value"
; the one of that name (keys at [keys]), "," with nothing an empty one.
parse:  mov     si, [rest]
fields: mov     di, place
        mov     cx, 5 * 4
        xor     ax, ax
        rep     stosw
        mov     [next], al
.next:  call    blanks
        jz      .end
        cmp     al, '/'
        jne     .field
        call    switch
        jmp     .next
.field: mov     dx, si                  ; DX = the token
.scan:  lodsb
        call    isend
        jne     .scan
        dec     si
        push    si
        mov     cx, si
        sub     cx, dx                  ; CX = its length
        mov     di, dx
        mov     al, '='
        jcxz    .plain
        repne   scasb
        jne     .plain
        call    keyword                 ; BX = the place
        mov     byte [anykey], 1
        jmp     short .put
.plain: mov     di, dx                  ; the value is all of it
        mov     bl, [next]
        inc     byte [next]
        cmp     bl, [nplaces]
        jae     .toomany
        mov     bh, 0
.put:   pop     si
        mov     cl, 3
        shl     bx, cl                  ; 8 bytes a place
        add     bx, place
        mov     [bx], dx                ; the token
        mov     [bx + 2], si            ; its end
        mov     [bx + 4], di            ; the value (DI .. end)
        mov     byte [bx + 6], 1        ; there
        call    blanks
        cmp     al, ','
        jne     .next
        inc     si
        jmp     .next
.end:   ret
.toomany:
        mov     si, dx
        jmp     badtok

; The key of the token at DX, up to DI - 1 (the "="): BX = its place
keyword:
        mov     bx, [keys]
        or      bx, bx
        jz      .bad
        mov     ah, 0                   ; AH = the place
.key:   cmp     byte [bx], 0
        je      .bad
        mov     si, dx
.char:  lodsb
        call    upper
        cmp     si, di
        je      .end
        cmp     al, [bx]
        jne     .skip
        inc     bx
        jmp     .char
.end:   cmp     byte [bx], 0            ; the whole key
        jne     .skip
        mov     bl, ah
        mov     bh, 0
        ret
.skip:  inc     bx
        cmp     byte [bx - 1], 0
        jne     .skip
        inc     ah
        jmp     .key
.bad:   mov     si, dx
        jmp     badtok

; Place AL: SI = its value, CX = the value's length, ZF if empty
value:  mov     bl, al
        mov     bh, 0
        mov     cl, 3
        shl     bx, cl
        add     bx, place
        mov     si, [bx + 4]
        mov     cx, [bx + 2]
        sub     cx, si
        cmp     byte [bx + 6], 0
        je      .none
        or      cx, cx
.none:  ret

; Place AL is wrong: say so, with its token
badplace:
        mov     bl, al
        mov     bh, 0
        mov     cl, 3
        shl     bx, cl
        mov     si, [bx + place]
        jmp     badtok

; The number at SI, CX long: AX, carry if it is none
number: xor     ax, ax
        stc
        jcxz    .ret
        push    dx
        push    bx
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .bad
        mov     bh, 0
        push    bx
        mov     bx, 10
        mul     bx
        pop     bx
        jc      .bad
        add     ax, bx
        jc      .bad
        inc     si
        loop    .digit
        clc
        jmp     short .out
.bad:   stc
.out:   pop     bx
        pop     dx
.ret:   ret

; The value of place AL as a number from the list after the call (words, 0
; at the end): AX, ZF if it was empty. A number not there is an error.
choose: push    ax
        call    value
        pop     dx                      ; DL = the place
        pop     bx                      ; the list
        mov     dh, 0
        jz      .empty
        push    dx
        call    number
        pop     dx
        jc      .bad
.look:  cmp     word [bx], 0
        je      .bad
        cmp     ax, [bx]
        je      .ok
        inc     bx
        inc     bx
        jmp     .look
.empty: xor     ax, ax
        jmp     short .skip
.ok:    mov     dh, 1
.skip:  inc     bx                      ; returns after the list
        inc     bx
        cmp     word [bx - 2], 0
        jne     .skip
        or      dh, dh                  ; ZF if empty
        jmp     bx
.bad:   mov     al, dl
        jmp     badplace

; The value of place AL is one letter of the list at BX (0 at the end): AL
; = the letter, ZF if empty. Other letters are an error.
letter: push    ax
        push    bx
        call    value
        pop     bx
        pop     dx
        jz      .empty
        cmp     cx, 1
        jne     .bad
        lodsb
        call    upper
.look:  cmp     byte [bx], 0
        je      .bad
        cmp     al, [bx]
        je      .ok
        inc     bx
        jmp     .look
.ok:    or      sp, sp                  ; clears ZF
        ret
.empty: xor     al, al
        ret
.bad:   mov     al, dl
        jmp     badplace

; ---- output --------------------------------------------------------------

; The text after the call to standard output
say:    pop     si
        call    puts
        jmp     si

puts:   push    ax                      ; SI, to 0; SI after it
        push    bx
        mov     bx, 1
        call    write
        pop     bx
        pop     ax
        ret

; SI to 0 to handle BX; SI after the 0
write:  push    cx
        push    dx
        mov     dx, si
.len:   lodsb
        or      al, al
        jnz     .len
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     ah, 0x40
        int     0x21
        pop     dx
        pop     cx
        ret

putc:   push    si
        mov     [char], al
        mov     si, char
        call    puts
        pop     si
        ret

nl:     call    say
        db      13, 10, 0
        ret

nlnl:   call    nl
        jmp     nl

; AX in decimal
putdec: push    ax
        push    cx
        push    dx
        mov     cx, 10
        xor     dx, dx
        div     cx
        or      ax, ax
        jz      .digit
        call    putdec
.digit: mov     al, dl
        add     al, '0'
        call    putc
        pop     dx
        pop     cx
        pop     ax
        ret

; The four letters of the device, as "LPT1"
putdev: mov     si, dname
        jmp     puts

; ---- errors: to standard error, errorlevel 1 -------------------------------

badtok: mov     dx, m_badparm           ; SI = the token
; DX = the message, SI = the token as typed (to a blank, "," or "/")
failtok:
        mov     di, si
.end:   mov     al, [di]
        cmp     al, '/'
        jne     .end2
        cmp     di, si                  ; a switch starts with it
        je      .next
.end2:  call    isend
        je      .cut
.next:  inc     di
        jmp     .end
.cut:   mov     byte [di], 0
        push    si
        mov     si, dx
        call    eputs
        call    edash
        pop     si
        jmp     short fail

; DX = the message, and the device ("COM3") after it
faildev:
        mov     si, dx
        call    eputs
        call    edash
        mov     si, dname
; SI = the message (or the last of it)
fail:   call    eputs
        mov     si, m_nl
        call    eputs
        mov     ax, 0x4C01
        int     0x21

edash:  mov     si, m_dash
eputs:  push    bx
        mov     bx, 2
        call    write
        pop     bx
        ret

; ---- the resident part ------------------------------------------------------

; ES = where it is (here, until it stays), says so when it starts to be needed
resident:
        mov     es, [resseg]
        cmp     byte [mine], 1
        jne     .ret
        mov     byte [mine], 2          ; stays at the end
        call    say
        db      'Resident portion of MODE loaded', 13, 10, 13, 10, 0
.ret:   ret

; ---- the printer ports -----------------------------------------------------

; MODE LPTn=COMm
reroute:
        inc     si                      ; after "="
        call    blanks
        mov     [devtok], si
        push    word [dname]
        push    word [dname + 2]
        call    getword
        mov     si, [wordend]
        cmp     byte [si], ':'
        jne     .end
        inc     si
.end:   call    blanks
        jnz     .bad
        mov     ax, [dname]
        cmp     ax, 'CO'
        jne     .bad
        mov     al, [dname + 2]
        cmp     al, 'M'
        jne     .bad
        mov     al, [dname + 3]
        sub     al, '1'
        cmp     al, 3
        ja      .bad
        cmp     byte [dname + 4], 0
        jne     .bad
        mov     ah, 0
        mov     bx, ax
        call    comport
        jz      .none
        pop     word [dname + 2]
        pop     word [dname]
        push    bx
        call    resident
        pop     ax
        inc     ax
        mov     bl, [port]
        mov     bh, 0
        shl     bx, 1
        mov     [es:bx + lpts], al
        push    ax
        call    putdev
        call    say
        db      ': rerouted to COM', 0
        pop     ax
        add     al, '0'
        call    putc
        mov     al, ':'
        call    putc
        jmp     done
.none:  mov     dx, m_illegal
        jmp     faildev
.bad:   mov     si, [devtok]
        jmp     badtok

lpt:    mov     word [keys], keys_lpt
        mov     byte [nplaces], 3
        call    parse
        mov     al, 0                   ; columns
        call    choose
        dw      80, 132, 0
        mov     [cols], ax
        mov     al, 1                   ; lines per inch
        call    choose
        dw      6, 8, 0
        mov     [lines], ax
        mov     al, 2
        call    retry
        mov     [try], al
        cmp     byte [status], 0
        je      .set
        mov     al, [next]              ; MODE LPTn /STATUS
        or      al, [anykey]
        jz      .status
.set:   mov     es, [resseg]
        mov     bl, [port]
        mov     bh, 0
        shl     bx, 1
        mov     byte [es:bx + lpts], 0
        call    putdev
        call    say
        db      ': not rerouted', 13, 10, 13, 10, 0
        call    lptport
        jz      .none
        mov     ax, [cols]
        or      ax, ax
        jz      .lines
        push    ax
        mov     al, 0x0F                ; condensed: 132
        cmp     byte [cols], 132
        je      .cols
        mov     al, 0x12                ; 80
.cols:  call    print
        call    putdev
        call    say
        db      ': set for ', 0
        pop     ax
        call    putdec
        call    nlnl
.lines: mov     ax, [lines]
        or      ax, ax
        jz      .retry
        mov     al, 27
        call    print
        mov     al, '0'                 ; 1/8 inch
        cmp     byte [lines], 8
        je      .lpi
        mov     al, '2'                 ; 1/6 inch
.lpi:   call    print
        call    say
        db      'Printer lines per inch set', 13, 10, 13, 10, 0
.retry: mov     al, [try]
        or      al, al
        jz      .store
        push    ax
        call    resident
        pop     ax
.store: mov     es, [resseg]
        mov     bl, [port]
        mov     bh, 0
        shl     bx, 1
        mov     [es:bx + lpts + 1], al
        mov     si, m_noretry
        or      al, al
        jz      .say
        mov     si, m_retry
.say:   call    puts
        jmp     done
.none:  mov     dx, m_illegal
        jmp     faildev
.status:
        call    lptstatus
        jmp     done

; The byte in AL to the printer [port]
print:  mov     dl, [port]
        mov     dh, 0
        mov     ah, 0
        int     0x17
        ret

; Is there LPT [port]? ZF if not; BX = 0 (LPT) or [port] * 2
lptport:
        mov     bl, [port]
        mov     bh, 0
        shl     bx, 1
        push    ds
        mov     ax, 0x40
        mov     ds, ax
        cmp     word [bx + 8], 0
        pop     ds
        ret

; The value of place AL as a retry letter: AL = 'B', 'E', 'R' or 0;
; [tryas] the letter typed, in small, or '-'
retry:  mov     bx, m_retries
        call    letter
        mov     ah, '-'
        jz      .none
        cmp     al, 'N'
        je      .none
        mov     ah, al
        or      ah, 0x20
        cmp     al, 'P'                 ; P is B
        jne     .ret
        mov     al, 'B'
.ret:   mov     [tryas], ah
        ret
.none:  mov     al, 0
        jmp     .ret

; Status for device LPTn:
lptstatus:
        call    header
        call    putdev
        mov     es, [resseg]
        mov     bl, [port]
        mov     bh, 0
        shl     bx, 1
        mov     cx, [es:bx + lpts]
        or      cl, cl
        jnz     .rerouted
        call    say
        db      ': not rerouted', 0
        jmp     short .retry
.rerouted:
        call    say
        db      ': rerouted to COM', 0
        mov     al, cl
        add     al, '0'
        call    putc
        mov     al, ':'
        call    putc
.retry: call    nl
        push    cx
        call    lptport
        pop     cx
        jz      .ret
        mov     al, ch
        call    tryline
        call    nl
        mov     si, m_nocp
        call    puts
.ret:   ret

; Retry=NONE, or the letter in AL
tryline:
        push    ax
        call    say
        db      'Retry=', 0
        pop     ax
        or      al, al
        jnz     .letter
        call    say
        db      'NONE', 13, 10, 0
        ret
.letter:
        call    putc
        jmp     nl

; Status for device X:, and as many "-" under it
header: call    say
        db      'Status for device ', 0
        call    putdev
        call    say
        db      ':', 13, 10, 0
        mov     si, dname
        mov     cx, 19
.len:   lodsb
        or      al, al
        jz      .dashes
        inc     cx
        jmp     .len
.dashes:
        mov     al, '-'
        call    putc
        loop    .dashes
        jmp     nl

; ---- the serial ports ------------------------------------------------------

; Is there COM BX (0-3)? ZF if not, else DX = its I/O port. Keeps BX.
comport:
        push    bx
        shl     bx, 1
        push    ds
        mov     ax, 0x40
        mov     ds, ax
        mov     dx, [bx]
        pop     ds
        pop     bx
        or      dx, dx
        ret

com:    mov     word [keys], keys_com
        mov     byte [nplaces], 5
        call    parse
        mov     bl, [port]
        mov     bh, 0
        call    comport
        jnz     .there
        mov     dx, m_illegal
        jmp     faildev
.there: mov     [io], dx
        cmp     byte [next], 0
        jne     .set
        cmp     byte [anykey], 0
        jne     .set
        call    comstatus               ; MODE COMn [/STATUS]
        jmp     done
.set:   mov     al, 0                   ; baud
        call    value
        jnz     .baud
        mov     si, m_baud
        jmp     fail
.baud:  call    findbaud
        jnc     .found
        mov     al, 0
        jmp     badplace
.found: mov     [divisor], ax
        mov     [baudname], si
        mov     al, 1
        mov     bx, m_parities
        call    letter
        jnz     .parity
        mov     al, 'E'
.parity:
        mov     [parity], al
        mov     al, 2
        call    choose
        dw      5, 6, 7, 8, 0
        jnz     .data
        mov     al, 7
.data:  mov     [data], al
        mov     al, 3                   ; stop bits: 1, 1.5 or 2
        call    value
        mov     al, '1'
        jz      .stop1                  ; 1 but 2 at 110 baud
        cmp     cx, 1
        jne     .stop15
        lodsb
        cmp     al, '1'
        je      .stop
        cmp     al, '2'
        je      .stop
.badstop:
        mov     al, 3
        jmp     badplace
.stop15:
        cmp     cx, 3
        jne     .badstop
        cmp     word [si], '1.'
        jne     .badstop
        cmp     byte [si + 2], '5'
        jne     .badstop
        mov     al, 'H'                 ; one and a half
        jmp     short .stop
.stop1: cmp     word [divisor], 1047
        jne     .stop
        mov     al, '2'
.stop:  mov     [stop], al
        mov     al, 4
        call    retry
        mov     [try], al
        ; the chip: line control, then the divisor
        mov     ah, [data]
        sub     ah, 5
        cmp     byte [stop], '1'
        je      .bits
        or      ah, 4
.bits:  mov     al, [parity]
        mov     si, m_parities          ; N O E M S: 00 08 18 28 38
        mov     bx, lcrbits
.pbit:  cmp     al, [si]
        je      .pset
        inc     si
        inc     bx
        jmp     .pbit
.pset:  or      ah, [bx]
        mov     dx, [io]
        add     dx, 3
        mov     al, ah
        or      al, 0x80
        pushf                           ; with DLAB set, no interrupt may
        cli                             ; reach the port
        out     dx, al
        sub     dx, 3
        mov     al, [divisor]
        out     dx, al
        inc     dx
        mov     al, [divisor + 1]
        out     dx, al
        add     dx, 2
        mov     al, ah
        out     dx, al
        popf
        mov     al, [try]
        or      al, al
        jz      .store
        push    ax
        call    resident
        pop     ax
.store: mov     es, [resseg]
        mov     bl, [port]
        mov     bh, 0
        mov     [es:bx + comtry], al
        call    putdev
        call    say
        db      ': ', 0
        mov     si, [baudname]
        call    puts
        mov     al, ','
        call    putc
        mov     al, [parity]
        or      al, 0x20
        call    putc
        mov     al, ','
        call    putc
        mov     al, [data]
        mov     ah, 0
        call    putdec
        mov     al, ','
        call    putc
        mov     al, [stop]
        call    putstop
        mov     al, ','
        call    putc
        mov     al, [tryas]
        call    putc
        jmp     done

; 1, 2, or "H": 1.5
putstop:
        cmp     al, 'H'
        jne     .one
        call    say
        db      '1.5', 0
        ret
.one:   jmp     putc

; The baud rate at SI, CX long: AX = the divisor, SI = its name; carry if
; there is none. All of it, else its first two digits.
findbaud:
        mov     dx, si
        mov     bx, bauds
.whole: cmp     word [bx], 0
        je      .two
        lea     di, [bx + 2]
        mov     si, dx
        push    cx
        repe    cmpsb
        pop     cx
        jne     .other
        cmp     byte [di], 0
        je      .found
.other: call    .skip
        jmp     .whole
.two:   cmp     cx, 2                   ; or its first two digits alone
        jne     .none
        mov     bx, bauds
        mov     si, dx
        mov     ax, [si]
.pair:  cmp     word [bx], 0
        je      .none
        cmp     ax, [bx + 2]
        je      .found
        call    .skip
        jmp     .pair
.found: mov     ax, [bx]
        lea     si, [bx + 2]
        clc
        ret
.none:  stc
        ret
.skip:  add     bx, 2                   ; BX to the next
.to0:   inc     bx
        cmp     byte [bx - 1], 0
        jne     .to0
        ret

; Status for device COMn: its settings (ours), Retry=
comstatus:
        call    header
        call    putdev
        call    say
        db      ': ', 0
        mov     dx, [io]
        add     dx, 3
        pushf
        cli
        in      al, dx
        mov     ah, al                  ; AH = line control
        or      al, 0x80
        out     dx, al
        sub     dx, 3
        in      al, dx
        mov     cl, al
        inc     dx
        in      al, dx
        mov     ch, al                  ; CX = the divisor
        add     dx, 2
        mov     al, ah
        out     dx, al
        popf
        push    ax
        mov     bx, bauds
.find:  cmp     word [bx], 0
        je      .count
        cmp     cx, [bx]
        je      .name
        call    findbaud.skip
        jmp     .find
.name:  lea     si, [bx + 2]
        call    puts
        jmp     short .parity
.count: mov     ax, 0xC200              ; 115200 / divisor
        mov     dx, 1
        cmp     cx, 2
        jb      .parity
        div     cx
        call    putdec
.parity:
        mov     al, ','
        call    putc
        pop     ax
        push    ax
        mov     al, 'n'
        test    ah, 8
        jz      .p
        mov     bl, ah
        mov     cl, 4
        shr     bl, cl
        and     bx, 3
        mov     al, [bx + m_parities + 1]   ; O E M S
        or      al, 0x20
.p:     call    putc
        mov     al, ','
        call    putc
        pop     ax
        push    ax
        mov     al, ah
        and     ax, 3
        add     al, 5
        call    putdec
        mov     al, ','
        call    putc
        pop     ax
        mov     al, '1'
        test    ah, 4
        jz      .stop
        mov     al, '2'
        test    ah, 3
        jnz     .stop
        mov     al, 'H'
.stop:  call    putstop
        call    nl
        mov     es, [resseg]
        mov     bl, [port]
        mov     bh, 0
        mov     al, [es:bx + comtry]
        jmp     tryline

; ---- the console -----------------------------------------------------------

con:    mov     word [keys], keys_con
        mov     byte [nplaces], 0
        call    parse
        mov     al, [next]
        or      al, [anykey]
        jnz     .set
        call    constatus
        jmp     done
.set:   mov     al, 0
        call    choose
        dw      40, 80, 0
        mov     [cols], ax
        mov     al, 1
        call    choose
        dw      25, 43, 50, 0
        mov     [lines], ax
        mov     al, 2                   ; rate 1-32
        call    value
        jz      .norate
        call    number
        jc      .badrate
        dec     ax
        cmp     ax, 31
        ja      .badrate
        mov     [rate], al
        or      byte [rd], 1
.norate:
        mov     al, 3                   ; delay 1-4
        call    value
        jz      .nodelay
        call    number
        jc      .baddelay
        dec     ax
        cmp     ax, 3
        ja      .baddelay
        mov     [delay], al
        or      byte [rd], 2
.nodelay:
        mov     al, [rd]                ; both or neither
        dec     ax
        cmp     al, 1
        ja      .lines
        mov     si, m_ratedelay
        jmp     fail
.badrate:
        mov     al, 2
        jmp     badplace
.baddelay:
        mov     al, 3
        jmp     badplace
.lines: mov     ax, [cols]
        or      ax, [lines]
        jz      .keys
        call    getscreen
        jc      noansi
        mov     ax, [cols]
        or      ax, ax
        jz      .rows
        mov     [packet + 14], ax
.rows:  mov     ax, [lines]
        or      ax, ax
        jz      .setit
        mov     [packet + 16], ax
.setit: call    setscreen
.keys:  cmp     byte [rd], 3
        jne     .ok
        mov     bl, 31
        sub     bl, [rate]
        mov     bh, [delay]
        mov     ax, 0x0305
        int     0x16
.ok:    jmp     done

noansi: mov     si, m_noansi
        jmp     fail

; Status for device CON:
constatus:
        call    header
        call    getscreen
        jc      .cp
        call    say
        db      'Columns=', 0
        mov     ax, [packet + 14]
        call    putdec
        call    say
        db      13, 10, 'Lines=', 0
        mov     ax, [packet + 16]
        call    putdec
        call    nl
.cp:    call    nl
        mov     si, m_nocp
        jmp     puts

; ANSI.SYS's view of the screen into "packet"; carry if it is not there
getscreen:
        mov     cx, 0x037F
ioctl:  push    cx
        mov     dx, m_con
        mov     ax, 0x3D00
        int     0x21
        pop     cx
        jc      .ret
        mov     bx, ax
        mov     dx, packet
        mov     word [packet + 2], 14
        mov     ax, 0x440C
        int     0x21
        pushf
        mov     ah, 0x3E
        int     0x21
        popf
.ret:   ret
setscreen:
        mov     byte [packet + 6], 1    ; text
        mov     cx, 0x035F
        call    ioctl
        jc      noansi
        ret

; ---- the screen --------------------------------------------------------------

screen: mov     word [keys], 0
        mov     byte [nplaces], 2
        call    parse
        call    adapters
        mov     al, [port]              ; the mode
        cmp     al, 7
        je      .mono
        test    byte [hasco], 1
        jz      .cannot
        cmp     al, 0x40                ; 40 or 80: black and white stays
        jb      .mode
        push    ds
        mov     bx, 0x40
        mov     ds, bx
        mov     bl, [0x49]
        pop     ds
        and     bl, 0xFD
        cmp     bl, 0                   ; modes 0 and 2
        mov     bl, 0
        je      .bw
        inc     bx
.bw:    cmp     al, 0x80
        mov     al, bl
        jne     .mode
        add     al, 2
        jmp     short .mode
.mono:  test    byte [hasmono], 1
        jnz     .mode
.cannot:
        mov     dx, m_cannot
        jmp     faildev
.mode:  mov     [newmode], al
        mov     al, 1                   ; T, or nothing
        mov     bx, m_t
        call    letter
        mov     [pattern], al
        mov     al, 0                   ; R, L, or the lines
        call    value
        jz      .set
        cmp     cx, 1
        jne     .lines
        lodsb
        call    upper
        mov     [shift], al
        cmp     al, 'R'
        je      .set
        cmp     al, 'L'
        je      .set
.lines: mov     al, 0
        call    choose
        dw      25, 43, 50, 0
        mov     [lines], ax
        mov     byte [shift], 0
        call    getscreen
        jc      noansi
.set:   push    ds
        mov     ax, 0x40
        mov     ds, ax
        and     byte [0x10], 0xCF       ; the adapter in the equipment
        mov     ah, 0x30                ; monochrome
        cmp     byte [cs:newmode], 7
        je      .equip
        mov     ah, 0x10                ; colour, 40 columns
        cmp     byte [cs:newmode], 2
        jb      .equip
        mov     ah, 0x20                ; 80
.equip: or      [0x10], ah
        pop     ds
        mov     al, [newmode]
        mov     ah, 0
        int     0x10
        mov     ax, [lines]
        or      ax, ax
        jz      .shift
        call    getscreen
        mov     ax, [lines]
        mov     [packet + 16], ax
        call    setscreen
.shift: mov     al, [shift]
        or      al, al
        jz      .done
        cmp     byte [cga], 1
        je      .move
        mov     si, m_noleft
        cmp     al, 'L'
        je      .no
        mov     si, m_noright
.no:    jmp     fail
.move:  mov     bl, 0x2D                ; where the sync starts: 40, 80 columns
        mov     bh, 1
        cmp     byte [newmode], 2
        jb      .again
        mov     bl, 0x5A
        mov     bh, 2
.again: cmp     byte [shift], 'L'
        je      .left
        sub     bl, bh                  ; earlier: the picture goes right
        sub     bl, bh
.left:  add     bl, bh
        mov     dx, 0x3D4
        mov     al, 2
        out     dx, al
        inc     dx
        mov     al, bl
        out     dx, al
        cmp     byte [pattern], 'T'
        jne     .done
        mov     cx, 8                   ; 0123456789 across the screen
        cmp     byte [newmode], 2
        jae     .ruler
        mov     cl, 4
.ruler: push    cx
        mov     si, m_ruler
        call    puts
        pop     cx
        loop    .ruler
        mov     si, m_seeleft
        cmp     byte [shift], 'L'
        jne     .ask
        mov     si, m_seeright
.ask:   call    puts
        mov     ah, 1
        int     0x21
        call    upper
        push    ax
        call    nl
        pop     ax
        cmp     al, 'Y'
        je      .done
        cmp     al, 'N'
        jne     .ask
        jmp     .again
.done:  jmp     done

; Which adapters there are: hasco, hasmono, cga (shifts)
adapters:
        mov     ax, 0x1200
        mov     bl, 0x10
        int     0x10
        cmp     bl, 0x10
        je      .old
        mov     bl, bh                  ; EGA, VGA: the one (BH = 1:
        mov     bh, 0                   ; monochrome)
        mov     byte [bx + hasco], 1
        xor     bx, bx
        mov     ah, 0x1B                ; a VGA with "all modes on all
        mov     di, vgainfo             ; displays" and no second adapter:
        int     0x10                    ; both (MODE MONO, too)
        cmp     al, 0x1B
        jne     .ret
        cmp     byte [vgainfo + 0x26], 0
        jne     .ret
        mov     al, [vgainfo + 0x2D]
        and     al, 1
        or      [hasco], al
        or      [hasmono], al
        ret
.old:   mov     dx, 0x3D4
        call    .probe
        mov     [hasco], al
        mov     [cga], al
        mov     dx, 0x3B4
        call    .probe
        mov     [hasmono], al
        ret
; A 6845 at DX? AL = 1 if its cursor register keeps what was written
.probe: mov     al, 0x0F
        out     dx, al
        inc     dx
        in      al, dx
        mov     ah, al
        mov     al, 0x5A
        out     dx, al
        jmp     short $ + 2
        in      al, dx
        xchg    al, ah
        out     dx, al
        cmp     ah, 0x5A
        mov     al, 0
        jne     .ret
        inc     ax
.ret:   ret

; ---- MODE [/STATUS]: all of them ------------------------------------------

statall:
        mov     byte [port], 0          ; LPT1-3
.lpt:   mov     al, [port]
        add     al, '1'
        mov     word [dname], 'LP'
        mov     byte [dname + 2], 'T'
        mov     [dname + 3], al
        call    lptstatus
        call    nl
        inc     byte [port]
        cmp     byte [port], 3
        jb      .lpt
        mov     word [dname], 'CO'
        mov     word [dname + 2], 'N'
        call    constatus
        call    nl
        mov     byte [port], 0
.com:   mov     bl, [port]
        mov     bh, 0
        call    comport
        jz      .next
        mov     [io], dx
        mov     al, bl
        add     al, '1'
        mov     word [dname], 'CO'
        mov     byte [dname + 2], 'M'
        mov     [dname + 3], al
        call    comstatus
        call    nl
.next:  inc     byte [port]
        cmp     byte [port], 4
        jb      .com
        jmp     done

; ---- the end ---------------------------------------------------------------

done:   cmp     byte [mine], 2
        je      stay
        mov     ax, 0x4C00
        int     0x21

; The resident part to PSP:60h, the vectors to it, and stay
stay:   push    cs
        pop     es
        mov     si, IMAGE
        mov     di, 0x60
        mov     cx, RESEND - lpts
        rep     movsb
        mov     ax, 0x352F
        mov     di, old2f
        mov     dx, new2f
        call    .hook
        mov     ax, 0x3514
        mov     di, old14
        mov     dx, new14
        call    .hook
        mov     ax, 0x3517
        mov     di, old17
        mov     dx, new17
        call    .hook
        mov     es, [0x2C]
        mov     ah, 0x49
        int     0x21
        mov     dx, (RESEND - lpts + 0x60 + 15) >> 4
        mov     ax, 0x3100
        int     0x21
.hook:  int     0x21                    ; AL = the vector
        mov     [di], bx
        mov     [di + 2], es
        mov     ah, 0x25
        int     0x21
        ret

help:   mov     si, m_help
        call    puts
        mov     ax, 0x4C00
        int     0x21

; ---- texts -----------------------------------------------------------------

m_status:       db      'STATUS', 0
m_retries:      db      'NEBRP', 0
m_parities:     db      'NOEMS', 0
lcrbits:        db      0x00, 0x08, 0x18, 0x28, 0x38
m_t:            db      'T', 0
m_con:          db      'CON', 0
m_ruler:        db      '0123456789', 0
m_nl:           db      13, 10, 0
m_dash:         db      ' - ', 0
m_badparm:      db      'Invalid parameter', 0
m_badswitch:    db      'Invalid switch', 0
m_illegal:      db      'Illegal device name', 0
m_cannot:       db      'Function not supported on this computer', 0
m_baud:         db      'Baud rate required', 0
m_ratedelay:    db      'Rate and delay must be specified together', 0
m_noansi:       db      'ANSI.SYS must be installed to perform requested function', 0
m_noright:      db      'Unable to shift screen right', 0
m_noleft:       db      'Unable to shift screen left', 0
m_nocp:         db      'Code page operation not supported on this device', 13, 10, 0
m_retry:        db      'Infinite retry on parallel printer time-out', 13, 10, 0
m_noretry:      db      'No retry on parallel printer time-out', 13, 10, 0
m_seeleft:      db      'Do you see the leftmost 0? (Y/N) ', 0
m_seeright:     db      'Do you see the rightmost 9? (Y/N) ', 0
m_help: db 'Sets up the ports, the screen and the keyboard.', 13, 10, 13, 10
        db 'MODE COMn[:] baud[,parity[,data[,stop[,retry]]]]', 13, 10
        db 'MODE COMn[:] BAUD=b [PARITY=p] [DATA=d] [STOP=s] [RETRY=r]', 13, 10
        db 'MODE LPTn[:] [cols][,lines][,retry]  or COLS=c LINES=l RETRY=r', 13, 10
        db 'MODE LPTn[:]=COMm[:]', 13, 10
        db 'MODE 40|80|BW40|BW80|CO40|CO80|MONO[,R|L|lines][,T]', 13, 10
        db 'MODE CON[:] [COLS=c] [LINES=l] [RATE=r DELAY=d]', 13, 10
        db 'MODE [device] [/STATUS]', 13, 10, 13, 10
        db '  baud 110 to 115200, parity N O E M S, data 5-8, stop 1 1.5 2', 13, 10
        db '  retry N none, B or P wait, E error, R ready', 13, 10, 0

        section .bss follows=tool nobits
bss_start:
resseg:         resw 1
mine:           resb 1                  ; 1: the resident part is still here,
                                        ; 2: and needed
status:         resb 1
kind:           resb 1
port:           resb 1                  ; (a word with kind)
devtok:         resw 1
rest:           resw 1
dname:          resb 10
wordend:        resw 1
char:           resb 2
keys:           resw 1
nplaces:        resb 1
next:           resb 1                  ; the next place without a key
anykey:         resb 1
place:          resb 5 * 8              ; token, its end, value, there
cols:           resw 1
lines:          resw 1
try:            resb 1
tryas:          resb 1
io:             resw 1
divisor:        resw 1
baudname:       resw 1
parity:         resb 1
data:           resb 1
stop:           resb 1
rate:           resb 1
rd:             resb 1                  ; 1 rate, 2 delay given
delay:          resb 1
newmode:        resb 1
pattern:        resb 1
shift:          resb 1
hasco:          resb 1
hasmono:        resb 1
vgainfo:        resb 64                 ; INT 10h AH=1Bh's
cga:            resb 1
packet:         resb 18
bss_end:
