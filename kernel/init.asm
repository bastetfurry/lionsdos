; SPDX-License-Identifier: GPL-3.0-only
; Start-up. Runs from a copy at the top of memory and is then forgotten.

        section INIT vstart=0 align=16 follows=DATA
init:
        ; AX = segment of the loaded image, DL = boot drive, stack at 0:7C00
        mov     bp, ax
        mov     [cs:i_drive], dl
        int     0x12
        mov     cl, 6
        shl     ax, cl
        mov     [cs:i_top], ax
        mov     bx, init_end + 15
        mov     cl, 4
        shr     bx, cl
        add     bx, 0x40                ; stack
        sub     ax, bx
        mov     es, ax
        push    cs
        pop     ds
        xor     si, si
        mov     di, si
        mov     cx, init_end
        cld
        rep     movsb
        push    es
        mov     ax, .moved
        push    ax
        retf
.moved: push    cs                      ; DATA to its place, BSS cleared
        pop     ds
        mov     ax, cs
        cli
        mov     ss, ax
        mov     sp, init_end + 0x400
        sti
        ; HEAD and CODE and DATA still sit at segment BP. The final CODE
        ; may overlap the loaded one, so move that up first.
        mov     ax, cs
        sub     ax, 0x1000
        mov     es, ax                  ; ES = scratch copy of the image
        mov     ds, bp
        xor     si, si
        mov     di, si
        mov     cx, section.INIT.start
        rep     movsb
        mov     ds, ax
        mov     ax, DOSSEG
        mov     es, ax
        mov     si, section.DATA.start
        xor     di, di
        mov     cx, data_end - data_begin
        rep     movsb
        mov     cx, bss_end
        sub     cx, di
        xor     al, al
        rep     stosb
        mov     bx, bss_end + 15
        mov     cl, 4
        shr     bx, cl
        add     bx, DOSSEG
        mov     es, bx                  ; ES = CODE
        mov     si, section.CODE.start
        xor     di, di
        mov     cx, code_end - code_begin
        rep     movsb
        mov     ax, DOSSEG
        mov     ds, ax
        mov     [drv_codeseg], es
        mov     [upcase_seg], es
        mov     [cs:i_code], es

        ; sector buffers and the memory arena follow
        mov     ax, code_end - code_begin + 15
        mov     cl, 4
        shr     ax, cl
        add     ax, bx
        mov     [buf_seg], ax
        add     ax, NBUFS * 32
        mov     [first_mcb], ax
        mov     es, ax
        mov     byte [es:0], 'Z'
        mov     word [es:1], 0
        mov     bx, [cs:i_top]
        sub     bx, ax
        dec     bx
        mov     [es:3], bx

        mov     di, bufs
        mov     cx, NBUFS
.buf:   mov     byte [di], 0xFF
        add     di, 8
        loop    .buf
        mov     word [sft_table], 0xFFFF
        mov     word [sft_table + 2], 0xFFFF
        mov     word [sft_table + 4], NFILES
        mov     byte [switchar], '/'
        mov     byte [breakflag], 0

        ; interrupt vectors
        xor     ax, ax
        mov     es, ax
        mov     si, i_vectors
        mov     dx, [cs:i_code]
.vec:   mov     di, [cs:si]
        or      di, di
        js      .vecend
        mov     ax, [cs:si + 2]
        stosw
        mov     ax, dx
        stosw
        add     si, 4
        jmp     .vec
.vecend:
        mov     byte [es:0x30 * 4], 0xEA        ; CALL 5
        mov     word [es:0x30 * 4 + 1], cpm_entry
        mov     [es:0x30 * 4 + 3], dx
        ; CALL 5 goes to an address that wraps around to INT 30h on an XT. With
        ; A20 on it is just above 1 MB: put the same jump there. If memory
        ; wraps, this writes the vector once more.
        push    es
        mov     ax, 0xFFFF
        mov     es, ax
        mov     byte [es:0x30 * 4 + 16], 0xEA
        mov     word [es:0x30 * 4 + 17], cpm_entry
        mov     [es:0x30 * 4 + 19], dx
        pop     es
        ; diskette parameters must be writable: the track length varies
        push    ds
        push    es
        push    ds
        lds     si, [es:0x1E * 4]
        pop     es
        mov     di, dpt
        mov     cx, 11
        rep     movsb
        pop     es
        pop     ds
        mov     word [es:0x1E * 4], dpt
        mov     [es:0x1E * 4 + 2], ds

        call    i_drives
        call    i_clock

        ; the kernel's own program: a PSP with stack, parent of the shell
        mov     word [cur_psp], 8       ; owner "DOS"
        mov     bx, 0x30
        call    i_calln
        dw      mem_alloc
        mov     dx, ax
        push    dx
        mov     [cur_psp], ax           ; its own parent
        call    i_calln
        dw      makepsp
        pop     dx
        mov     es, dx
        mov     word [dta], 0x80
        mov     [dta + 2], dx
        cli                             ; INT 21h works from here on
        mov     ss, dx
        mov     sp, 0x300
        sti
        mov     dx, i_con               ; handles 0, 1, 2
        mov     ax, 0x3D02
        push    cs
        pop     ds
        int     0x21
        mov     bx, ax
        mov     ah, 0x45
        int     0x21
        mov     ah, 0x45
        int     0x21
        mov     dx, i_aux
        mov     ax, 0x3D02
        int     0x21
        mov     dx, i_prn
        mov     ax, 0x3D01
        int     0x21
        mov     dx, i_banner
        mov     ah, 9
        int     0x21
        mov     ax, [cs:i_code]
        push    ax
        mov     ax, shell
        push    ax
        retf

; Call a near routine in the resident code: its offset follows the CALL.
; The routine returns to a RETF there, which returns here. Destroys SI.
i_calln:
        pop     si
        push    ax
        mov     ax, [cs:si]
        mov     [cs:i_target], ax
        pop     ax
        inc     si
        inc     si
        push    si
        mov     si, .back
        push    cs
        push    si
        mov     si, near_to_far
        push    si
        push    word [cs:i_code]
        push    word [cs:i_target]
        mov     si, 0                   ; makepsp: top of memory, unused
        retf
.back:  ret
i_target: dw    0

; ---- drives ------------------------------------------------------------
i_drives:
        mov     di, units
        mov     cx, NDRIVES
.none:  mov     byte [di + UNIT.bios], 0xFF
        add     di, UNIT_size
        loop    .none
        int     0x11                    ; floppy drives
        test    al, 1
        jz      .hard
        mov     cl, 6
        shr     al, cl
        and     al, 3
        inc     al
        cmp     al, 2
        jbe     .floppies
        mov     al, 2                   ; C: is always the hard disk
.floppies:
        mov     cl, al
        xor     ch, ch
        xor     dl, dl
        mov     di, units
.floppy:
        mov     [di + UNIT.bios], dl
        mov     al, dl
        call    .dpb
        inc     dl
        add     di, UNIT_size
        loop    .floppy
.hard:  mov     di, units + 2 * UNIT_size
        mov     dl, 0x80
.disk:  push    dx
        push    di
        mov     ah, 8
        int     0x13
        mov     bl, dl                  ; number of hard disks
        pop     di
        pop     dx
        mov     ax, DOSSEG
        mov     ds, ax
        jc      .done
        mov     al, dl
        and     al, 0x7F
        cmp     al, bl
        jae     .done
        call    .partitions
        inc     dl
        cmp     dl, 0x82
        jb      .disk
.done:  ; link the drive parameter blocks of the drives that exist
        mov     si, lol_dpb
        mov     di, dpbs
        mov     bx, units
        mov     cx, NDRIVES
        mov     word [si], 0xFFFF
        mov     word [si + 2], 0xFFFF
.link:  cmp     byte [bx + UNIT.bios], 0xFF
        je      .skip
        inc     byte [nblock]
        mov     [si], di
        mov     [si + 2], ds
        lea     si, [di + DPB.next]
        mov     word [si], 0xFFFF
        mov     word [si + 2], 0xFFFF
.skip:  add     di, DPB_size
        add     bx, UNIT_size
        loop    .link
        mov     al, [nblock]
        mov     [dev_block + 10], al
        ; boot drive: A: or the first hard disk partition
        mov     al, 0
        cmp     byte [cs:i_drive], 0x80
        jb      .boot
        mov     al, 2
.boot:  mov     [curdrive], al
        inc     al
        mov     [bootdrive], al
        ret

.dpb:   ; drive AL exists: prepare its DPB and current directory
        push    ax
        push    bx
        push    dx
        mov     dl, al
        mov     ah, DPB_size
        mul     ah
        mov     bx, ax
        add     bx, dpbs
        mov     [bx + DPB.drive], dl
        mov     [bx + DPB.unit], dl
        mov     word [bx + DPB.dev], dev_block
        mov     [bx + DPB.dev + 2], ds
        mov     byte [bx + DPB.stale], 0xFF
        mov     al, CDS_size
        push    bx
        mul     dl
        mov     bx, ax
        add     bx, cds
        pop     ax
        add     dl, 'A'
        mov     [bx + CDS.path], dl
        mov     word [bx + CDS.path + 1], ':\'
        mov     word [bx + CDS.attr], 0x4000
        mov     [bx + CDS.dpb], ax
        mov     [bx + CDS.dpb + 2], ds
        mov     word [bx + CDS.rootofs], 2
        pop     dx
        pop     bx
        pop     ax
        ret

; Units for the FAT partitions of BIOS disk DL, from DI on. Sectors on the
; first track only are used, so plain CHS addresses from the table will do.
.partitions:
        mov     word [cs:i_base], 0     ; start of the extended partition
        mov     word [cs:i_base + 2], 0
        mov     word [cs:i_this], 0     ; start of the current table
        mov     word [cs:i_this + 2], 0
        mov     cx, 1
        mov     dh, 0
.table: push    ds
        pop     es
        mov     bx, bounce              ; safe for DMA
        mov     ax, 0x0201
        int     0x13
        jc      .pdone
        cmp     word [bounce + 510], 0xAA55
        jne     .pdone
        mov     si, bounce + 446
        mov     cx, 4
.entry: mov     al, [si + 4]
        cmp     al, 1
        je      .fat
        cmp     al, 4
        je      .fat
        cmp     al, 6
        jne     .nofat
.fat:   cmp     di, units + NDRIVES * UNIT_size
        jae     .pdone
        mov     [di + UNIT.bios], dl
        mov     ax, [si + 8]
        add     ax, [cs:i_this]
        mov     [di + UNIT.hidden], ax
        mov     ax, [si + 10]
        adc     ax, [cs:i_this + 2]
        mov     [di + UNIT.hidden + 2], ax
        mov     ax, di
        sub     ax, units
        mov     bl, UNIT_size
        div     bl
        call    .dpb
        add     di, UNIT_size
.nofat: add     si, 16
        loop    .entry
        ; then the extended partition, if there is one
        mov     si, bounce + 446
        mov     cx, 4
.ext:   mov     al, [si + 4]
        cmp     al, 5
        je      .extended
        add     si, 16
        loop    .ext
.pdone: ret
.extended:
        mov     ax, [si + 8]
        mov     bx, [si + 10]
        add     ax, [cs:i_base]
        adc     bx, [cs:i_base + 2]
        mov     [cs:i_this], ax
        mov     [cs:i_this + 2], bx
        mov     cx, [cs:i_base]
        or      cx, [cs:i_base + 2]
        jnz     .inside
        mov     [cs:i_base], ax
        mov     [cs:i_base + 2], bx
.inside:
        mov     dh, [si + 1]
        mov     cx, [si + 2]
        jmp     .table

; ---- clock -------------------------------------------------------------
; AT and later have a battery clock; an XT starts at 1980-01-01, 0:00.
i_clock:
        mov     ah, 4
        stc
        int     0x1A
        jc      .none
        cmp     ch, 0x19
        jb      .none
        mov     al, ch                  ; CX = year, DH = month, DL = day
        call    i_bcd
        mov     bl, 100
        mul     bl
        mov     bx, ax
        mov     al, cl
        call    i_bcd
        add     bx, ax
        mov     al, dh
        call    i_bcd
        mov     dh, al
        mov     al, dl
        call    i_bcd
        mov     dl, al
        mov     cx, bx
        call    i_calln
        dw      date2days
        jc      .none
        mov     [days], ax
.none:  ret                             ; the BIOS has set the tick count

i_bcd:  mov     ah, al                  ; AL from BCD, AH = 0
        and     al, 0x0F
        push    cx
        mov     cl, 4
        shr     ah, cl
        pop     cx
        push    bx
        mov     bl, al
        mov     al, 10
        mul     ah
        add     al, bl
        pop     bx
        xor     ah, ah
        ret

%macro vector 2
        dw      (%1) * 4, %2
%endmacro
i_vectors:
        vector  0x00, int0_entry
        vector  0x01, iret_entry
        vector  0x03, iret_entry
        vector  0x1B, int1b_entry
        vector  0x20, int20_entry
        vector  0x21, int21_entry
        vector  0x22, int20_entry
        vector  0x23, int23_default
        vector  0x24, int24_default
        vector  0x25, int25_entry
        vector  0x26, int26_entry
        vector  0x27, int27_entry
        vector  0x28, iret_entry
        vector  0x29, int29_entry
        vector  0x2A, iret_entry
        vector  0x2E, iret_entry
        vector  0x2F, int2f_entry
        dw      0xFFFF

i_con:  db      'CON', 0
i_aux:  db      'AUX', 0
i_prn:  db      'PRN', 0
i_banner:
        db      'LionsDOS 0.2', 13, 10, '$'
i_drive:        db 0
i_top:          dw 0
i_code:         dw 0
i_base:         dd 0
i_this:         dd 0
init_end:
