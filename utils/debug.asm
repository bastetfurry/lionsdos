; SPDX-License-Identifier: GPL-3.0-only
; DEBUG: look at memory and programs, change them, run them step by step.
;
;   DEBUG [[drive:][path]filename [arguments]]
;
; As MS-DOS 5's: the commands A C D E F G H I L M N O P Q R S T U W and XA
; XD XM XS (no EMS here), the same output byte for byte, so scripts fed to
; it with < give the same results. U and A share one table of the 8086 and
; 8087 instructions (utils/debugtab.inc, written by tools/debugtab.py).
;
; The program to look at gets its own PSP after DEBUG: an empty one, or the
; one EXEC (AX=4B01h) made for an .EXE. Other files are read raw to CS:100.
; T traces with the trap flag (an INT is followed into its handler by hand),
; G and P stop at INT 3 bytes written into the program.
        cpu     8086
        org     0x100

STACK   equ     768

        section .text
start:  jmp     main

%include "debugtab.inc"

; ---- output: a line is gathered, then written to handle 1 ------------------

wc:     push    di                      ; AL
        mov     di, [wp]
        mov     [di], al
        inc     di
        mov     [wp], di
        pop     di
        ret

flush:  push    ax
        push    bx
        push    cx
        push    dx
        mov     dx, obuf
        mov     cx, [wp]
        sub     cx, dx
        jbe     .done
        mov     [wp], dx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
.done:  pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

crlf:   push    ax
        mov     al, 13
        call    wc
        mov     al, 10
        call    wc
        pop     ax
        cmp     word [wp], obuf
        jb      .ret                    ; not the line buffer
        cmp     word [wp], obuf + 256
        jae     .ret
        jmp     flush
.ret:   ret

wstr:   push    ax                      ; SI: ends with 0; SI after it
.next:  lodsb
        or      al, al
        jz      .end
        call    wc
        jmp     .next
.end:   pop     ax
        ret

say:    push    si                      ; the text after the CALL
        push    bp
        mov     bp, sp
        mov     si, [bp + 4]
        call    wstr
        mov     [bp + 4], si
        pop     bp
        pop     si
        ret

space:  push    ax
        mov     al, ' '
        call    wc
        pop     ax
        ret

spaces: or      cx, cx                  ; CX of them (none if <= 0)
        jle     .ret
.one:   call    space
        loop    .one
.ret:   ret

hex4:   xchg    al, ah                  ; AX
        call    hex2
        xchg    al, ah
hex2:   push    ax                      ; AL
        push    cx
        push    ax
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     ax
        call    .digit
        pop     cx
        pop     ax
        ret
.digit: and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   jmp     wc

addr:   push    ax                      ; BX:DX as SSSS:OOOO
        mov     ax, bx
        call    hex4
        mov     al, ':'
        call    wc
        mov     ax, dx
        call    hex4
        pop     ax
        ret

; the name number AL from the names table
name:   push    si
        push    ax
        push    cx
        mov     si, names
        xor     ah, ah
        mov     cx, ax
        jcxz    .out
.skip:  lodsb
        or      al, al
        jnz     .skip
        loop    .skip
.out:   call    wstr
        pop     cx
        pop     ax
        pop     si
        ret

; ---- errors ------------------------------------------------------------

; "^ Error" under SI in the line read last
error:  mov     cx, si
        sub     cx, lbuf + 2
        add     cx, [plen]
        call    spaces
        call    say
        db      '^ Error', 0
abort:  call    crlf
        mov     sp, [errsp]
        jmp     [errip]

; ---- reading a line ----------------------------------------------------

; Read a line into lbuf, upper case outside quotes; SI at its start.
; [plen]: how far in the cursor is (for "^ Error")
getline:
        call    flush
        mov     ax, 0x4400              ; from a file at its end: quit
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
        jmp     quit
.read:  mov     dx, lbuf
        mov     byte [lbuf], 127
        mov     ah, 0x0A
        int     0x21
        call    crlf
        mov     si, lbuf + 2
        xor     ah, ah                  ; the quote we are in, or 0
.up:    lodsb
        cmp     al, 13
        je      .done
        or      ah, ah
        jz      .out
        cmp     al, ah
        jne     .up
        xor     ah, ah
        jmp     .up
.out:   cmp     al, "'"
        je      .quote
        cmp     al, '"'
        je      .quote
        call    upper
        mov     [si - 1], al
        jmp     .up
.quote: mov     ah, al
        jmp     .up
.done:  mov     si, lbuf + 2
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 32
.ret:   ret

; skip blanks (and commas); AL = the next character
skipws: lodsb
        cmp     al, ' '
        je      skipws
        cmp     al, 9
        je      skipws
        cmp     al, ','
        je      skipws
        dec     si
        ret

; the end of the line must follow, else an error there
needeol:
        call    skipws
        cmp     al, 13
        jne     error
        ret

; ZF: at the end of the line
iseol:  call    skipws
        cmp     al, 13
        ret

; hex digit AL to its value; CF if none
digit:  sub     al, '0'
        jb      .no
        cmp     al, 9
        jbe     .yes
        sub     al, 7
        cmp     al, 10
        jb      .no
        cmp     al, 15
        ja      .no
.yes:   clc
        ret
.no:    stc
        ret

; a hex number to DX; an error if there is none or it is too big
hexw:   call    skipws
        call    hexraw
        jc      error
        ret
hexraw: xor     dx, dx                  ; CF: no number here
        mov     al, [si]
        call    digit
        jc      .ret
.more:  mov     al, [si]
        call    digit
        jc      .end
        test    dh, 0xF0
        jnz     .big
        push    cx
        mov     cl, 4
        shl     dx, cl
        pop     cx
        or      dl, al
        inc     si
        jmp     .more
.big:   jmp     error
.end:   clc
.ret:   ret

; a byte to DL
hexb:   call    skipws
        mov     al, [si]
        call    digit
        jc      error                   ; no number
        xor     dx, dx
        mov     cl, 4
.digit: mov     al, [si]
        call    digit
        jc      .end
        test    dl, 0xF0                ; the digit too many
        jnz     error
        shl     dl, cl
        or      dl, al
        inc     si
        jmp     .digit
.end:   ret

; [seg:]offset to BX:DX, BX the default segment on the way in
getaddr:
        call    skipws
        call    segname
        jc      .num
        mov     bx, [di]
        add     si, 3
        jmp     hexw
.num:   call    hexw
        cmp     byte [si], ':'
        jne     .ret
        inc     si
        mov     bx, dx
        jmp     hexw
.ret:   ret

; SI at "CS:" and the like: DI = its register, else CF
segname:
        mov     ax, [si]
        cmp     byte [si + 2], ':'
        jne     .no
        mov     di, r_cs
        cmp     ax, 'CS'
        je      .yes
        mov     di, r_ds
        cmp     ax, 'DS'
        je      .yes
        mov     di, r_es
        cmp     ax, 'ES'
        je      .yes
        mov     di, r_ss
        cmp     ax, 'SS'
        je      .yes
.no:    stc
        ret
.yes:   clc
        ret

; a range: BX default segment, CX default length. BX:DX the start,
; CX the length (0: 64 KB)
getrange:
        push    cx
        call    getaddr
        pop     cx
        call    skipws
        cmp     al, 'L'
        je      .len
        call    digit
        jnc     .end
        mov     ax, dx                  ; the default, up to the segment end
        add     ax, cx
        jnc     .ret
        jz      .ret
        mov     cx, dx
        neg     cx
.ret:   ret
.len:   inc     si
        push    dx
        call    hexw
        mov     cx, dx
        pop     dx
        jcxz    .ret
        mov     ax, dx
        add     ax, cx
        jnc     .ret
        jnz     error
        ret
.end:   push    dx
        call    hexw
        mov     cx, dx
        pop     dx
        cmp     cx, dx
        jb      error
        sub     cx, dx
        inc     cx
        ret

; a list of bytes and 'strings' to listbuf; CX its length
getlist:
        mov     di, listbuf
.next:  call    skipws
        cmp     al, 13
        je      .end
        cmp     al, "'"
        je      .str
        cmp     al, '"'
        je      .str
        call    hexb
        mov     al, dl
        stosb
        jmp     .chk
.str:   mov     ah, al
        inc     si
.char:  lodsb
        cmp     al, 13
        je      .bad
        cmp     al, ah
        jne     .put
        cmp     [si], ah                ; doubled: one of it
        jne     .next
        inc     si
.put:   stosb
        cmp     di, listbuf + 127
        jb      .char
        jmp     short .bad
.chk:   cmp     di, listbuf + 127
        jb      .next
.bad:   dec     si
        jmp     error
.end:   mov     cx, di
        sub     cx, listbuf
        jz      error
        ret

; ---- the disassembler --------------------------------------------------

fetch:  push    es                      ; AL from [u_seg]:[u_off]
        push    bx
        les     bx, [u_off]
        mov     al, [es:bx]
        inc     word [u_off]
        pop     bx
        pop     es
        ret

fetchw: call    fetch
        mov     ah, al
        call    fetch
        xchg    al, ah
        ret

; the ModR/M byte, fetched once
modrm:  cmp     byte [hasrm], 0
        jne     .have
        call    fetch
        mov     [rm], al
        inc     byte [hasrm]
.have:  mov     al, [rm]
        ret

regfield:
        call    modrm
        mov     cl, 3
        shr     al, cl
        and     al, 7
        ret

; register AL (0-7), word if AH
reg:    push    si
        push    ax
        mov     si, regs8
        or      ah, ah
        jz      .byte
        mov     si, regs16
.byte:  and     al, 7
        xor     ah, ah
        shl     ax, 1
        add     si, ax
        lodsb
        call    wc
        lodsb
        call    wc
        pop     ax
        pop     si
        ret

sreg:   push    si                      ; segment register AL
        push    ax
        and     al, 3
        mov     si, sregs
        xor     ah, ah
        shl     ax, 1
        add     si, ax
        lodsb
        call    wc
        lodsb
        call    wc
        pop     ax
        pop     si
        ret

; One instruction at [u_seg]:[u_off], u_off goes past it. The line goes out
; up to the padding after the operands, without CRLF.
disone: mov     bx, [u_seg]
        mov     dx, [u_off]
        call    addr
        call    space
        mov     [u_start], dx
        mov     [u_sseg], bx
        push    word [wp]
        mov     word [wp], opbuf
        xor     ax, ax
        mov     [hasrm], al
        mov     [memok], al
        mov     [blank], al
        mov     [isfpu], al
        mov     [isfar], al
        call    decode
        mov     ax, [wp]
        mov     [opend], ax
        pop     word [wp]
        cmp     byte [blank], 0
        jne     .ret
        les     bx, [u_start]           ; the bytes
        mov     cx, [u_off]
        sub     cx, bx
        push    cx
.hex:   mov     al, [es:bx]
        call    hex2
        inc     bx
        loop    .hex
        pop     cx
        shl     cx, 1
        neg     cx
        add     cx, 14
        call    spaces
        push    ds
        pop     es
        mov     cx, [opend]             ; the operands' length
        sub     cx, opbuf
        cmp     byte [isfpu], 0
        jne     .fpu
        mov     al, [mnem]
        call    name
        mov     al, 9
        call    wc
        jmp     short .ops
.fpu:   mov     al, 9                   ; the 8087's: TAB NAME [TAB OPS],
        call    wc                      ; the name counting in the 35
        mov     bx, [wp]
        mov     al, [mnem]
        call    name
        sub     bx, [wp]
        sub     cx, bx
        cmp     word [opend], opbuf
        je      .pad
        inc     cx
        mov     al, 9
        call    wc
.ops:   mov     si, opbuf
        mov     bx, [opend]
        mov     byte [bx], 0
        call    wstr
.pad:   neg     cx
        add     cx, 35
        call    spaces
.ret:   push    ds
        pop     es
        ret

decode: call    fetch
        mov     [opc], al
        mov     bl, al
        xor     bh, bh
        shl     bx, 1
        mov     ax, [optab + bx]
        cmp     al, G_FPU
        jne     .notfpu
        jmp     fpu
.notfpu:
        mov     bl, ah                  ; the operand kinds
        xor     bh, bh
        shl     bx, 1
        mov     dx, [forms + bx]
        cmp     al, G_G1
        jb      .named
        sub     al, G_G1                ; a group: the name by reg
        push    ax
        push    dx
        call    regfield
        pop     dx
        pop     bx
        mov     ah, bl
        mov     cl, 3
        shl     bl, cl
        add     bl, al
        xor     bh, bh
        mov     cl, [groups + bx]
        cmp     ah, 2                   ; G3: only TEST has an immediate
        jne     .g4
        or      al, al
        jz      .gname
        mov     dh, K_none
.g4:    cmp     ah, 3                   ; G4: INC/DEC with PTR, FAR forms
        jne     .gname
        cmp     al, 2
        jae     .farq
        add     dl, 2
        jmp     short .gname
.farq:  cmp     al, 3
        je      .far
        cmp     al, 5
        jne     .gname
.far:   mov     byte [isfar], 1
.gname: mov     al, cl
.named: mov     [mnem], al
        cmp     al, M_DB                ; no instruction: the byte
        jne     .ops
        mov     al, [opc]
        jmp     hex2
.ops:   push    dx
        mov     al, dl
        call    operand
        pop     dx
        cmp     dh, K_none
        je      .done
        mov     al, ','
        call    wc
        mov     al, dh
        call    operand
.done:  mov     ax, [wp]
        mov     [opend], ax
        ret

operand:
        mov     bl, al
        xor     bh, bh
        shl     bx, 1
        jmp     [kinds + bx]

kinds:  dw      .none, .Eb, .Ew, .EbP, .EwP, .Gb, .Gw, .Sw, .Ib, .Iw, .Is
        dw      .AL, .AX, .CL, .DX, .ONE, .THREE, .Rb, .Rw, .SR, .Jb, .Jw
        dw      .Ap, .Ob, .Ow

.none:  ret
.Eb:    xor     ah, ah
        jmp     ea
.Ew:    mov     ah, 1
        jmp     ea
.EbP:   mov     ah, 0x80
        jmp     ea
.EwP:   mov     ah, 0x81
        jmp     ea
.Gb:    call    regfield
        xor     ah, ah
        jmp     reg
.Gw:    call    regfield
        mov     ah, 1
        jmp     reg
.Sw:    call    regfield
        jmp     sreg
.Ib:    call    fetch
        cmp     al, 0x0A                ; AAM and AAD with 10 show nothing
        jne     .ib
        cmp     byte [mnem], M_AAM
        je      .ret
        cmp     byte [mnem], M_AAD
        je      .ret
.ib:    jmp     hex2
.Iw:    call    fetchw
        jmp     hex4
.Is:    call    fetch
        jmp     signed
.AL:    mov     ax, 'AL'
        jmp     short .two
.AX:    mov     ax, 'AX'
        jmp     short .two
.CL:    mov     ax, 'CL'
        jmp     short .two
.DX:    mov     ax, 'DX'
.two:   call    wc
        mov     al, ah
        jmp     wc
.ONE:   mov     al, '1'
        jmp     wc
.THREE: mov     al, '3'
        jmp     wc
.Rb:    mov     al, [opc]
        xor     ah, ah
        jmp     reg
.Rw:    mov     al, [opc]
        mov     ah, 1
        jmp     reg
.SR:    mov     al, [opc]
        mov     cl, 3
        shr     al, cl
        jmp     sreg
.Jb:    call    fetch
        cbw
        jmp     short .jump
.Jw:    call    fetchw
.jump:  add     ax, [u_off]
        jmp     hex4
.Ap:    call    fetchw
        push    ax
        call    fetchw
        call    hex4
        mov     al, ':'
        call    wc
        pop     ax
        jmp     hex4
.Ob:    xor     cl, cl
        jmp     short .O
.Ow:    mov     cl, 1
.O:     mov     [memw], cl
        call    fetchw
        mov     [memoff], ax
        mov     byte [memseg], 3
        mov     byte [memok], 1
        push    ax
        mov     al, '['
        call    wc
        pop     ax
        call    hex4
        mov     al, ']'
        jmp     wc
.ret:   ret

; AL as +XX or -XX
signed: push    ax
        or      al, al
        mov     al, '+'
        jns     .plus
        mov     al, '-'
.plus:  call    wc
        pop     ax
        or      al, al
        jns     .hex
        neg     al
.hex:   jmp     hex2

; the r/m operand: AH bit 0 word, bit 7 with BYTE/WORD PTR
ea:     push    ax
        call    modrm
        cmp     al, 0xC0
        pop     ax
        jb      .mem
        push    ax
        and     ah, 1
        mov     al, [rm]
        call    reg
        pop     ax
        ret
.mem:   mov     [memw], ah
        and     byte [memw], 1
        test    ah, 0x80
        jz      .far
        test    ah, 1
        mov     si, sbyte
        jz      .ptr
        mov     si, sword
.ptr:   call    wstr
.far:   cmp     byte [isfar], 0
        je      mem
        call    say
        db      'FAR ', 0

; the memory operand of [rm] as [BX+SI+12]; its address for R
mem:    mov     byte [memok], 1
        mov     al, '['
        call    wc
        mov     al, [rm]
        mov     ah, al
        and     al, 0xC7
        cmp     al, 6
        jne     .based
        call    fetchw                  ; [1234]
        mov     [memoff], ax
        mov     byte [memseg], 3
        call    hex4
        jmp     short .end
.based: and     ah, 7
        mov     al, ah
        xor     ah, ah
        mov     bx, ax
        mov     dl, 3                   ; DS, or SS with BP
        cmp     bl, 2
        je      .ss
        cmp     bl, 3
        je      .ss
        cmp     bl, 6
        jne     .seg
.ss:    mov     dl, 2
.seg:   mov     [memseg], dl
        shl     bx, 1
        mov     si, [bases + bx]
        call    wstr
        mov     bx, [eaw1 + bx]         ; the registers' sum
        mov     ax, [bx]
        mov     bl, [rm]
        and     bx, 7
        shl     bx, 1
        mov     bx, [eaw2 + bx]
        add     ax, [bx]
        mov     [memoff], ax
        mov     al, [rm]
        cmp     al, 0x40
        jb      .end
        cmp     al, 0x80
        jae     .d16
        call    fetch
        push    ax
        call    signed
        pop     ax
        cbw
        jmp     short .add
.d16:   mov     al, '+'
        call    wc
        call    fetchw
        call    hex4
.add:   add     [memoff], ax
.end:   mov     al, ']'
        jmp     wc

; the 8087's
fpu:    call    modrm
        mov     dl, al
        mov     al, [opc]
        and     al, 7
        mov     cl, 3
        shl     al, cl
        mov     dh, al                  ; (opcode & 7) * 8
        mov     al, dl
        shr     al, cl
        and     al, 7
        add     dh, al                  ; + reg: the ESC number
        mov     bl, dh
        xor     bh, bh
        shl     bx, 1
        cmp     dl, 0xC0
        jae     .regs
        mov     ax, [fmem + bx]
        cmp     al, M_ESC
        je      .escmem
        mov     [mnem], al
        inc     byte [isfpu]
        mov     byte [memw], 1
        mov     bl, ah
        xor     bh, bh
        shl     bx, 1
        mov     si, [sizes + bx]
        call    wstr
        call    mem
        jmp     .done
.escmem:
        call    .esc
        mov     byte [memw], 1
        call    mem
        mov     al, [opc]               ; MS-DOS's shows it twice
        and     al, 3
        cmp     al, 3
        jne     .again
        call    say
        db      'TBYTE PTR ', 0
.again: call    mem
        jmp     .done
.esc:   mov     byte [mnem], M_ESC
        mov     al, dh
        call    hex2
        mov     al, ','
        jmp     wc
.regs:  mov     ax, [freg + bx]
        mov     [mnem], al
        mov     bl, ah
        xor     bh, bh
        shl     bx, 1
        mov     cl, dl
        and     cl, 7                   ; i of ST(i)
        jmp     [.forms + bx]
.forms: dw      .st, .ist, .i, .escreg, .rmf, .fnop, .fdb, .fde
.st:    call    .isfpu
        call    say
        db      'ST,', 0
        jmp     short .i
.ist:   call    .i
        call    say
        db      ',ST', 0
        jmp     short .done
.i:     call    .isfpu
        call    say
        db      'ST(', 0
        mov     al, cl
        add     al, '0'
        call    wc
        mov     al, ')'
        call    wc
        jmp     short .done
.escreg:
        call    .esc
        mov     al, cl
        mov     ah, [opc]
        and     ah, 1
        call    reg
        jmp     short .done
.rmf:   mov     bl, dh
        and     bx, 3
        shl     bl, 1
        shl     bl, 1
        shl     bl, 1
        add     bl, cl
        mov     al, [frm + bx]
        cmp     al, 0xFF
        jne     .bare
        inc     byte [blank]
        jmp     short .done
.fnop:  or      cl, cl
        jnz     .escreg
        mov     al, M_FNOP
        jmp     short .bare
.fdb:   cmp     cl, 4
        jae     .escreg
        mov     bl, cl
        xor     bh, bh
        mov     al, [fdb + bx]
        jmp     short .bare
.fde:   cmp     cl, 1
        jne     .escreg
        mov     byte [mnem], M_FCOMPP
        jmp     short .i
.bare:  mov     [mnem], al
.isfpu: mov     byte [isfpu], 1
        ret
.done:  mov     ax, [wp]
        mov     [opend], ax
        ret

; ---- registers ---------------------------------------------------------

; R: the registers, the flags and the instruction at CS:IP
showregs:
        mov     si, regnames
        mov     bx, regsave
        mov     cx, 8
.one:   call    .reg
        loop    .one
        call    crlf
        mov     cx, 5
.two:   call    .reg
        loop    .two
        call    space
        call    flags
        call    crlf
        mov     ax, [r_cs]
        mov     [u_seg], ax
        mov     ax, [r_ip]
        mov     [u_off], ax
        push    word [u_off]
        mov     byte [ovr], 0xFF
.ins:   call    disone
        mov     al, [opc]               ; a prefix: its instruction too
        mov     ah, al
        and     ah, 0xE7
        cmp     ah, 0x26
        jne     .rep
        mov     cl, 3
        shr     al, cl
        and     al, 3
        mov     [ovr], al
        jmp     short .next
.rep:   cmp     al, 0xF0
        je      .next
        cmp     al, 0xF2
        je      .next
        cmp     al, 0xF3
        jne     .last
.next:  call    crlf
        jmp     .ins
.last:  cmp     byte [memok], 0
        je      .end
        cmp     byte [blank], 0
        jne     .end
        mov     al, [memseg]
        cmp     byte [ovr], 0xFF
        je      .seg
        mov     al, [ovr]
.seg:   call    sreg
        xor     ah, ah
        mov     bx, ax
        mov     al, ':'
        call    wc
        shl     bx, 1
        mov     bx, [segvars + bx]
        mov     es, [bx]
        mov     bx, [memoff]
        mov     ax, bx
        call    hex4
        mov     al, '='
        call    wc
        mov     al, [es:bx]
        cmp     byte [memw], 0
        je      .byte
        inc     bx
        mov     ah, [es:bx]
        call    hex4
        jmp     short .end
.byte:  call    hex2
.end:   push    ds
        pop     es
        pop     word [u_off]
        jmp     crlf
.reg:   lodsw
        call    wc
        xchg    al, ah
        call    wc
        mov     al, '='
        call    wc
        mov     ax, [bx]
        call    hex4
        inc     bx
        inc     bx
        call    space
        jmp     space

; the flags as NV UP EI PL NZ NA PO NC, each with a space after it
flags:  mov     si, flagtab
        mov     cx, 8
.one:   lodsb
        mov     dx, 1
        xchg    cl, al
        shl     dx, cl
        xchg    cl, al
        lodsw
        test    [r_fl], dx
        jnz     .set
        lodsw
        jmp     short .put
.set:   inc     si
        inc     si
.put:   call    wc
        xchg    al, ah
        call    wc
        call    space
        loop    .one
        ret

cmd_r:  call    iseol
        jne     .which
        jmp     showregs
.which: mov     ax, [si]
        mov     di, regnames
        mov     cx, 14
.find:  cmp     ax, [di]
        je      .found
        inc     di
        inc     di
        loop    .find
        cmp     al, 'F'                 ; the flags
        jne     .bad
        inc     si
        mov     al, ah
        call    isalnum
        jnc     .flags
        inc     si
.flags: call    needeol
        jmp     setflags
.bad:   call    say
        db      'br Error', 0
        jmp     abort
.found: add     si, 2
        call    needeol
        sub     di, regnames
        cmp     di, 26                  ; PC is IP
        jne     .reg
        mov     di, 24
.reg:   mov     ax, [regnames + di]
        call    wc
        xchg    al, ah
        call    wc
        call    space
        mov     ax, [regsave + di]
        call    hex4
        call    crlf
        mov     al, ':'
        call    wc
        mov     word [plen], 1
        push    di
        call    getline
        pop     di
        call    iseol
        je      .ret
        call    hexw
        push    dx
        call    needeol
        pop     dx
        mov     [regsave + di], dx
.ret:   ret

; R F: two letters each for the flags to change
setflags:
        call    flags
        call    space
        mov     al, '-'
        call    wc
        mov     word [plen], 26
        call    getline
        mov     dx, [r_fl]
        xor     bp, bp                  ; the flags given so far
.next:  call    skipws
        cmp     al, 13
        je      .done
        lodsw
        push    si
        mov     si, flagtab
        mov     cx, 8
.find:  push    cx
        mov     cl, [si]
        mov     di, 1
        shl     di, cl
        pop     cx
        cmp     ax, [si + 1]
        je      .seton
        cmp     ax, [si + 3]
        je      .setoff
        add     si, 5
        loop    .find
        pop     si
        mov     word [r_fl], 0x0AD3     ; (as MS-DOS's leaves them)
        call    say
        db      'bf Error', 0
        jmp     abort
.seton: or      dx, di
        jmp     short .given
.setoff:
        not     di
        and     dx, di
        not     di
.given: pop     si
        test    bp, di
        jnz     .twice
        or      bp, di
        jmp     .next
.twice: mov     word [r_fl], 0x0AC6
        call    say
        db      'df Error', 0
        jmp     abort
.done:  mov     [r_fl], dx
        ret

; ---- D E F S C M H I O --------------------------------------------------

cmd_d:  call    iseol
        mov     bx, [d_seg]
        mov     dx, [d_off]
        mov     cx, 0x80
        je      .go
        mov     bx, [r_ds]
        call    getrange
        call    needeol
.go:    mov     [d_seg], bx
        mov     es, bx
        dec     cx                      ; the bytes left after this one
.line:  push    dx
        and     dl, 0xF0
        call    addr
        pop     dx
        call    space
        call    space
        mov     bp, dx
        and     bp, 15                  ; the first slot
        mov     ax, 16
        sub     ax, bp
        dec     ax                      ; the slots after it on this line
        xor     di, di                  ; 1: the last line
        cmp     cx, ax
        ja      .full
        mov     ax, cx
        inc     di
.full:  sub     cx, ax
        dec     cx
        push    cx
        push    di
        mov     cx, ax
        inc     cx                      ; the slots shown
        mov     di, bp
        add     di, cx                  ; the slot after the last
        push    dx
        xor     bx, bx
.hex:   cmp     bx, bp
        jb      .gap
        cmp     bx, di
        jae     .gap
        push    bx
        mov     bx, dx
        mov     al, [es:bx]
        pop     bx
        inc     dx
        call    hex2
        mov     al, ' '
        cmp     bx, 7
        jne     .sep
        cmp     di, 8
        jbe     .sep
        mov     al, '-'
.sep:   call    wc
        jmp     short .hnext
.gap:   push    cx
        mov     cx, 3
        call    spaces
        pop     cx
.hnext: inc     bx
        cmp     bx, 16
        jb      .hex
        pop     dx
        call    space
        call    space
        xor     bx, bx
.asc:   cmp     bx, di
        jae     .aend
        mov     al, ' '
        cmp     bx, bp
        jb      .char
        push    bx
        mov     bx, dx
        mov     al, [es:bx]
        pop     bx
        inc     dx
        cmp     al, ' '
        jb      .dot
        cmp     al, '~'
        jbe     .char
.dot:   mov     al, '.'
.char:  call    wc
        inc     bx
        jmp     .asc
.aend:  call    crlf
        pop     di
        pop     cx
        mov     bx, es
        or      di, di
        jz      .line
        mov     [d_off], dx
        push    ds
        pop     es
        ret

; E address [list]
cmd_e:  mov     bx, [r_ds]
        call    getaddr
        call    iseol
        je      .ask
        push    bx
        push    dx
        call    getlist
        pop     di
        pop     es
        mov     si, listbuf
        rep     movsb
        push    ds
        pop     es
        ret
.ask:   mov     es, bx                  ; one byte after the other
        mov     di, dx
.line:  call    addr
        call    space
        call    space
.field: mov     al, [es:di]
        call    hex2
        mov     al, '.'
        call    wc
        call    flush
        xor     cx, cx                  ; digits typed
        xor     bl, bl                  ; their value
.key:   mov     ah, 8
        int     0x21
        cmp     al, 13
        je      .last
        cmp     al, ' '
        je      .next
        cmp     al, '-'
        je      .back
        cmp     al, 8
        je      .bs
        mov     ah, al                  ; (shown as typed)
        call    upper
        call    digit
        jc      .no
        cmp     cx, 2
        jae     .no
        push    cx
        mov     cl, 4
        shl     bl, cl
        pop     cx
        or      bl, al
        inc     cx
        mov     al, ah
        call    wc
        call    flush
        jmp     .key
.no:    mov     al, ah              ; shown, and taken back
        call    wc
        call    say
        db      8, ' ', 8, 0
        call    flush
        jmp     .key
.bs:    jcxz    .key
        dec     cx
        shr     bl, 1
        shr     bl, 1
        shr     bl, 1
        shr     bl, 1
        call    say
        db      8, ' ', 8, 0
        call    flush
        jmp     .key
.store: jcxz    .ret
        mov     [es:di], bl
.ret:   ret
.last:  call    .store
        push    ds
        pop     es
        call    wc
        jmp     crlf
.next:  call    .store
        inc     di
        neg     cx                      ; to the next field
        add     cx, 5
        call    spaces
        mov     dx, di
        test    dx, 7
        jnz     .field
        call    crlf
        mov     bx, es
        jmp     .line
.back:  call    .store
        dec     di
        call    wc                      ; ('-' shown)
        call    crlf
        mov     bx, es
        mov     dx, di
        jmp     .line

; F range list
cmd_f:  mov     bx, [r_ds]
        mov     cx, 0x80
        call    getrange
        push    bx
        push    dx
        push    cx
        call    getlist
        mov     bx, cx                  ; the list's length
        pop     cx
        pop     di
        pop     es
.fill:  mov     si, listbuf
        mov     dx, bx
.byte:  movsb
        dec     cx
        jz      .done
        dec     dx
        jnz     .byte
        jmp     .fill
.done:  push    ds
        pop     es
        ret

; S range list
cmd_s:  mov     bx, [r_ds]
        mov     cx, 0x80
        call    getrange
        push    bx
        push    dx
        push    cx
        call    getlist
        mov     ax, cx
        pop     cx
        pop     dx
        pop     bx
        mov     es, bx
        jcxz    .look                   ; (0: all 64 KB)
        cmp     cx, ax
        jb      .done
.look:  push    cx
        mov     si, listbuf
        mov     di, dx
        mov     cx, ax
        repe    cmpsb
        pop     cx
        jne     .no
        call    addr
        call    space
        call    crlf
.no:    inc     dx
        dec     cx
        jz      .done
        cmp     cx, ax
        jae     .look
.done:  push    ds
        pop     es
        ret

; C range address
cmd_c:  mov     bx, [r_ds]
        mov     cx, 0x80
        call    getrange
        push    bx
        push    dx
        push    cx
        call    getaddr
        call    needeol
        mov     di, dx
        mov     es, bx
        pop     cx
        pop     si
        pop     bx
.cmp:   push    ds
        mov     ds, bx
        mov     al, [si]
        pop     ds
        mov     ah, [es:di]
        cmp     al, ah
        je      .same
        mov     dx, si
        call    addr
        call    space
        call    space
        call    hex2
        call    space
        call    space
        mov     al, ah
        call    hex2
        call    space
        call    space
        push    bx
        mov     bx, es
        mov     dx, di
        call    addr
        pop     bx
        call    crlf
.same:  inc     si
        inc     di
        loop    .cmp
        push    ds
        pop     es
        ret

; M range address
cmd_m:  mov     bx, [r_ds]
        mov     cx, 0x80
        call    getrange
        push    bx
        push    dx
        push    cx
        mov     bx, [r_ds]
        call    getaddr
        call    needeol
        pop     cx
        mov     es, bx
        mov     di, dx
        pop     si
        pop     ax
        push    ds
        mov     ds, ax
        call    linear                  ; backwards when the target is higher
        push    dx
        push    ax
        mov     ax, es
        mov     bx, di
        call    linear.ax
        pop     bx
        pop     bp
        cmp     dx, bp
        jne     .order
        cmp     ax, bx
.order: jbe     .fwd
        add     si, cx
        dec     si
        add     di, cx
        dec     di
        std
.fwd:   jcxz    .all
        rep     movsb
        jmp     short .done
.all:   movsb                           ; 64 KB
        dec     cx
        rep     movsb
.done:  cld
        pop     ds
        push    ds
        pop     es
        ret

; DS:SI (or AX:BX) as a linear address in DX:AX
linear: mov     ax, ds
        mov     bx, si
.ax:    mov     dx, ax
        push    cx
        mov     cl, 4
        shl     ax, cl
        mov     cl, 12
        shr     dx, cl
        pop     cx
        add     ax, bx
        adc     dx, 0
        ret

; H a b: sum and difference
cmd_h:  call    hexw
        push    dx
        call    hexw
        push    dx
        call    needeol
        pop     dx
        pop     ax
        push    ax
        add     ax, dx
        call    hex4
        call    space
        call    space
        pop     ax
        sub     ax, dx
        call    hex4
        jmp     crlf

; I port, O port byte
cmd_i:  call    hexw
        push    dx
        call    needeol
        pop     dx
        in      al, dx
        call    hex2
        jmp     crlf

cmd_o:  call    hexw
        push    dx
        call    hexb
        push    dx
        call    needeol
        pop     ax
        pop     dx
        out     dx, al
        ret

; X: there is no EMS
cmd_x:  call    skipws
        cmp     al, 13
        je      .what
        mov     di, .subs
        mov     cx, 4
        repne   scasb
        jne     .bad
        call    say
        db      'EMS not installed', 0
        jmp     crlf
.bad:   jmp     error
.what:  call    say
        db      'Missing or invalid EMS parameter', 0
        jmp     crlf
.subs:  db      'ADMS'

cmd_help:
        mov     si, helptext
        jmp     short text

; the lines of text at SI, LF for CRLF
text:   lodsb
        or      al, al
        jz      .ret
        cmp     al, 10
        je      .nl
        call    wc
        jmp     text
.nl:    call    crlf
        jmp     text
.ret:   ret

; U [range]
cmd_u:  call    iseol
        mov     bx, [u_seg]
        mov     dx, [u_off]
        mov     cx, 0x20
        je      .go
        mov     bx, [r_cs]
        call    getrange
        call    needeol
.go:    mov     [u_seg], bx
        mov     [u_off], dx
        dec     cx                      ; the offset of the last start
        mov     bp, dx
        xor     di, di
.one:   push    cx
        push    bp
        push    di
        call    disone
        call    crlf
        pop     di
        pop     bp
        pop     cx
        mov     ax, [u_off]
        sub     ax, bp
        cmp     ax, di                  ; round the segment: enough
        jb      .ret
        mov     di, ax
        cmp     ax, cx
        jbe     .one
.ret:   ret

; ---- the program: N L W ------------------------------------------------

; N text: the name to load or write, the program's arguments
cmd_n:  call    setname
        mov     si, [cmdtail]
        jmp     setargs

; the first word at SI to fname
setname:
        mov     byte [named], 1
        call    skipws
        mov     di, fname
.copy:  lodsb
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        cmp     di, fname + 78
        jae     .copy
        stosb
        jmp     .copy
.end:   dec     si
        mov     byte [di], 0
        ret

; the text at SI as the program's command tail; its FCBs from it
setargs:
        mov     di, tail + 1
        xor     cx, cx
.copy:  lodsb
        cmp     al, 13
        je      .end
        cmp     cx, 126
        jae     .copy
        stosb
        inc     cx
        jmp     .copy
.end:   stosb
        mov     [tail], cl
        mov     di, fcb1
        mov     cx, 37 * 2
        xor     al, al
        rep     stosb
        mov     si, tail + 1
        mov     di, fcb1
        mov     ax, 0x2901
        int     0x21
        mov     bl, al
        mov     di, fcb2
        mov     ax, 0x2901
        int     0x21
        mov     ah, al                  ; AX: FF for a bad drive in each
        mov     al, bl
        sar     al, 1                   ; (1, a wildcard: 0)
        sar     ah, 1
        mov     [r_ax], ax
        ; and into the program's PSP
toPSP:  mov     es, [child]
        mov     si, tail
        mov     di, 0x80
        mov     cx, 128
        rep     movsb
        mov     si, fcb1
        mov     di, 0x5C
        mov     cx, 16
        rep     movsb
        mov     si, fcb2
        mov     cx, 16
        rep     movsb
        push    ds
        pop     es
        ret

; is fname an .EXE (ZF) / .HEX (ZF on the second check)?
extis:  mov     si, fname
.end:   lodsb
        or      al, al
        jnz     .end
        mov     ax, [si - 4]
        cmp     byte [si - 5], '.'
        ret

; L [address [drive sector count]]
cmd_l:  call    iseol
        je      .file
        mov     bx, [r_cs]
        call    getaddr
        call    iseol
        je      .at
        call    sectors
        mov     ax, [secs]
        mov     cx, [secs + 2]
        mov     dx, [secs + 4]
        push    ds
        lds     bx, [secs + 6]
        int     0x25
        pop     bx                      ; (the flags)
        pop     ds
        jc      .rerr
        ret
.rerr:  call    say
        db      'Disk error reading drive ', 0
        jmp     diskerr
.file:  mov     bx, [r_cs]
        mov     dx, 0x100
.at:    jmp     load

diskerr:
        mov     al, [secs]
        add     al, 'A'
        call    wc
        jmp     crlf

; the drive, sector and count after an L/W address BX:DX
sectors:
        mov     [secs + 6], dx
        mov     [secs + 8], bx
        call    hexb
        mov     [secs], dx
        call    hexw
        mov     [secs + 4], dx
        call    hexw
        mov     [secs + 2], dx
        jmp     needeol

; W [address [drive sector count]]
cmd_w:  call    iseol
        mov     bx, [r_cs]
        mov     dx, 0x100
        je      .file
        call    getaddr
        call    iseol
        je      .file
        call    sectors
        mov     ax, [secs]
        mov     cx, [secs + 2]
        mov     dx, [secs + 4]
        push    ds
        lds     bx, [secs + 6]
        int     0x26
        pop     bx
        pop     ds
        jc      .werr
        ret
.werr:  call    say
        db      'Disk error writing drive ', 0
        jmp     diskerr
.file:  push    bx
        push    dx
        cmp     byte [named], 0
        je      .noname
        call    extis
        jne     .ok
        cmp     ax, 'EX'
        jne     .hex
        cmp     byte [si - 2], 'E'
        je      .exe
.hex:   cmp     ax, 'HE'
        jne     .ok
        cmp     byte [si - 2], 'X'
        jne     .ok
.exe:   call    say
        db      'EXE and HEX files cannot be written', 0
        jmp     abort
.noname:
        call    say
        db      '(W)rite error, no destination defined', 0
        jmp     abort
.ok:    call    room
        jnc     .fits
        pop     dx
        pop     bx
.full:  call    say
        db      'Insufficient space on disk', 0
        jmp     crlf
.fits:  mov     dx, fname
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jc      .fail
        push    ax
        call    say
        db      'Writing ', 0
        mov     ax, [r_bx]
        and     al, 15
        call    hex2.digit
        mov     ax, [r_cx]
        call    hex4
        call    say
        db      ' bytes', 0
        call    crlf
        pop     bx
        pop     dx
        pop     ds
        push    cs
        pop     es
        mov     di, [es:r_bx]           ; DI:SI bytes to go
        mov     si, [es:r_cx]
.chunk: mov     cx, 0x8000
        or      di, di
        jnz     .write
        cmp     si, cx
        jae     .write
        mov     cx, si
        jcxz    .close
.write: mov     ah, 0x40
        int     0x21
        jc      .wfail
        cmp     ax, cx
        jne     .short
        sub     si, cx
        sbb     di, 0
        mov     ax, ds                  ; on by 32 KB
        add     ax, 0x800
        mov     ds, ax
        jmp     .chunk
.wfail: push    cs
        pop     ds
        mov     ah, 0x3E
        int     0x21
        jmp     short .fail2
.short: push    cs                      ; full after all
        pop     ds
        mov     ah, 0x3E
        int     0x21
        jmp     .full
.close: push    cs
        pop     ds
        mov     ah, 0x3E
        int     0x21
        ret
.fail:  pop     dx
        pop     bx
        call    say
        db      'File creation error', 0
        jmp     crlf
.fail2: call    say
        db      'Access denied', 0
        jmp     crlf

; Carry if fname's disk has less room than BX:CX bytes
room:   xor     dl, dl
        cmp     byte [fname + 1], ':'
        jne     .drive
        mov     dl, [fname]
        and     dl, 0xDF
        sub     dl, 'A' - 1
.drive: mov     ah, 0x36
        int     0x21
        cmp     ax, 0xFFFF              ; no such drive: creating says so
        je      .ret
        mul     cx                      ; bytes in a cluster
        push    dx
        mul     bx                      ; times the free ones: SI:CX
        xchg    ax, cx
        mov     si, dx
        pop     ax
        mul     bx
        add     si, ax
        cmp     si, [r_bx]
        jne     .ret
        cmp     cx, [r_cx]
.ret:   ret

; Load fname: an .EXE with EXEC, anything else to BX:DX. BX:CX its size.
load:   cmp     byte [fname], 0
        je      .ret
        call    isexe
        jne     .raw
        jmp     loadexe
.raw:   mov     [lseg], bx
        mov     [loff], dx
        jmp     loadraw
.ret:   ret

; ZF: fname is an .EXE
isexe:  call    extis
        jne     .ret
        cmp     ax, 'EX'
        jne     .ret
        cmp     byte [si - 2], 'E'
.ret:   ret

nofile: call    say
        db      'File not found', 0
        jmp     crlf

; read it to [lseg]:[loff], 32 KB at a time
loadraw:
        mov     dx, fname
        mov     ax, 0x3D00
        int     0x21
        jc      nofile
        mov     bx, ax
        mov     ax, 0x4202
        xor     cx, cx
        xor     dx, dx
        int     0x21
        mov     [r_bx], dx
        mov     [r_cx], ax
        mov     ax, 0x4200
        xor     cx, cx
        xor     dx, dx
        int     0x21
        push    ds
        mov     ds, [lseg]
        mov     dx, [cs:loff]
.chunk: mov     cx, 0x8000
        mov     ah, 0x3F
        int     0x21
        jc      .end
        or      ax, ax
        jz      .end
        mov     ax, ds
        add     ax, 0x800
        mov     ds, ax
        jmp     .chunk
.end:   pop     ds
        mov     ah, 0x3E
        int     0x21
        ret

; ---- the program's PSP and running it ----------------------------------

; a new, empty program: a PSP in all free memory
newchild:
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        mov     ah, 0x48
        int     0x21
        jc      .full
        mov     [cblk], ax
        mov     dx, ax
        mov     si, ax
        add     si, bx
        mov     ah, 0x55
        int     0x21
        mov     ah, 0x50                ; DEBUG is the current one again
        mov     bx, cs
        int     0x21
        mov     [child], dx
        call    childset
        mov     di, regsave             ; registers as MS-DOS's DEBUG has them
        xor     ax, ax
        mov     cx, 8
        rep     stosw
        mov     ax, [child]
        mov     cx, 4
        rep     stosw
        mov     word [r_sp], 0xFFEE
        mov     word [r_ip], 0x100
        mov     word [r_fl], 0x0202
.full:  ret

; the program ends to DEBUG, its DTA in its PSP
childset:
        mov     es, [child]
        mov     word [es:0x0A], ended
        mov     [es:0x0C], cs
        mov     [es:0x16], cs
        push    ds
        mov     ds, [child]
        mov     dx, 0x80
        mov     ah, 0x1A
        int     0x21
        pop     ds
        push    ds
        pop     es
        ret

; give up the program: its memory blocks and ours for it
dropchild:
        mov     es, [cblk]
        mov     ax, es
        or      ax, ax
        jz      .exec
        mov     ah, 0x49
        int     0x21
        mov     word [cblk], 0
.exec:  mov     ah, 0x52                ; the blocks EXEC gave it
        int     0x21
        mov     ax, [es:bx - 2]
.mcb:   mov     es, ax
        mov     dx, [child]
        cmp     [es:1], dx
        jne     .next
        push    es
        inc     ax
        mov     es, ax
        mov     ah, 0x49
        int     0x21
        pop     es
.next:  cmp     byte [es:0], 'Z'
        je      .done
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        jmp     .mcb
.done:  push    ds
        pop     es
        ret

loadexe:
        call    dropchild
        mov     word [epb], 0           ; the environment: ours
        mov     word [epb + 2], tail
        mov     [epb + 4], cs
        mov     word [epb + 6], fcb1
        mov     [epb + 8], cs
        mov     word [epb + 10], fcb2
        mov     [epb + 12], cs
        mov     dx, fname
        mov     bx, epb
        mov     ax, 0x4B01
        int     0x21
        jnc     .loaded
        call    nofile
        jmp     newchild
.loaded:
        mov     ah, 0x62
        int     0x21
        mov     [child], bx
        mov     ah, 0x50
        mov     bx, cs
        int     0x21
        call    childset
        les     di, [epb + 14]          ; SS:SP with AX on it
        mov     ax, [es:di]
        push    ds
        pop     es
        add     di, 2
        mov     [r_ax], ax
        mov     [r_sp], di
        mov     ax, [epb + 16]
        mov     [r_ss], ax
        mov     ax, [epb + 18]
        mov     [r_ip], ax
        mov     ax, [epb + 20]
        mov     [r_cs], ax
        mov     ax, [child]
        mov     [r_ds], ax
        mov     [r_es], ax
        xor     ax, ax
        mov     [r_bx], ax
        mov     [r_dx], ax
        mov     [r_bp], ax
        mov     [r_si], ax
        mov     [r_di], ax
        mov     word [r_fl], 0x0202
        mov     dx, fname               ; BX:CX: the size from the header
        mov     ax, 0x3D00
        int     0x21
        jc      .ret
        mov     bx, ax
        mov     dx, hdr
        mov     cx, 6
        mov     ah, 0x3F
        int     0x21
        mov     ah, 0x3E
        int     0x21
        mov     ax, [hdr + 4]           ; pages
        mov     dx, [hdr + 2]           ; bytes in the last
        or      dx, dx
        jz      .whole
        dec     ax
.whole: mov     cx, 512
        mul     cx
        add     ax, [hdr + 2]
        adc     dx, 0
        sub     ax, 512                 ; (as MS-DOS's: 512 less)
        sbb     dx, 0
        mov     [r_cx], ax
        mov     [r_bx], dx
.ret:   ret

; Run the program from the saved registers until it stops: [why] 1 trace,
; 3 INT 3, 0 it ended
run:    mov     [oursp], sp
        mov     byte [running], 1
        mov     ah, 0x50
        mov     bx, [child]
        int     0x21
        cli
        mov     ss, [r_ss]
        mov     sp, [r_sp]
        push    word [r_fl]
        push    word [r_cs]
        push    word [r_ip]
        push    word [r_ds]
        mov     es, [r_es]
        mov     ax, [r_ax]
        mov     bx, [r_bx]
        mov     cx, [r_cx]
        mov     dx, [r_dx]
        mov     bp, [r_bp]
        mov     si, [r_si]
        mov     di, [r_di]
        pop     ds
        iret

int1:   mov     byte [cs:why], 1
        jmp     short stop
int3:   mov     byte [cs:why], 3
stop:   mov     [cs:r_ax], ax
        mov     [cs:r_bx], bx
        mov     [cs:r_cx], cx
        mov     [cs:r_dx], dx
        mov     [cs:r_bp], bp
        mov     [cs:r_si], si
        mov     [cs:r_di], di
        mov     [cs:r_ds], ds
        mov     [cs:r_es], es
        pop     word [cs:r_ip]
        pop     word [cs:r_cs]
        pop     ax
        and     ah, 0xFE                ; no trap flag
        mov     [cs:r_fl], ax
        mov     [cs:r_ss], ss
        mov     [cs:r_sp], sp
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, [oursp]
        sti
        cld
        mov     byte [running], 0
        mov     ah, 0x50
        mov     bx, cs
        int     0x21
        cmp     byte [why], 3
        jne     .ret
        dec     word [r_ip]
.ret:   ret

; the program ended: back here through its INT 22h
ended:  cli
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, [oursp]
        sti
        cld
        mov     ah, 0x50
        mov     bx, cs
        int     0x21
        mov     byte [running], 0
        mov     byte [why], 0
        ret

; after the program ended: the message, and a new empty one
endmsg: call    crlf
        call    say
        db      'Program terminated normally', 0
        call    crlf
        call    dropchild
        call    newchild
        call    toPSP
        mov     si, before              ; the registers as before G
        mov     di, regsave
        mov     cx, 14
        rep     movsw
        stc
        ret

; load the named file as at the start
loadit: mov     bx, [r_cs]
        mov     dx, 0x100
        call    load
        cmp     byte [fname], 0
        je      .ret
        call    isexe
        je      .ret
        mov     word [r_sp], 0xFFFE     ; a 0 there for RET
        mov     es, [child]
        mov     word [es:0xFFFE], 0
        push    ds
        pop     es
.ret:   ret

; G [=address] [breakpoints]
cmd_g:  call    start_at
        xor     cx, cx
        mov     di, bps
.bp:    call    iseol
        je      .go
        cmp     cx, 10
        jae     error
        mov     bx, [r_cs]
        push    cx
        push    di
        call    getaddr
        pop     di
        pop     cx
        mov     [di], dx
        mov     [di + 2], bx
        add     di, 5
        inc     cx
        jmp     .bp
.go:    call    go
        jc      .ret
        call    crlf
        jmp     showregs
.ret:   ret

; =address: where to start
start_at:
        call    skipws
        cmp     al, '='
        jne     .ret
        inc     si
        mov     bx, [r_cs]
        call    getaddr
        mov     [r_cs], bx
        mov     [r_ip], dx
.ret:   push    si
        mov     si, regsave
        mov     di, before
        mov     cx, 14
        rep     movsw
        pop     si
        ret

; run with CX breakpoints at bps; CF if the program ended
go:     mov     [nbps], cx
        mov     si, bps
        jcxz    .run
.set:   les     di, [si]
        mov     al, 0xCC
        xchg    al, [es:di]
        mov     [si + 4], al
        add     si, 5
        loop    .set
.run:   push    ds
        pop     es
        call    run
        mov     cx, [nbps]
        jcxz    .done
        mov     si, cx                  ; back, the last first
        mov     ax, 5
        mul     si
        mov     si, ax
        add     si, bps
.clear: sub     si, 5
        les     di, [si]
        mov     al, [si + 4]
        mov     [es:di], al
        loop    .clear
        push    ds
        pop     es
.done:  cmp     byte [why], 0
        je      endmsg
        clc
        ret

; T [=address] [count], P [=address] [count]
cmd_t:  mov     word [stepper], trace
        jmp     short steps
cmd_p:  mov     word [stepper], proceed
steps:  call    start_at
        mov     cx, 1
        call    iseol
        je      .go
        push    si
        call    hexw
        pop     ax
        mov     cx, dx
        jcxz    .zero
        push    cx
        call    needeol
        pop     cx
.go:    push    cx
        call    [stepper]
        jc      .ended
        call    crlf
        call    showregs
        pop     cx
        loop    .go
        ret
.ended: pop     cx
        ret
.zero:  mov     si, ax
        call    skipws
        jmp     error

; one step; CF if the program ended
trace:  mov     es, [r_cs]
        mov     bx, [r_ip]
        mov     al, [es:bx]
        push    ds
        pop     es
        mov     ah, 3
        mov     cx, 1
        cmp     al, 0xCC
        je      .int
        cmp     al, 0xCE
        jne     .intn
        test    byte [r_fl + 1], 0x08   ; INTO with OF
        jz      .exec
        mov     ah, 4
        jmp     short .int
.intn:  cmp     al, 0xCD
        jne     .exec
        mov     es, [r_cs]
        mov     ah, [es:bx + 1]
        push    ds
        pop     es
        inc     cx
.int:   add     cx, [r_ip]              ; into the handler by hand
        mov     es, [r_ss]
        mov     di, [r_sp]
        sub     di, 6
        mov     [r_sp], di
        mov     [es:di], cx
        mov     dx, [r_cs]
        mov     [es:di + 2], dx
        mov     dx, [r_fl]
        mov     [es:di + 4], dx
        and     word [r_fl], ~0x0300
        mov     bl, ah
        xor     bh, bh
        shl     bx, 1
        shl     bx, 1
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:bx]
        mov     [r_ip], ax
        mov     ax, [es:bx + 2]
        mov     [r_cs], ax
        push    ds
        pop     es
        clc
        ret
.exec:  push    ax
        or      byte [r_fl + 1], 1      ; the trap flag
        xor     cx, cx
        call    go
        pop     ax
        jc      .ret
        cmp     al, 0x9C                ; PUSHF pushed the trap flag
        clc
        jne     .ret
        mov     es, [r_ss]
        mov     bx, [r_sp]
        and     byte [es:bx + 1], 0xFE
        push    ds
        pop     es
        clc
.ret:   ret

proceed:
        mov     ax, [r_cs]
        mov     [u_seg], ax
        mov     ax, [r_ip]
        mov     [u_off], ax
        xor     dx, dx                  ; DL: a REP
.pre:   call    fetch
        mov     ah, al
        and     ah, 0xE7
        cmp     ah, 0x26
        je      .pre
        cmp     al, 0xF0
        je      .pre
        cmp     al, 0xF2
        jb      .op
        cmp     al, 0xF3
        ja      .op
        inc     dl
        jmp     .pre
.op:    cmp     al, 0xE8                ; CALL
        je      .over
        cmp     al, 0x9A
        je      .over
        cmp     al, 0xCC                ; INT
        je      .over
        cmp     al, 0xCD
        je      .over
        cmp     al, 0xCE
        je      .over
        cmp     al, 0xE0                ; LOOP
        jb      .str
        cmp     al, 0xE2
        jbe     .over
.str:   or      dl, dl
        jz      .ff
        cmp     al, 0xA4
        jb      .ff
        cmp     al, 0xAF
        ja      .ff
        cmp     al, 0xA8
        jb      .over
        cmp     al, 0xAA
        jae     .over
.ff:    cmp     al, 0xFF                ; CALL [x]
        jne     trace
        call    fetch
        and     al, 0x38
        cmp     al, 0x10
        je      .ffover
        cmp     al, 0x18
        jne     trace
.ffover:
        dec     word [u_off]
.over:  dec     word [u_off]            ; how long it is: decode it
        push    word [wp]
        call    disone
        pop     word [wp]
        mov     ax, [u_off]
        mov     [bps], ax
        mov     ax, [u_seg]
        mov     [bps + 2], ax
        mov     cx, 1
        jmp     go

; ---- A: the assembler --------------------------------------------------

cmd_a:  call    iseol
        je      .go
        mov     bx, [r_cs]
        call    getaddr
        call    needeol
        mov     [a_seg], bx
        mov     [a_off], dx
.go:    mov     [errsp], sp
        mov     word [errip], .line
.line:  mov     bx, [a_seg]
        mov     dx, [a_off]
        call    addr
        call    space
        mov     word [plen], 10
        call    getline
        call    iseol
        je      .done
        call    assemble
        jmp     .line
.done:  mov     word [errip], cmdloop
        ret

; one line at SI to [a_seg]:[a_off]
assemble:
        mov     word [aout], abuf
.word:  call    word_
        mov     bx, prefixes            ; REP and LOCK first
.pref:  mov     ax, [bx]
        or      ax, ax
        jz      .alias
        cmp     ax, [tok]
        jne     .pnext
        mov     ax, [bx + 2]
        cmp     ax, [tok + 2]
        jne     .pnext
        mov     al, [bx + 4]
        cmp     al, [tok + 4]
        jne     .pnext
        call    iseol
        je      .alias                  ; alone it is the instruction
        mov     al, [bx + 5]
        mov     di, [aout]
        stosb
        mov     [aout], di
        jmp     .word
.pnext: add     bx, 6
        jmp     .pref
.alias: mov     bx, aliases
.anext: mov     di, tok
        mov     al, [bx]
        or      al, al
        jz      .look
.cmp:   mov     al, [bx]
        inc     bx
        cmp     al, [di]
        jne     .askip
        inc     di
        or      al, al
        jnz     .cmp
        mov     al, [bx]                ; the name it stands for
        jmp     short .id
.askip: dec     bx
.sk:    inc     bx
        cmp     byte [bx - 1], 0
        jne     .sk
        inc     bx
        jmp     .anext
.look:  cmp     word [tok], 'DB'
        jne     .dw
        cmp     byte [tok + 2], 0
        je      data
.dw:    cmp     word [tok], 'DW'
        jne     .find
        cmp     byte [tok + 2], 0
        je      data
.find:  mov     si, names               ; its number
        xor     dx, dx
.fname: mov     di, tok
.fcmp:  lodsb
        cmp     al, [di]
        jne     .fskip
        inc     di
        or      al, al
        jnz     .fcmp
        mov     al, dl
        jmp     short .id
.fskip: or      al, al
        jz      .fnext
.fs:    lodsb
        or      al, al
        jnz     .fs
.fnext: inc     dx
        cmp     dx, NNAMES
        jb      .fname
        mov     si, [tokat]
        jmp     error
.id:    mov     [aname], al
        mov     si, [tokend]
        call    operands
        mov     byte [best], 0xFF
        call    search
        cmp     byte [best], 0xFF
        jne     .store
        mov     al, [aname]             ; TEST and XCHG either way round
        cmp     al, M_TEST
        je      .swap
        cmp     al, M_XCHG
        jne     .fail
.swap:  mov     si, opd0
        mov     di, opd1
        mov     cx, OPD
.sw:    mov     al, [si]
        xchg    al, [di]
        mov     [si], al
        inc     si
        inc     di
        loop    .sw
        call    search
        cmp     byte [best], 0xFF
        jne     .store
.fail:  cmp     byte [opd0 + O_TYPE], 0
        je      .err
        mov     di, opd0                ; as MS-DOS's: NOP 5 is a NOP
        call    clearopd
        mov     di, opd1
        call    clearopd
        call    search
        cmp     byte [best], 0xFF
        je      .err
        call    .store
        mov     si, [tokend]
        call    skipws
        jmp     error
.err:   mov     si, [lineend]
        jmp     error
.store: mov     si, bestbuf
        mov     cl, [best]
        xor     ch, ch
        mov     di, [aout]
        rep     movsb
        mov     [aout], di
put:    mov     cx, [aout]              ; abuf to the program
        mov     si, abuf
        sub     cx, si
        les     di, [a_off]
        rep     movsb
        push    ds
        pop     es
        mov     [a_off], di
        ret

; DB and DW: numbers and strings
data:   mov     si, [tokend]
        mov     di, [aout]
.next:  call    skipws
        cmp     al, 13
        je      .end
        cmp     al, "'"
        je      .str
        cmp     al, '"'
        je      .str
        cmp     byte [tok + 1], 'W'
        je      .word
        call    hexb                    ; DB 1234: no byte
        mov     al, dl
        stosb
        jmp     short .chk
.word:  call    hexw
        mov     al, dl
        stosb
        mov     al, dh
        stosb
        jmp     short .chk
.str:   mov     ah, al
        inc     si
.char:  lodsb
        cmp     al, 13
        je      .bad
        cmp     al, ah
        jne     .put
        cmp     [si], ah
        jne     .chk
        inc     si
.put:   stosb
        cmp     di, abuf + 120
        jb      .char
        jmp     short .bad
.chk:   cmp     di, abuf + 120
        jb      .next
.bad:   dec     si
        jmp     error
.end:   mov     [aout], di
        jmp     put

; a word to tok (upper case, up to 7 letters), tokat and tokend
word_:  mov     di, tok
        mov     cx, 8
        xor     al, al
        rep     stosb
        call    skipws
        mov     [tokat], si
        mov     di, tok
        mov     cx, 7
.copy:  lodsb
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        stosb
        loop    .copy
        inc     si
.end:   dec     si
        mov     [tokend], si
        xor     al, al
        stosb
        ret

; the operands after the name: opd0, opd1 (and the end of the line)
operands:
        mov     di, opd0
        call    clearopd
        mov     di, opd1
        call    clearopd
        mov     di, opd0
        call    iseol
        je      .end
        call    opnd
        call    blanks
        cmp     al, 13
        je      .end
        cmp     al, ','
        jne     .bad
        inc     si
        mov     di, opd1
        call    opnd
        call    blanks
        cmp     al, 13
        je      .end
        cmp     al, ','                 ; (a third is not looked at)
        je      .end
.bad:   jmp     error
.end:   push    si
.eol:   lodsb
        cmp     al, 13
        jne     .eol
        dec     si
        mov     [lineend], si
        pop     si
        ret

; spaces and tabs only; AL the next character
blanks: lodsb
        cmp     al, ' '
        je      blanks
        cmp     al, 9
        je      blanks
        dec     si
        ret

clearopd:
        push    di
        mov     cx, OPD
        xor     al, al
        rep     stosb
        pop     di
        ret

; one operand at SI into the one at DI
O_TYPE  equ     0                       ; 1 reg8, 2 reg16, 3 sreg, 4 number,
O_REG   equ     1                       ; 5 memory, 6 far address, 7 ST(i)
O_VAL   equ     2                       ; number, displacement, offset
O_SIZE  equ     4                       ; 1 byte 2 word 3 dword 4 qword 5 tbyte
O_FAR   equ     5
O_RM    equ     6                       ; mod and r/m
O_DISP  equ     7                       ; bytes of displacement
O_SEG   equ     8
OPD     equ     10

T_R8    equ     1
T_R16   equ     2
T_SEG   equ     3
T_NUM   equ     4
T_MEM   equ     5
T_FAR   equ     6
T_ST    equ     7

opnd:   call    skipws
        mov     bx, sizewords           ; BYTE PTR and the like
.size:  mov     cl, [bx]
        or      cl, cl
        jz      .nosize
        xor     ch, ch
        push    di
        push    si
        mov     di, si
        lea     si, [bx + 1]
        repe    cmpsb
        pop     si
        jne     .snext
        mov     al, [di]                ; the whole word
        call    isalnum
        jc      .snext
        mov     si, di
        pop     di
        mov     cl, [bx]
        add     bx, cx
        mov     al, [bx + 1]
        or      al, al
        jz      .nosz
        mov     [di + O_SIZE], al
.nosz:  mov     al, [bx + 2]
        or      [di + O_FAR], al
        call    skipws
        jmp     .nosize
.snext: pop     di
        mov     cl, [bx]
        add     bx, cx
        add     bx, 3
        jmp     .size
.nosize:
        call    skipws
        cmp     al, '['
        je      .mem
        cmp     al, '-'
        je      .num
        call    regname
        jnc     .ret
        mov     al, [si]
        call    digit
        jc      .bad
.num:   call    number
        mov     [di + O_VAL], dx
        mov     byte [di + O_TYPE], T_NUM
        cmp     byte [si], ':'
        jne     .ret
        inc     si
        mov     [di + O_SEG], dx
        call    number
        mov     [di + O_VAL], dx
        mov     byte [di + O_TYPE], T_FAR
.ret:   ret
.bad:   jmp     error
.mem:   jmp     memop

; letters and digits: CF
isalnum:
        cmp     al, '0'
        jb      .no
        cmp     al, '9'
        jbe     .yes
        cmp     al, 'A'
        jb      .no
        cmp     al, 'Z'
        jbe     .yes
.no:    clc
        ret
.yes:   stc
        ret

; a hex number with an optional minus to DX
number: call    skipws
        cmp     al, '-'
        jne     .plain
        inc     si
        call    hexw
        neg     dx
        ret
.plain: jmp     hexw

; a register name at SI into DI's operand; CF if none
regname:
        mov     ax, [si]
        xchg    al, ah
        push    ax
        mov     al, [si + 2]
        call    isalnum
        pop     ax
        jc      .no
        cmp     ax, 'TS'                ; (swapped: ST)
        je      .st
        push    di
        mov     di, regs8
        mov     cx, 20
.find:  mov     bx, [di]
        xchg    bl, bh
        cmp     ax, bx
        je      .found
        inc     di
        inc     di
        loop    .find
        pop     di
.no:    stc
        ret
.found: mov     ax, 20
        sub     ax, cx                  ; 0-7 reg8, 8-15 reg16, 16-19 sreg
        pop     di
        mov     cl, 3
        mov     bl, al
        shr     bl, cl
        inc     bl
        mov     [di + O_TYPE], bl
        and     al, 7
        mov     [di + O_REG], al
        add     si, 2
        clc
        ret
.st:    add     si, 2
        mov     byte [di + O_TYPE], T_ST
        mov     byte [di + O_REG], 0
        call    blanks
        cmp     al, '('
        jne     .stok
        inc     si
        call    hexw
        cmp     dx, 7
        ja      .bad
        mov     [di + O_REG], dl
        call    skipws
        cmp     al, ')'
        jne     .bad
        inc     si
.stok:  clc
        ret
.bad:   jmp     error

; [BX+SI+12] and the like, also [BX][SI]
memop:  mov     byte [di + O_TYPE], T_MEM
        xor     bp, bp                  ; registers seen: 1 BX 2 BP 4 SI 8 DI
        xor     dx, dx                  ; the displacement
        mov     byte [di + O_DISP], 0
.open:  inc     si
        mov     cl, '+'
.term:  call    skipws
        push    dx
        push    cx
        mov     ax, [si]
        xchg    al, ah
        mov     bx, membases
        mov     cx, 4
.base:  cmp     ax, [bx]
        je      .isreg
        add     bx, 3
        loop    .base
        pop     cx
        pop     ax                      ; a number
        push    ax
        push    cx
        call    hexw
        mov     ax, dx
        pop     cx
        pop     dx
        cmp     cl, '-'
        jne     .add
        neg     ax
.add:   add     dx, ax
        mov     byte [di + O_DISP], 1
        jmp     short .after
.isreg: pop     cx
        pop     dx
        cmp     cl, '-'
        je      .bad
        mov     al, [bx + 2]
        xor     ah, ah
        test    bp, ax
        jnz     .bad
        or      bp, ax
        add     si, 2
.after: call    blanks
        mov     cl, al
        cmp     al, '+'
        je      .next
        cmp     al, '-'
        je      .next
        cmp     al, ']'
        jne     .bad
        inc     si
        call    blanks
        cmp     al, '['
        je      .open
        jmp     short .done
.next:  inc     si
        jmp     .term
.bad:   jmp     error
.done:  mov     [di + O_VAL], dx
        mov     ax, bp
        mov     bx, rmtab
        xlatb
        cmp     al, 0xFF
        je      .bad
        cmp     al, 6                   ; no registers: [1234]
        jne     .based
        mov     byte [di + O_DISP], 2
        mov     [di + O_RM], al
        ret
.based: mov     ah, 0                   ; mod by the displacement
        cmp     al, 0x46                ; ([BP] has one)
        je      .one
        cmp     byte [di + O_DISP], 0
        je      .mod
.one:   mov     ah, 0x40
        mov     byte [di + O_DISP], 1
        mov     cx, dx
        add     cx, 0x80
        cmp     cx, 0xFF
        jbe     .mod
        mov     ah, 0x80
        mov     byte [di + O_DISP], 2
.mod:   and     al, 7
        or      al, ah
        mov     [di + O_RM], al
        ret

; Every opcode with this name: the shortest that takes the operands to bestbuf
search: xor     cx, cx                  ; the opcode
.op:    mov     bx, cx
        shl     bx, 1
        mov     ax, [optab + bx]
        cmp     al, G_FPU
        je      .next
        cmp     al, G_G1
        jae     .group
        cmp     al, [aname]
        jne     .next
        mov     bl, cl
        sub     bl, 0xD4
        cmp     bl, 1
        jbe     .next                   ; AAM, AAD: special's
        mov     dx, 0xFF00              ; no reg field
        call    try
        jmp     short .next
.group: sub     al, G_G1
        mov     dl, al
        mov     bl, al
        shl     bl, 1
        shl     bl, 1
        shl     bl, 1
        xor     bh, bh
        xor     dh, dh
.reg:   mov     al, [groups + bx]
        cmp     al, [aname]
        jne     .rnext
        cmp     cl, 0xFE                ; FE takes INC and DEC only
        jne     .83
        cmp     dh, 2
        jae     .rnext
.83:    cmp     cl, 0x83                ; 83 not for OR, AND, XOR
        jne     .ok
        cmp     dh, 1
        je      .rnext
        cmp     dh, 4
        je      .rnext
        cmp     dh, 6
        je      .rnext
.ok:    push    bx
        push    dx
        mov     bx, cx
        shl     bx, 1
        mov     ax, [optab + bx]
        call    try
        pop     dx
        pop     bx
.rnext: inc     bx
        inc     dh
        cmp     dh, 8
        jb      .reg
.next:  inc     cx
        cmp     cx, 256
        jb      .op
        cmp     byte [best], 0xFF
        jne     .ret
        call    special
.ret:   ret

; opcode CL (its table entry in AX), DH the reg of a group (DL the group)
; or FFh: encode it if the operands fit
try:    push    cx
        mov     [topc], cl
        mov     [treg], dh
        mov     bl, ah
        xor     bh, bh
        shl     bx, 1
        mov     ax, [forms + bx]
        cmp     dh, 0xFF
        je      .kinds
        cmp     dl, 2                   ; as in decode
        jne     .g4
        or      dh, dh
        jz      .kinds
        mov     ah, K_none
.g4:    mov     byte [tfar], 0
        cmp     dl, 3
        jne     .kinds
        cmp     dh, 2
        jae     .farq
        add     al, 2
        jmp     short .kinds
.farq:  cmp     dh, 3
        je      .far
        cmp     dh, 5
        jne     .kinds
.far:   mov     byte [tfar], 1
.kinds: mov     [tk], ax
        cmp     dh, 0xFF
        je      .nofar
        cmp     dl, 3
        je      .fchk
.nofar: mov     byte [tfar], 0
.fchk:  mov     di, tbuf + 1            ; operands after the opcode and ModRM
        mov     byte [thasrm], 0
        mov     al, [tk]
        mov     si, opd0
        call    fits
        jc      .no
        mov     al, [tk + 1]
        mov     si, opd1
        call    fits
        jc      .no
        call    encode
        jc      .no
        cmp     al, [best]
        jae     .no
        mov     [best], al
        mov     si, tbuf
        mov     di, bestbuf
        mov     cl, al
        xor     ch, ch
        rep     movsb
.no:    pop     cx
        ret

; does operand SI fit kind AL? CF if not
fits:   mov     ah, [si + O_TYPE]
        mov     bl, al
        xor     bh, bh
        shl     bx, 1
        jmp     [.kinds + bx]
.kinds: dw      .none, .Eb, .Ew, .EbP, .EwP, .Gb, .Gw, .Sw, .Ib, .Iw, .Is
        dw      .AL, .AX, .CL, .DX, .ONE, .THREE, .Rb, .Rw, .SR, .Jb, .Jw
        dw      .Ap, .Ob, .Ow
.none:  or      ah, ah
        jnz     .no
.yes:   clc
        ret
.no:    stc
        ret
.Eb:    mov     al, 1
        jmp     short .E
.Ew:    mov     al, 2
.E:     cmp     ah, T_MEM
        je      .mem
        mov     bl, [topc]              ; LEA, LES, LDS: memory only
        cmp     bl, 0x8D
        je      .no
        and     bl, 0xFE
        cmp     bl, 0xC4
        je      .no
        cmp     ah, al                  ; T_R8 = 1, T_R16 = 2 as the sizes
        je      .yes
        stc
        ret
.mem:   mov     ah, [topc]              ; LES and LDS take no WORD PTR
        and     ah, 0xFE
        cmp     ah, 0xC4
        jne     .Esize
        cmp     byte [si + O_SIZE], 0
        jne     .no
.Esize:
        mov     ah, [si + O_FAR]
        cmp     ah, [tfar]
        jne     .no
        mov     ah, [si + O_SIZE]
        or      ah, ah
        jz      .yes
        cmp     ah, al
        je      .yes
        stc
        ret
.EbP:   mov     al, 1
        jmp     short .EP
.EwP:   mov     al, 2
.EP:    cmp     ah, al
        je      .yes
        cmp     ah, T_MEM
        jne     .no
        cmp     [si + O_SIZE], al
        jne     .no
        cmp     byte [si + O_FAR], 0
        jne     .no
        clc
        ret
.Gb:    cmp     ah, T_R8
        je      .yes
        stc
        ret
.Gw:    cmp     ah, T_R16
        je      .yes
        stc
        ret
.Sw:    cmp     ah, T_SEG
        je      .yes
        stc
        ret
.Ib:    cmp     ah, T_NUM
        jne     .no
        mov     ax, [si + O_VAL]
        cmp     ax, 0xFF
        jbe     .yes
        cmp     ax, 0xFF80
        jae     .yes
        stc
        ret
.Iw:    cmp     ah, T_NUM
        je      .yes
        stc
        ret
.Is:    cmp     ah, T_NUM
        jne     .no
        mov     ax, [si + O_VAL]
        add     ax, 0x80
        cmp     ax, 0xFF
        jbe     .yes
        stc
        ret
.AL:    mov     al, 0
        jmp     short .r8
.CL:    mov     al, 1
.r8:    cmp     ah, T_R8
        jne     .no
        cmp     [si + O_REG], al
        jne     .no
        clc
        ret
.AX:    mov     al, 0
        jmp     short .r16
.DX:    mov     al, 2
.r16:   cmp     ah, T_R16
        jne     .no
        cmp     [si + O_REG], al
        jne     .no
        clc
        ret
.ONE:   mov     al, 1
        jmp     short .n
.THREE: mov     al, 3
.n:     cmp     ah, T_NUM
        jne     .no
        cmp     [si + O_VAL], al
        jne     .no
        cmp     byte [si + O_VAL + 1], 0
        jne     .no
        clc
        ret
.Rb:    mov     al, [topc]
        and     al, 7
        jmp     short .r8
.Rw:    mov     al, [topc]
        and     al, 7
        jmp     short .r16
.SR:    cmp     ah, T_SEG
        jne     .no
        mov     al, [topc]
        mov     cl, 3
        shr     al, cl
        and     al, 3
        cmp     [si + O_REG], al
        jne     .no
        clc
        ret
.Jb:
.Jw:    cmp     ah, T_NUM
        je      .yes
        stc
        ret
.Ap:    cmp     ah, T_FAR
        je      .yes
        stc
        ret
.Ob:    mov     al, 1
        jmp     short .O
.Ow:    mov     al, 2
.O:     cmp     ah, T_MEM
        jne     .no
        cmp     byte [si + O_RM], 6
        jne     .no
        cmp     byte [si + O_FAR], 0
        jne     .no
        mov     ah, [si + O_SIZE]
        or      ah, ah
        jz      .yes
        cmp     ah, al
        je      .yes
        stc
        ret

; the operands fit: the bytes to tbuf, AL their count; CF if a jump is
; too far
encode: mov     di, tbuf
        mov     al, [topc]
        stosb
        xor     bp, bp                  ; ModRM: BP bit 8 needed
        mov     [rmop], bp
        xor     dh, dh
        mov     dl, [treg]
        cmp     dl, 0xFF
        je      .noreg
        mov     bp, 0x100
        mov     cl, 3
        shl     dl, cl
        or      bp, dx
        and     bp, 0x1FF
.noreg: mov     si, opd0                ; reg fields from G and S kinds,
        mov     al, [tk]                ; r/m from E kinds
        call    .rmpart
        mov     si, opd1
        mov     al, [tk + 1]
        call    .rmpart
        mov     bx, bp
        or      bh, bh
        jz      .imm
        mov     al, bl
        stosb
        mov     si, [rmop]              ; and its displacement
        or      si, si
        jz      .imm
        cmp     byte [si + O_TYPE], T_MEM
        jne     .imm
        mov     al, [si + O_DISP]
        mov     dx, [si + O_VAL]
        call    .bytes
.imm:   mov     si, opd0
        mov     al, [tk]
        call    .immpart
        jc      .ret
        mov     si, opd1
        mov     al, [tk + 1]
        call    .immpart
        jc      .ret
        mov     ax, di
        sub     ax, tbuf
        clc
.ret:   ret
.rmpart:
        cmp     al, K_Eb
        jb      .r1
        cmp     al, K_EwP
        ja      .r1
        mov     [rmop], si
        or      bp, 0x100
        xor     ah, ah
        mov     al, [si + O_REG]
        or      al, 0xC0
        cmp     byte [si + O_TYPE], T_MEM
        jne     .rm
        mov     al, [si + O_RM]
.rm:    or      bp, ax
        and     bp, 0x1FF
        ret
.r1:    cmp     al, K_Gb
        jb      .r2
        cmp     al, K_Sw
        ja      .r2
        or      bp, 0x100
        mov     al, [si + O_REG]
        mov     cl, 3
        shl     al, cl
        xor     ah, ah
        or      bp, ax
.r2:    ret
.bytes: or      al, al                  ; AL bytes of DX
        jz      .bret
        xchg    ax, dx
        stosb
        xchg    ax, dx
        dec     al
        jz      .bret
        mov     al, dh
        stosb
.bret:  ret
.immpart:
        mov     dx, [si + O_VAL]
        cmp     al, K_Ib
        je      .one
        cmp     al, K_Is
        je      .one
        cmp     al, K_Iw
        je      .two
        cmp     al, K_Ob
        je      .two
        cmp     al, K_Ow
        je      .two
        cmp     al, K_Ap
        je      .farp
        cmp     al, K_Jb
        je      .jb
        cmp     al, K_Jw
        je      .jw
        clc
        ret
.one:   mov     al, dl
        stosb
        clc
        ret
.two:   mov     ax, dx
        stosw
        clc
        ret
.farp:  mov     ax, dx
        stosw
        mov     ax, [si + O_SEG]
        stosw
        clc
        ret
.jb:    mov     ax, di
        sub     ax, tbuf - 1            ; the length with this byte
        add     ax, [aout]
        sub     ax, abuf                ; (after a prefix)
        add     ax, [a_off]
        sub     dx, ax
        mov     ax, dx
        add     ax, 0x80
        cmp     ax, 0xFF
        ja      .far2
        mov     al, dl
        stosb
        clc
        ret
.far2:  stc
        ret
.jw:    mov     ax, di
        sub     ax, tbuf - 2
        add     ax, [aout]
        sub     ax, abuf
        add     ax, [a_off]
        sub     dx, ax
        mov     ax, dx
        stosw
        clc
        ret

; what the table search cannot do: POP CS, AAM/AAD alone, the 8087
special:
        mov     al, [aname]
        cmp     al, M_POP
        jne     .aam
        cmp     byte [opd0 + O_TYPE], T_SEG
        jne     .ret
        cmp     byte [opd0 + O_REG], 1
        jne     .ret
        mov     byte [bestbuf], 0x0F
        mov     byte [best], 1
.ret:   ret
.aam:   mov     ah, 0xD4
        cmp     al, M_AAM
        je      .ten
        inc     ah
        cmp     al, M_AAD
        jne     .fpu
.ten:   cmp     byte [opd0 + O_TYPE], 0
        jne     .ret
        mov     al, 10
        xchg    al, ah
        mov     [bestbuf], ax
        mov     byte [best], 2
        ret
.fpu:   xor     bx, bx                  ; memory forms: name and size
        cmp     byte [opd0 + O_TYPE], T_MEM
        jne     .fregs
.fmem:  mov     ax, [fmem + bx]
        cmp     al, [aname]
        jne     .fmnext
        inc     ah                      ; S_ sizes are the operand's - 1
        cmp     ah, 1
        jne     .fsz
        dec     ah
.fsz:   cmp     ah, [opd0 + O_SIZE]
        jne     .fmnext
        cmp     byte [opd1 + O_TYPE], 0
        jne     .fmnext
        mov     ax, bx                  ; (op & 7) * 8 + reg
        shr     ax, 1
        mov     dl, al
        mov     cl, 3
        shr     al, cl
        or      al, 0xD8
        mov     di, bestbuf
        stosb
        and     dl, 7
        shl     dl, cl
        mov     al, [opd0 + O_RM]
        or      al, dl
        stosb
        mov     al, [opd0 + O_DISP]
        mov     dx, [opd0 + O_VAL]
        call    encode.bytes
        sub     di, bestbuf
        mov     ax, di
        mov     [best], al
        ret
.fmnext:
        add     bx, 2
        cmp     bx, 128
        jb      .fmem
        ret
.fregs: mov     ax, [freg + bx]         ; register forms
        cmp     ah, F_RM
        je      .frm
        cmp     ah, F_FNOP
        je      .ffnop
        cmp     ah, F_FDB
        je      .ffdb
        cmp     ah, F_FDE
        je      .ffde
        cmp     ah, F_ESC
        je      .frnext
        cmp     al, [aname]
        jne     .frnext
        cmp     ah, F_I
        je      .fi
        mov     si, opd0                ; ST,ST(i) or ST(i),ST
        mov     di, opd1
        cmp     ah, F_ST
        je      .fst
        xchg    si, di
.fst:   cmp     byte [si + O_TYPE], T_ST
        jne     .frnext
        cmp     byte [si + O_REG], 0
        jne     .frnext
        cmp     byte [di + O_TYPE], T_ST
        jne     .frnext
        mov     cl, [di + O_REG]
        jmp     short .femit
.fi:    cmp     byte [opd0 + O_TYPE], T_ST
        jne     .frnext
        cmp     byte [opd1 + O_TYPE], 0
        jne     .frnext
        mov     cl, [opd0 + O_REG]
.femit: mov     ax, bx                  ; D8+op, C0 + reg*8 + i
        shr     ax, 1
        mov     dl, al
        push    cx
        mov     cl, 3
        shr     al, cl
        or      al, 0xD8
        mov     [bestbuf], al
        and     dl, 7
        shl     dl, cl
        pop     cx
        or      dl, cl
        or      dl, 0xC0
        mov     [bestbuf + 1], dl
        mov     byte [best], 2
        ret
.frm:   mov     si, frm                 ; D9 E0-FF
        mov     cx, 32
.frmf:  lodsb
        cmp     al, [aname]
        je      .frmok
        loop    .frmf
        jmp     short .frnext
.frmok: xor     al, al                  ; E0h + 32, as a byte
        sub     al, cl
        mov     ah, 0xD9
        jmp     short .two
.ffnop: cmp     byte [aname], M_FNOP
        jne     .frnext
        mov     ax, 0xD9D0
        jmp     short .two
.ffdb:  mov     si, fdb
        mov     cx, 4
.fdbf:  lodsb
        cmp     al, [aname]
        je      .fdbok
        loop    .fdbf
        jmp     short .frnext
.fdbok: mov     al, 4 + 0xE0
        sub     al, cl
        mov     ah, 0xDB
        jmp     short .two
.ffde:  cmp     byte [aname], M_FCOMPP
        jne     .frnext
        mov     ax, 0xDED9
.two:   cmp     byte [opd0 + O_TYPE], 0 ; (none of these takes operands)
        jne     .frnext
        xchg    al, ah
        mov     [bestbuf], ax
        mov     byte [best], 2
        ret
.frnext:
        add     bx, 2
        cmp     bx, 128
        jae     .fret
        jmp     .fregs
.fret:  ret

; ---- the start, the command loop, the end ------------------------------

main:   cld
        mov     di, regsave             ; all variables start at 0
        mov     cx, stacktop
        sub     cx, di
        xor     al, al
        rep     stosb
        mov     word [wp], obuf
        mov     byte [tail + 1], 13
        mov     sp, stacktop
        mov     bx, memtop + 15         ; keep what DEBUG needs
        mov     cl, 4
        shr     bx, cl
        mov     ah, 0x4A
        int     0x21
        mov     si, 0x81                ; /?
        call    skipws
        cmp     word [si], '/?'
        jne     .vectors
        mov     si, usage
        call    text
        call    flush
        mov     ax, 0x4C00
        int     0x21
.vectors:
        push    si
        mov     ax, 0x3501
        int     0x21
        mov     [old1], bx
        mov     [old1 + 2], es
        mov     ax, 0x3503
        int     0x21
        mov     [old3], bx
        mov     [old3 + 2], es
        push    ds
        pop     es
        mov     dx, int1
        mov     ax, 0x2501
        int     0x21
        mov     dx, int3
        mov     ax, 0x2503
        int     0x21
        mov     dx, int23
        mov     ax, 0x2523
        int     0x21
        call    newchild
        pop     si
        mov     di, si                  ; upper case, our own tail
.up:    mov     al, [di]
        cmp     al, 13
        je      .upped
        call    upper
        mov     [di], al
        inc     di
        jmp     .up
.upped: call    skipws
        cmp     al, 13
        je      .ready
        call    setname
        call    setargs
        call    loadit
.ready: mov     ax, [r_ds]
        mov     [d_seg], ax
        mov     word [d_off], 0x100
        mov     ax, [r_cs]
        mov     [u_seg], ax
        mov     [a_seg], ax
        mov     ax, [r_ip]
        mov     [u_off], ax
        mov     word [a_off], 0x100
cmdloop:
        mov     sp, stacktop
        mov     [errsp], sp
        mov     word [errip], cmdloop
        mov     word [plen], 1
        push    ds
        pop     es
        mov     al, '-'
        call    wc
        call    getline
        call    skipws
        cmp     al, 13
        je      cmdloop
        inc     si
        mov     [cmdtail], si
        cmp     al, '?'
        je      .help
        sub     al, 'A'
        jb      .bad
        cmp     al, 'X' - 'A'
        ja      .bad
        mov     bl, al
        xor     bh, bh
        shl     bx, 1
        call    [commands + bx]
        jmp     cmdloop
.help:  call    cmd_help
        jmp     cmdloop
.bad:   dec     si
        jmp     error

commands:
        dw      cmd_a, badcmd, cmd_c, cmd_d, cmd_e, cmd_f, cmd_g, cmd_h
        dw      cmd_i, badcmd, badcmd, cmd_l, cmd_m, cmd_n, cmd_o, cmd_p
        dw      cmd_q, cmd_r, cmd_s, cmd_t, cmd_u, badcmd, cmd_w, cmd_x

badcmd: dec     si
        jmp     error

; ^C at the prompt: a new prompt; in the program: it ends
int23:  cmp     byte [cs:running], 0
        je      .prompt
        stc
        retf
.prompt:
        cli
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, stacktop
        sti
        cld
        mov     word [wp], obuf
        call    crlf
        jmp     cmdloop

cmd_q:  call    needeol
quit:   call    flush
        call    dropchild
        push    ds
        lds     dx, [old1]
        mov     ax, 0x2501
        int     0x21
        pop     ds
        push    ds
        lds     dx, [old3]
        mov     ax, 0x2503
        int     0x21
        pop     ds
        mov     ax, 0x4C00
        int     0x21

; ---- tables and texts --------------------------------------------------

regs8:  db      'ALCLDLBLAHCHDHBH'
regs16: db      'AXCXDXBXSPBPSIDI'
sregs:  db      'ESCSSSDS'
regnames:
        db      'AXBXCXDXSPBPSIDIDSESSSCSIPPC'
flagtab:                                ; bit, set, clear
        db      11, 'OVNV', 10, 'DNUP', 9, 'EIDI', 7, 'NGPL'
        db      6, 'ZRNZ', 4, 'ACNA', 2, 'PEPO', 0, 'CYNC'

segvars: dw     r_es, r_cs, r_ss, r_ds
bases:  dw      .bxsi, .bxdi, .bpsi, .bpdi, .si, .di, .bp, .bx
.bxsi:  db      'BX+SI', 0
.bxdi:  db      'BX+DI', 0
.bpsi:  db      'BP+SI', 0
.bpdi:  db      'BP+DI', 0
.si:    db      'SI', 0
.di:    db      'DI', 0
.bp:    db      'BP', 0
.bx:    db      'BX', 0
eaw1:   dw      r_bx, r_bx, r_bp, r_bp, r_si, r_di, r_bp, r_bx
eaw2:   dw      r_si, r_di, r_si, r_di, zero, zero, zero, zero
zero:   dw      0

sbyte:  db      'BYTE PTR ', 0
sword:  db      'WORD PTR ', 0
sizes:  dw      .none, sword, .dword, .qword, .tbyte
.none:  db      0
.dword: db      'DWORD PTR ', 0
.qword: db      'QWORD PTR ', 0
.tbyte: db      'TBYTE PTR ', 0

; the assembler's words
prefixes:
        db      'REP', 0, 0, 0xF3
        db      'REPE', 0, 0xF3
        db      'REPZ', 0, 0xF3
        db      'REPNE', 0xF2
        db      'REPNZ', 0xF2
        db      'LOCK', 0, 0xF0
        dw      0

aliases:
        db      'JE', 0, M_JZ, 'JNE', 0, M_JNZ, 'JC', 0, M_JB, 'JNAE', 0, M_JB
        db      'JNC', 0, M_JNB, 'JAE', 0, M_JNB, 'JNA', 0, M_JBE
        db      'JNBE', 0, M_JA, 'JP', 0, M_JPE, 'JNP', 0, M_JPO
        db      'JNGE', 0, M_JL, 'JNL', 0, M_JGE, 'JNG', 0, M_JLE
        db      'JNLE', 0, M_JG, 'LOOPE', 0, M_LOOPZ, 'LOOPNE', 0, M_LOOPNZ
        db      'REP', 0, M_REPZ, 'REPE', 0, M_REPZ, 'REPNE', 0, M_REPNZ
        db      'FWAIT', 0, M_WAIT
        db      0

; length, word, size and far after it
sizewords:
        db      8, 'BYTE PTR', 1, 0
        db      4, 'BYTE', 1, 0
        db      8, 'WORD PTR', 2, 0
        db      4, 'WORD', 2, 0
        db      9, 'DWORD PTR', 3, 0
        db      5, 'DWORD', 3, 0
        db      9, 'QWORD PTR', 4, 0
        db      5, 'QWORD', 4, 0
        db      9, 'TBYTE PTR', 5, 0
        db      5, 'TBYTE', 5, 0
        db      7, 'FAR PTR', 0, 1
        db      3, 'FAR', 0, 1
        db      5, 'SHORT', 0, 0
        db      4, 'NEAR', 0, 0
        db      0

membases:
        db      'XB', 1, 'PB', 2, 'IS', 4, 'ID', 8
; registers seen to mod/rm: FFh for none that works
rmtab:  db      6, 7, 6 | 0x40, 0xFF, 4, 0, 2, 0xFF
        db      5, 1, 3, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF

usage:  db      'Looks at and changes memory, disks and programs, and runs', 10
        db      'programs step by step.', 10, 10
        db      'DEBUG [[drive:][path]filename [arguments]]', 10, 10
        db      '  filename   the program or file to load', 10
        db      '  arguments  what the program gets on its command line', 10, 10
        db      'At the - prompt, ? lists the commands.', 10, 0

helptext:
        db      'A [address]                          assemble', 10
        db      'C range address                      compare', 10
        db      'D [range]                            dump', 10
        db      'E address [list]                     enter', 10
        db      'F range list                         fill', 10
        db      'G [=address] [addresses]             go', 10
        db      'H value1 value2                      sum and difference', 10
        db      'I port                               input', 10
        db      'L [address] [drive] [first] [count]  load', 10
        db      'M range address                      move', 10
        db      'N [pathname] [arguments]             name', 10
        db      'O port byte                          output', 10
        db      'P [=address] [count]                 proceed', 10
        db      'Q                                    quit', 10
        db      'R [register]                         registers', 10
        db      'S range list                         search', 10
        db      'T [=address] [count]                 trace', 10
        db      'U [range]                            unassemble', 10
        db      'W [address] [drive] [first] [count]  write', 10
        db      'XA XD XM XS                          expanded memory (none here)', 10
        db      0

wp:     dw      obuf

        section .bss
regsave:
r_ax:   resw    1
r_bx:   resw    1
r_cx:   resw    1
r_dx:   resw    1
r_sp:   resw    1
r_bp:   resw    1
r_si:   resw    1
r_di:   resw    1
r_ds:   resw    1
r_es:   resw    1
r_ss:   resw    1
r_cs:   resw    1
r_ip:   resw    1
r_fl:   resw    1
before: resw    14                      ; the registers before G, T, P
named:  resb    1                       ; N given (or a file at the start)

u_off:  resw    1                       ; (u_off, u_seg: a far pointer)
u_seg:  resw    1
u_start: resw   1
u_sseg: resw    1                       ; (u_start's segment: u_seg)
d_off:  resw    1
d_seg:  resw    1
a_off:  resw    1
a_seg:  resw    1
plen:   resw    1
errsp:  resw    1
errip:  resw    1
cmdtail: resw   1
oursp:  resw    1
child:  resw    1
cblk:   resw    1
old1:   resd    1
old3:   resd    1
why:    resb    1
running: resb   1
stepper: resw   1
nbps:   resw    1
bps:    resb    5 * 10
secs:   resw    5
lseg:   resw    1
loff:   resw    1
epb:    resw    11
hdr:    resw    3
; the disassembler
opc:    resb    1
rm:     resb    1
hasrm:  resb    1
mnem:   resb    1
memok:  resb    1
memw:   resb    1
memseg: resb    1
memoff: resw    1
blank:  resb    1
isfpu:  resb    1
isfar:  resb    1
ovr:    resb    1
opend:  resw    1
; the assembler
tok:    resb    8
tokat:  resw    1
tokend: resw    1
lineend: resw   1
aname:  resb    1
aout:   resw    1
opd0:   resb    OPD
opd1:   resb    OPD
best:   resb    1
topc:   resb    1
treg:   resb    1
tfar:   resb    2
tk:     resw    1
thasrm: resb    1
rmop:   resw    1
tbuf:   resb    16
bestbuf: resb   16
abuf:   resb    128

fname:  resb    80
tail:   resb    128
fcb1:   resb    37
fcb2:   resb    37
lbuf:   resb    130
listbuf: resb   128
opbuf:  resb    100
obuf:   resb    300
        resb    STACK
stacktop:
memtop:
