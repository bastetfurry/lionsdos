; SPDX-License-Identifier: GPL-3.0-only
; Reading the partition tables, for the start-up code and for FDISK: the
; kernel itself only takes the list (parts.asm), so this costs it no memory.
; The includer defines ps_ds (segment of ps_buf), ps_buf (a sector buffer
; that DMA can use) and the variables p_base, p_this (dwords), p_left (word),
; p_tables (byte), all reached through CS.

; The FAT partitions of all hard disks: of each disk the primary ones, then
; those in its extended partition. To ES:DI, at most CX entries. Returns CX =
; number found. Destroys AX, BX, DX, SI. DS = DOS data.
ps_find:
        push    di
        mov     [cs:p_left], cx
        mov     dl, 0x80
.disk:  push    dx
        push    di
        push    es
        mov     ah, 8
        int     0x13
        mov     bl, dl                  ; number of hard disks
        pop     es
        pop     di
        pop     dx
        mov     ds, [cs:ps_ds]
        jc      .done
        mov     al, dl
        and     al, 0x7F
        cmp     al, bl
        jae     .done
        call    ps_disk
        inc     dl
        cmp     dl, 0x84
        jb      .disk
.done:  mov     ax, di
        pop     di
        sub     ax, di
        mov     bl, PENT
        div     bl
        mov     cl, al
        xor     ch, ch
        ret

; The partitions of BIOS disk DL to the list at ES:DI, which moves on
ps_disk:
        xor     ax, ax
        mov     [cs:p_base], ax            ; start of the extended partition
        mov     [cs:p_base + 2], ax
        mov     [cs:p_this], ax            ; start of the current table
        mov     [cs:p_this + 2], ax
        mov     byte [cs:p_tables], 64     ; a chain may go round in circles
        mov     cx, 1
        mov     dh, 0
.table: push    es
        push    ds
        pop     es
        mov     bx, [cs:ps_buf]         ; safe for DMA
        push    dx
        mov     ax, 0x0201
        int     0x13
        pop     dx
        pop     es
        mov     ds, [cs:ps_ds]
        jc      .ret
        mov     si, [cs:ps_buf]
        cmp     word [si + 510], 0xAA55
        jne     .ret
        add     si, 446
        mov     cx, 4
.entry: mov     al, [si + 4]
        cmp     al, 1
        je      .fat
        cmp     al, 4
        je      .fat
        cmp     al, 6
        jne     .next
.fat:   cmp     word [cs:p_left], 0
        je      .ret
        dec     word [cs:p_left]
        mov     [es:di + PENT_bios], dl
        mov     ax, [si + 8]
        mov     bx, [si + 10]
        add     ax, [cs:p_this]
        adc     bx, [cs:p_this + 2]
        mov     [es:di + PENT_hidden], ax
        mov     [es:di + PENT_hidden + 2], bx
        mov     ax, [si + 12]
        mov     [es:di + PENT_size], ax
        mov     ax, [si + 14]
        mov     [es:di + PENT_size + 2], ax
        add     di, PENT
.next:  add     si, 16
        loop    .entry
        ; then the extended partition, if there is one
        dec     byte [cs:p_tables]
        jz      .ret
        mov     si, [cs:ps_buf]
        add     si, 446
        mov     cx, 4
.ext:   cmp     byte [si + 4], 5
        je      .extended
        add     si, 16
        loop    .ext
.ret:   ret
.extended:
        mov     ax, [si + 8]
        mov     bx, [si + 10]
        add     ax, [cs:p_base]
        adc     bx, [cs:p_base + 2]
        mov     [cs:p_this], ax
        mov     [cs:p_this + 2], bx
        mov     cx, [cs:p_base]
        or      cx, [cs:p_base + 2]
        jnz     .inside
        mov     [cs:p_base], ax
        mov     [cs:p_base + 2], bx
.inside:
        mov     dh, [si + 1]
        mov     cx, [si + 2]
        jmp     .table

