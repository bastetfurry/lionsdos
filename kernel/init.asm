; SPDX-License-Identifier: GPL-3.0-only
; Start-up. Runs from a copy at the top of memory and is then forgotten.

        section INIT vstart=0 align=16 follows=DATA
init:
        ; AX = segment of the loaded image, DL = boot drive, stack at 0:7C00
        mov     bp, ax
        int     0x12
        mov     cl, 6
        shl     ax, cl
        push    ax                      ; written into the copy: this one
        push    dx                      ; may be ROM
        mov     bx, i_cfg + CFGMAX + 1 + 15 + 16    ; and the SC block
        mov     cl, 4
        shr     bx, cl
        sub     ax, bx
        mov     es, ax
        push    cs
        pop     ds
        xor     si, si
        mov     di, si
        mov     cx, init_end
        cld
        rep     movsb
        mov     cx, i_cfg - init_end    ; and its variables zero: after a
        xor     al, al                  ; reset (Ctrl+Alt+Del) the RAM still
        rep     stosb                   ; holds those of the last start
        pop     dx
        pop     ax
        mov     [es:i_drive], dl
        mov     [es:i_top], ax
        push    es
        mov     ax, .moved
        push    ax
        retf
.moved: push    cs                      ; DATA to its place, BSS cleared
        pop     ds
        mov     ax, cs
        cli
        mov     ss, ax
        mov     sp, i_cfg
        sti
        ; HEAD and CODE and DATA still sit at segment BP. The final CODE
        ; may overlap the loaded one, so move that up first.
        mov     bx, section.INIT.start + 15
        mov     cl, 4
        shr     bx, cl
        mov     ax, cs
        sub     ax, bx
        dec     ax                      ; see i_layout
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
        mov     word [es:wfp_start], pathbuf    ; for SHARE
        mov     bx, bss_end + 15
        mov     cl, 4
        shr     bx, cl
        add     bx, DOSSEG
        lea     ax, [bx - CODE_ORG / 16]
        mov     es, ax                  ; ES = CODE
        mov     si, section.CODE.start
        mov     di, code_begin
        mov     cx, code_end - code_begin
        rep     movsb
        mov     ax, DOSSEG
        mov     ds, ax

        ; tables, buffers and memory blocks follow, see i_layout
        mov     ax, code_end - code_begin + 15
        mov     cl, 4
        shr     ax, cl
        add     ax, bx
        mov     [cs:i_tables], ax
        mov     byte [switchar], '/'
        mov     word [fcb_table], 0xFFFF
        mov     word [fcb_table + 2], 0xFFFF
        mov     byte [fcb_table + 4], 1

        ; interrupt vectors; INT 13h's goes on to the BIOS's, INT 19h's
        push    es
        push    bx
        xor     ax, ax
        mov     es, ax
        les     bx, [es:0x19 * 4]
        mov     [orig19], bx
        mov     [orig19 + 2], es
        mov     es, ax
        les     bx, [es:0x13 * 4]
        mov     [orig13], bx
        mov     [orig13 + 2], es
        mov     [boot13], bx
        mov     [boot13 + 2], es
        pop     bx
        pop     es
        mov     dx, es
        call    i_setvecs
        xor     ax, ax
        mov     es, ax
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

        call    i_clock
        mov     ah, 0x88                ; an XT does not know this call and says
        clc                             ; so; Award's leaves carry as it was
        int     0x15
        jc      .noext
        mov     [extmem], ax
.noext:

        ; CONFIG.SYS needs a working DOS to be read, and then changes where
        ; things are, so that part is done twice
        call    i_layout
        mov     dx, i_banner
        mov     ah, 9
        int     0x21
        call    i_defshell
        call    i_readcfg
        jc      .noconfig
        mov     al, 1
        call    i_parse
        call    i_tohigh
        mov     ax, DOSSEG
        mov     ds, ax
        call    i_layout
        mov     al, 2
        call    i_parse
        call    i_unpark
        call    i_farbufs
        ; a driver may have taught INT 13h to use a second floppy drive
        int     0x11
        test    al, 0xC0                ; drives - 1 in bits 6 and 7
        jz      .onedrive
        mov     ax, DOSSEG
        mov     es, ax
        mov     bx, [es:units]
        cmp     byte [es:bx + UNIT_size + UNIT.bios], 0
        jne     .onedrive
        mov     byte [es:bx + UNIT_size + UNIT.bios], 1
.onedrive:
        push    cs
        pop     es
        mov     bx, 4                   ; there may be a new CON
.close: mov     ah, 0x3E
        int     0x21
        dec     bx
        jns     .close
        call    i_handles
        mov     dx, i_shell             ; must exist
        mov     ax, 0x3D00
        int     0x21
        jnc     .shell
        cmp     byte [i_hasshell], 0
        je      .noconfig
        call    i_defshell
        mov     word [i_stail], '/' * 256 + 2
        mov     word [i_stail + 2], 13 * 256 + 'P'
        mov     dx, i_noshell
        mov     ah, 9
        int     0x21
        jmp     short .noconfig
.shell: mov     bx, ax
        mov     ah, 0x3E
        int     0x21
.noconfig:
        mov     ax, [i_psp]             ; tail and environment for the shell
        mov     es, ax
        mov     si, i_stail
        mov     di, PSP.tail
        mov     cx, 64
        rep     movsw
        add     ax, SHELLENV
        mov     es, ax
        xor     di, di
        mov     si, i_comspec           ; PATH= first, empty, as MS-DOS's
        mov     cx, i_default - i_comspec ; COMMAND.COM has it: DESQview 1.03
        rep     movsb                   ; overwrites its own code without
        mov     si, i_shell
.path:  lodsb
        stosb
        or      al, al
        jnz     .path
        stosb
        push    cs
        pop     es
        mov     al, 3
        call    i_parse                 ; INSTALL=
        mov     ax, [i_psp]
        mov     bx, DOSSEG
        mov     es, bx
        mov     [es:shellparm + 4], ax
        mov     [es:shellparm + 8], ax
        mov     [es:shellparm + 12], ax
        mov     dx, ax
        add     ax, SHELLENV
        mov     [es:shellparm], ax
        mov     bx, [i_code]
        mov     ax, cs                  ; what we sit in is free now
        dec     ax
        mov     es, ax
        cli
        mov     ss, dx
        mov     sp, SHELLENV * 16
        sti
        mov     word [es:1], 0
        push    bx
        mov     ax, shell
        push    ax
        retf

; Place tables, buffers and memory blocks behind the code, sized as in i_files,
; i_buffers and i_lastdrive. Then make the kernel's own program: a PSP with a
; stack and an environment, parent of the shell. Call with DS = DOS data,
; returns with DS = ES = CS.
i_layout:
        mov     di, [cs:i_tables]
        sub     di, DOSSEG
        mov     cl, 4
        shl     di, cl
        push    ds
        pop     es
        mov     al, [cs:i_lastdrive]
        mov     [lastdrive], al
        cmp     al, NDRIVES
        jae     .slots
        mov     al, NDRIVES             ; room for drivers with disks
.slots: mov     [slots], al
        mov     [dpbs], di
        mov     ah, DPB_size
        mul     ah
        add     ax, di
        mov     [units], ax
        mov     bx, ax
        mov     al, UNIT_size
        mul     byte [slots]
        add     ax, bx
        mov     [lol_cds], ax
        mov     bx, ax
        mov     al, CDS_size
        mul     byte [slots]
        add     ax, bx                  ; = end of all three
        mov     cx, ax
        sub     cx, di
        xor     al, al
        rep     stosb
        push    di
        call    i_drives
        pop     di
        push    ds
        pop     es
        push    di
        xor     dl, dl
        mov     bx, [units]
.drive: cmp     byte [bx + UNIT.bios], 0xFF
        je      .nodrive
        mov     al, dl
        call    i_cds
        inc     ax
        cmp     [lastdrive], al
        jae     .nodrive
        mov     [lastdrive], al
.nodrive:
        add     bx, UNIT_size
        inc     dl
        cmp     dl, [slots]
        jb      .drive
        mov     di, sft_table
        mov     cx, 6 + SFT_size * NFILES
        xor     al, al
        rep     stosb
        pop     di
        mov     word [sft_table], 0xFFFF
        mov     word [sft_table + 2], 0xFFFF
        mov     word [sft_table + 4], NFILES
        mov     al, [cs:i_files]
        mov     [nfiles], al
        sub     al, NFILES              ; the rest, maybe none: a second table
        mov     bx, di                  ; always, as in MS-DOS, and linked
        mov     cl, 4                   ; through a segment of its own:
        shr     bx, cl                  ; Windows 3.0's WIN386 follows the
        mov     dx, ds                  ; tables in DOS's segment without
        add     bx, dx                  ; looking for the end
        mov     [sft_table + 2], bx
        mov     bx, di
        and     bx, 15
        mov     [sft_table], bx
        lea     bx, [di + 6 - NFILES * SFT_size]
        mov     [sft2], bx
        mov     word [di], 0xFFFF
        mov     word [di + 2], 0xFFFF
        xor     ah, ah
        mov     [di + 4], ax
        add     di, 6
        mov     ah, SFT_size
        mul     ah
        mov     cx, ax
        xor     al, al
        rep     stosb
        inc     di
        and     di, ~1
        mov     [bufs], di
        mov     al, [cs:i_buffers]
        xor     ah, ah
        mov     cx, ax
.buf:   mov     byte [di], 0xFF         ; a table entry for each
        add     di, 8
        loop    .buf
        cmp     byte [cs:i_bufhma], 0   ; BUFFERS=n,,HMA: data for two here,
        je      .low                    ; i_farbufs places the others
        cmp     ax, 2
        jbe     .low
        mov     al, 2
.low:   mov     [lol_bufs], ax
        mov     bx, ax
        shl     bx, 1
        shl     bx, 1
        shl     bx, 1
        add     bx, [bufs]
        mov     [bufs_low], bx
        mov     [bufs_end], bx
        mov     word [far_n], 0
        mov     byte [far_hma], 0
        mov     bx, ax
        mov     cl, 5
        shl     bx, cl
        lea     ax, [di + 15]
        mov     cl, 4
        shr     ax, cl
        add     ax, DOSSEG
        mov     [buf_seg], ax
        add     ax, bx
        cmp     word [cs:i_park], 0     ; waiting for the HMA: room for
        je      .chain                  ; a20stub (i_a20stub)
        mov     [cs:i_a20seg], ax
        add     ax, A20_PARAS
.chain: ; one free block, and one for this code at the end of memory
        mov     [first_mcb], ax
        mov     es, ax
        mov     bx, [cs:i_park]         ; up to the code that waits there
        or      bx, bx
        jnz     .park
        mov     bx, cs
        dec     bx
.park:  mov     byte [es:0], 'M'
        mov     word [es:1], 0
        mov     cx, bx
        sub     cx, ax
        dec     cx
        mov     [es:3], cx
        cmp     word [cs:i_park], 0
        je      .init
        mov     es, bx                  ; DOS's, named LIONSDOS for MEM
        mov     byte [es:0], 'M'
        mov     word [es:1], 8
        mov     word [es:3], I_KPARAS
        mov     word [es:8], 'LI'
        mov     word [es:10], 'ON'
        mov     word [es:12], 'SD'
        mov     word [es:14], 'OS'
        mov     bx, cs
        dec     bx
.init:  mov     es, bx
        mov     byte [es:0], 'Z'
        mov     word [es:1], 8
        mov     ax, [cs:i_top]
        sub     ax, bx
        dec     ax
        mov     [es:3], ax

        mov     word [cur_psp], 8       ; owner "DOS"
        mov     bx, SHELLENV + 10       ; PATH=, COMSPEC= and 128 bytes of path
        call    i_calln
        dw      mem_alloc
        mov     dx, ax
        mov     [cs:i_psp], ax
        push    dx
        mov     [cur_psp], ax           ; its own parent
        call    i_calln
        dw      makepsp
        pop     dx
        mov     bx, dx                  ; its block is marked like MS-DOS's own
        dec     bx
        mov     es, bx
        mov     word [es:1], 8
        mov     word [es:8], 'SC'
        mov     word [es:10], 0
        mov     word [dta], 0x80
        mov     [dta + 2], dx
        push    cs
        pop     ds
        push    cs                      ; INT 21h works from here on
        pop     es

i_handles:                              ; handles 0 to 4
        mov     dx, i_con
        mov     ax, 0x3D02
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
        ret

i_defshell:                             ; the default, on the boot drive
        mov     si, i_default
        mov     di, i_shell + 1
        mov     cx, i_defend - i_default
        rep     movsb
        mov     ah, 0x19
        int     0x21
        add     al, 'A'
        mov     [i_shell], al
        ret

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
        mov     byte [nblock], 0
        mov     di, [units]
        mov     cl, [slots]
        xor     ch, ch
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
        mov     di, [units]
.floppy:
        mov     [di + UNIT.bios], dl
        mov     al, dl
        call    i_dpb
        inc     dl
        add     di, UNIT_size
        loop    .floppy
        cmp     dl, 1                   ; just one: it is B:, too
        jne     .hard
        mov     byte [di + UNIT.bios], 0
        mov     al, dl
        call    i_dpb
        push    es
        xor     ax, ax
        mov     es, ax
        mov     [es:0x504], al
        pop     es
.hard:  push    es                      ; hard disks: as when FDISK asks
        push    cs
        pop     es
        mov     di, i_plist
        mov     cl, [slots]
        xor     ch, ch
        dec     cx
        dec     cx
        call    ps_find
        mov     di, i_plist
        call    i_calln
        dw      setparts
        pop     es
        ; boot drive: A: or the first hard disk partition
        mov     al, 0
        cmp     byte [cs:i_drive], 0x80
        jb      .boot
        mov     al, 2
.boot:  mov     [curdrive], al
        inc     al
        mov     [bootdrive], al
        ret

; Drive AL exists: prepare its DPB, return it in BX
i_dpb:  push    ax
        push    dx
        mov     dl, al
        mov     ah, DPB_size
        mul     ah
        mov     bx, ax
        add     bx, [dpbs]
        mov     [bx + DPB.drive], dl
        mov     [bx + DPB.unit], dl
        mov     word [bx + DPB.dev], dev_block
        mov     [bx + DPB.dev + 2], ds
        mov     byte [bx + DPB.stale], 0xFF
        pop     dx
        pop     ax
        ret

; and its current directory. Keeps everything.
i_cds:  push    ax
        push    bx
        push    dx
        mov     dl, al
        mov     ah, CDS_size
        mul     ah
        mov     bx, ax
        add     bx, [lol_cds]
        mov     al, DPB_size
        mul     dl
        add     ax, [dpbs]
        mov     [bx + CDS.dpb], ax
        mov     [bx + CDS.dpb + 2], ds
        add     dl, 'A'
        mov     [bx + CDS.path], dl
        mov     word [bx + CDS.path + 1], ':\'
        mov     word [bx + CDS.attr], 0x4000
        mov     word [bx + CDS.rootofs], 2
        pop     dx
        pop     bx
        pop     ax
        ret

; Units for the FAT partitions of BIOS disk DL, from DI on. Sectors on the
; first track only are used, so plain CHS addresses from the table will do.
        %include "partscan.inc"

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
; Our interrupt vectors, to the stubs in DATA, which go to the code at DX
i_setvecs:
        call    i_codeseg               ; (first: an interrupt may come)
        push    es
        xor     ax, ax
        mov     es, ax
        mov     si, i_vectors
.vec:   mov     di, [cs:si]
        or      di, di
        js      .vecend
        mov     ax, [cs:si + 2]
        stosw
        mov     ax, DOSSEG
        stosw
        add     si, 4
        jmp     .vec
.vecend:
        pop     es
        ret

; The code is at DX now: the stubs, the drivers' jump, CALL 5 and what else
; knows where it is
i_codeseg:
        push    ds
        push    es
        mov     [cs:i_code], dx
        mov     ax, DOSSEG
        mov     ds, ax
        mov     [drv_codeseg], dx
        mov     [upcase_seg], dx
        mov     bx, stubs
        mov     si, i_stubs
.stub:  mov     byte [bx], 0xEA         ; jmp CODE:entry
        mov     ax, [cs:si]
        mov     [bx + 1], ax
        mov     [bx + 3], dx
        add     si, 2
        add     bx, 5
        cmp     bx, stubs_end
        jb      .stub
        xor     ax, ax
        mov     es, ax
        mov     byte [es:0x30 * 4], 0xEA        ; CALL 5
        mov     word [es:0x30 * 4 + 1], cpm_entry
        mov     [es:0x30 * 4 + 3], dx
        ; CALL 5 goes to an address that wraps around to INT 30h on an XT. With
        ; A20 on it is just above 1 MB: put the same jump there. If memory
        ; wraps, this writes the vector once more.
        dec     ax
        mov     es, ax
        mov     byte [es:0x30 * 4 + 16], 0xEA
        mov     word [es:0x30 * 4 + 17], cpm_entry
        mov     [es:0x30 * 4 + 19], dx
        pop     es
        pop     ds
        ret

i_stubs:                                ; in the order of stubs in data.asm
        dw      int0_entry, int1b_entry, int20_entry, int21_entry
        dw      int23_default, int24_default, int25_entry, int26_entry
        dw      int27_entry, int29_entry, int2f_entry
%if ($ - i_stubs) * 5 != (stubs_end - stubs) * 2
%error i_stubs does not match the stubs in data.asm
%endif

i_vectors:
        vector  0x00, s_int0_entry
        vector  0x01, d_iret
        vector  0x03, d_iret
        vector  0x13, d_int13
        vector  0x19, d_int19
        vector  0x1B, s_int1b_entry
        vector  0x20, s_int20_entry
        vector  0x21, s_int21_entry
        vector  0x22, s_int20_entry
        vector  0x23, s_int23_default
        vector  0x24, s_int24_default
        vector  0x25, s_int25_entry
        vector  0x26, s_int26_entry
        vector  0x27, s_int27_entry
        vector  0x28, d_iret
        vector  0x29, s_int29_entry
        vector  0x2A, d_iret
        vector  0x2E, d_iret
        vector  0x2F, s_int2f_entry
        dw      0xFFFF

i_con:  db      'CON', 0
i_aux:  db      'AUX', 0
i_prn:  db      'PRN', 0
i_comspec:
        db      'PATH=', 0, 'COMSPEC='
i_default:
%if i_default - i_comspec != SHELLNAME
%error "SHELLNAME in exec.asm is wrong"
%endif
        db      ':\COMMAND.COM', 0
i_defend:
i_noshell:
        db      'SHELL= not found, using COMMAND.COM', 13, 10, '$'
i_banner:
        db      'LionsDOS ', VERTEXT, 13, 10, '$'
i_drive:        db 0
i_top:          dw 0
i_code:         dw 0
ps_ds:          dw DOSSEG
ps_buf:         dw bounce
p_base:         dd 0
p_this:         dd 0
p_left:         dw 0
p_tables:       db 0
i_tables:       dw 0                    ; segment behind the code
i_psp:          dw 0
        %include "config.asm"
init_end:
        absolute init_end
i_pass:         resb 1
i_lineno:       resw 1
i_drvline:      resw 1
i_size:         resw 1                  ; driver: room, first and last segment
i_start:        resw 1
i_end:          resw 1
i_hdr:          resw 2
i_fparas:       resw 1                  ; the driver file's paragraphs
i_call:         resw 2
i_plist:        resb 26 * 10
i_call2:        resw 2
i_req:          resb 26
i_khdr:         resb KMD_size           ; MODULE=: its header
i_umb:          resb 1                  ; DOS=UMB
i_numb:         resb 1                  ; how many UMB= gave
i_kcode:        resw 1                  ; DOS=HIGH: the code's block up there
i_park:         resw 1                  ; or where it waits for the HMA
i_a20seg:       resw 1                  ; room for a20stub below 1 MB
i_dhigh:        resb 1                  ; DOS=HIGH
i_hi:           resb 1                  ; this line: upper memory if it can
I_UMBS          equ 8
i_umbtab:       resw 2 * I_UMBS         ; upper blocks: segment, size
i_xms:          resw 2
i_path:         resb 128
i_tail:         resb 130
i_text:         resb MAXLINE + 2
                alignb 2
                resb 0x600
i_cfg:                                  ; above the stack
