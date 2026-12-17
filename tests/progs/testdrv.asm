; SPDX-License-Identifier: GPL-3.0-only
; Test driver for CONFIG.SYS: a character device TEST$ that logs its requests
; and two small RAM disks, in one file.
        cpu     8086
        org     0
        %include "log.inc"
SECTORS equ     40

h_char: dw      h_block, 0xFFFF
        dw      0xC840, strategy, int_char      ; IOCTL, open/close, generic
        db      'TEST$   '
h_block:
        dw      0xFFFF, 0xFFFF
        dw      0, strategy, int_block  ; old style: FAT read before BPB
        db      2, 0, 0, 0, 0, 0, 0, 0
reqptr: dd      0
seen:   db      0

strategy:
        mov     [cs:reqptr], bx
        mov     [cs:reqptr + 2], es
        retf

%macro enter_int 0
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    ds
        push    es
        cld
        lds     bx, [cs:reqptr]
        mov     word [bx + 3], 0x0100
        mov     al, [bx + 2]
%endmacro

int_char:
        enter_int
        cmp     al, 5
        je      .peek
        cmp     al, 10
        je      .done
        call    log_request
        or      al, al
        jz      .init
        cmp     al, 4
        je      .read
        cmp     al, 3
        je      .read
        jmp     .done
.init:  call    log_init
        jmp     .done
.peek:  mov     byte [bx + 13], 'r'
        jmp     .done
.read:  les     di, [bx + 14]
        mov     cx, [bx + 18]
        mov     al, 'r'
        rep     stosb
.done:  jmp     leave_int

int_block:
        enter_int
        cmp     al, 0
        je      .init
        cmp     al, 1
        je      .media
        cmp     al, 2
        je      .bpb
        cmp     al, 4
        je      .read
        cmp     al, 8
        je      .write
        cmp     al, 9
        je      .write
        mov     word [bx + 3], 0x8103
        jmp     leave_int
.init:  mov     byte [cs:seen], 0
        call    log_request
        call    log_init
        mov     byte [bx + 13], 2
        mov     word [bx + 18], bpbs
        mov     [bx + 20], cs
        mov     ax, cs                  ; clear the disks, one FAT each
        add     ax, (image - h_char) / 16
        mov     es, ax
        xor     di, di
        xor     ax, ax
        mov     cx, SECTORS * 512
        rep     stosw
        mov     word [es:512], 0xFFFA
        mov     byte [es:514], 0xFF
        mov     word [es:SECTORS * 512 + 512], 0xFFFA
        mov     byte [es:SECTORS * 512 + 514], 0xFF
        jmp     leave_int
.media: mov     byte [bx + 14], 1
        jmp     leave_int
.bpb:   cmp     byte [cs:seen], 0
        jne     .bpb2
        inc     byte [cs:seen]
        les     di, [bx + 14]           ; the first sector of the FAT
        LOG     'build bpb unit='
        mov     al, [bx + 1]
        mov     ah, 0
        call    log_hex
        LOG     ' media='
        mov     al, [bx + 13]
        call    log_hex
        LOG     ' fat='
        mov     ax, [es:di]
        call    log_hex
        call    log_nl
.bpb2:  mov     word [bx + 18], bpb
        mov     [bx + 20], cs
        jmp     leave_int
.read:  call    place
        les     di, [bx + 14]
        mov     ds, ax
        rep     movsw
        jmp     leave_int
.write: call    place
        mov     es, ax
        mov     di, si
        lds     si, [bx + 14]
        rep     movsw
leave_int:
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        retf

place:  mov     al, [bx + 1]            ; AX:SI = sector, CX = words
        mov     ah, SECTORS
        mul     ah
        add     ax, [bx + 20]
        mov     cl, 5
        shl     ax, cl
        add     ax, (image - h_char) / 16
        mov     dx, cs
        add     ax, dx
        xor     si, si
        mov     cx, [bx + 18]
        xchg    cl, ch
        ret

log_request:
        LOG     'driver cmd='
        push    ax
        mov     al, [bx + 2]
        mov     ah, 0
        call    log_hex
        cmp     al, 19
        jne     .count
        mov     ax, [bx + 13]
        LOG     ' function='
        call    log_hex
        jmp     .out
.count: cmp     al, 3
        jb      .out
        cmp     al, 12
        ja      .out
        LOG     ' count='
        mov     ax, [bx + 18]
        call    log_hex
        cmp     byte [bx + 2], 4
        jbe     .out
        LOG     ' first='
        push    es
        les     di, [bx + 14]
        mov     al, [es:di]
        mov     ah, 0
        pop     es
        call    log_hex
.out:   call    log_nl
        pop     ax
        ret

log_init:
        push    ax
        LOG     'init len='
        mov     al, [bx]
        mov     ah, 0
        call    log_hex
        LOG     ' units='
        mov     al, [bx + 13]
        call    log_hex
        LOG     ' drive='
        mov     al, [bx + 22]
        call    log_hex
        LOG     ' line='
        push    ds
        lds     si, [bx + 18]
.next:  lodsb
        cmp     al, ' '
        jb      .end
        out     0xE9, al
        jmp     .next
.end:   LOG     ' ends '
        mov     ah, [si]
        call    log_hex
        pop     ds
        LOG     ' room='                ; at least what we need?
        mov     ax, [bx + 14]
        mov     cl, 4
        shr     ax, cl
        add     ax, [bx + 16]
        mov     cx, cs
        sub     ax, cx
        cmp     ax, PARAS
        mov     al, 0
        jb      .less
        inc     ax
.less:  mov     ah, 0
        call    log_hex
        call    log_nl
        mov     word [bx + 14], 0
        mov     ax, cs
        add     ax, PARAS
        mov     [bx + 16], ax
        push    bx
        mov     ah, 0x30
        int     0x21
        pop     bx
        LOG     'version '
        call    log_hex
        call    log_nl
        pop     ax
        ret
        log_code

bpbs:   dw      bpb, bpb
bpb:    dw      512
        db      1
        dw      1
        db      1
        dw      16, SECTORS
        db      0xFA
        dw      1
        dw      8, 1
        dd      0, 0
        align   16, db 0
image:
PARAS   equ     (image - h_char) / 16 + SECTORS * 2 * 32
