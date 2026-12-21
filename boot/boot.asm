; SPDX-License-Identifier: GPL-3.0-only
; LionsDOS boot sector for FAT12 and FAT16, 8086 code.
;
; Finds LIONSDOS.SYS in the root directory by name and follows its FAT chain,
; so the file may live anywhere on the disk and may be fragmented.
;
; Handover to the kernel:
;   CS:IP = 0800:0000   kernel image, loaded in full
;   DL    = BIOS boot drive
;   0000:7C00           this sector, including its BPB
;
; Whoever installs this sector must keep the volume's own BPB and set the
; type field at 36h to "FAT12" or "FAT16": the loader trusts that field.
; Only 512-byte sectors are supported.

        cpu     8086
        org     0x7C00

KERNEL_SEG equ  0x0800
BUF     equ     0x0600          ; two sectors: directory, then FAT window

        jmp     short start
        nop
        db      'LIONSDOS'
bpb_bps:        dw 512          ; placeholder BPB: 1.44 MB floppy
bpb_spc:        db 1
bpb_reserved:   dw 1
bpb_fats:       db 2
bpb_rootents:   dw 224
bpb_total16:    dw 2880
bpb_media:      db 0xF0
bpb_spf:        dw 9
bpb_spt:        dw 18
bpb_heads:      dw 2
bpb_hidden:     dd 0
bpb_total32:    dd 0
bs_drive:       db 0
                db 0
                db 0x29
                dd 0
                db 'LIONSDOS   '
bs_fstype:      db 'FAT12   '

%define V(x)    bp + (x) - 0x7C00
; Variables live just below the sector, the stack below those.
%define fatlba  bp - 4
%define datalba bp - 8
%define fatwin  bp - 10         ; FAT sector currently in BUF, FFFF = none

start:
        cli
        cld
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     bp, 0x7C00
        lea     sp, [bp - 10]
        sti
        mov     [V(bs_drive)], dl
        dec     ax
        mov     [fatwin], ax

        ; first FAT sector = hidden + reserved
        xor     dx, dx
        mov     ax, [V(bpb_reserved)]
        add     ax, [V(bpb_hidden)]
        adc     dx, [V(bpb_hidden) + 2]
        mov     [fatlba], ax
        mov     [fatlba + 2], dx

        ; root directory = first FAT sector + FATs * sectors per FAT
        xchg    ax, bx
        mov     cx, dx
        mov     al, [V(bpb_fats)]
        cbw
        mul     word [V(bpb_spf)]
        add     ax, bx
        adc     dx, cx

        ; data area = root directory + its length
        mov     si, [V(bpb_rootents)]
        or      si, si                  ; (none: no kernel either)
        jz      missing
        mov     bx, si
        mov     cl, 4
        shr     bx, cl
        add     bx, ax
        mov     [datalba], bx
        mov     bx, dx
        adc     bx, 0
        mov     [datalba + 2], bx

        ; look for the kernel, 16 entries per sector
next_dirsec:
        mov     bx, BUF
        call    read
        mov     di, bx
next_entry:
        push    si
        push    di
        mov     si, filename
        mov     cx, 11
        repe    cmpsb
        pop     di
        pop     si
        jne     no_match
        test    byte [di + 11], 0x18    ; skip volume labels, directories
        jz      found
no_match:
        dec     si
        jz      missing
        add     di, 32
        cmp     di, BUF + 512
        jb      next_entry
        jmp     next_dirsec

found:
        mov     si, [di + 26]           ; SI = current cluster
        cmp     si, 2                   ; (none: an empty file)
        jb      missing
        mov     di, KERNEL_SEG          ; DI = load segment

next_cluster:
        mov     ax, si
        dec     ax
        dec     ax
        xor     cx, cx
        mov     cl, [V(bpb_spc)]
        mul     cx
        add     ax, [datalba]
        adc     dx, [datalba + 2]
next_sector:
        mov     es, di
        xor     bx, bx
        call    read
        add     di, 0x20
        loop    next_sector
        mov     es, cx                  ; ES = 0 again

        ; FAT offset in bytes = cluster * 3 / 2 or cluster * 4 / 2
        mov     cl, 3
        cmp     byte [V(bs_fstype) + 4], '6'
        jne     .fat12
        inc     cx
.fat12: mov     ax, si
        mul     cx
        shr     dx, 1
        rcr     ax, 1
        mov     bx, 512
        div     bx                      ; AX = FAT sector, DX = offset
        push    dx
        cmp     ax, [fatwin]            ; only go back to the FAT if needed
        je      .cached
        mov     [fatwin], ax
        xor     dx, dx
        add     ax, [fatlba]
        adc     dx, [fatlba + 2]
        mov     bx, BUF
        call    read                    ; FAT12 entries may straddle two
        mov     bh, (BUF + 512) >> 8    ; sectors, so always keep a pair
        call    read
.cached:
        pop     bx
        mov     ax, [bx + BUF]
        cmp     cl, 4
        je      .have16
        shr     si, 1
        jnc     .even
        mov     cl, 4
        shr     ax, cl
.even:  and     ah, 0x0F
        cmp     ax, 0x0FF8              ; make a FAT12 end mark look like
        jb      .have16                 ; a FAT16 one
        mov     ah, 0xFF
.have16:
        xchg    ax, si
        cmp     si, 0xFFF8
        jae     .done
        cmp     si, 2
        jae     next_cluster
        jmp     short disk_error        ; free cluster in the chain
.done:
        mov     dl, [V(bs_drive)]
        jmp     KERNEL_SEG:0

; Read sector DX:AX to ES:BX, then advance DX:AX. Keeps all else.
read:
        push    ax
        push    dx
        push    cx
        push    si
        push    bx
        mov     cx, ax
        mov     bx, dx
        mov     ax, [V(bpb_spt)]
        mul     word [V(bpb_heads)]
        xchg    ax, bx
        xchg    ax, dx                  ; DX = high word
        xchg    ax, cx                  ; AX = low word
        div     bx                      ; AX = cylinder, DX = rest
        xchg    ax, cx
        xchg    ax, dx
        div     byte [V(bpb_spt)]       ; AL = head, AH = sector - 1
        mov     dh, al
        mov     dl, [V(bs_drive)]
        xchg    ch, cl
        ror     cl, 1
        ror     cl, 1
        inc     ah
        or      cl, ah
        pop     bx
        mov     si, 4                   ; floppies need time to spin up
.retry: mov     ax, 0x0201
        int     0x13
        jnc     .ok
        xor     ax, ax
        int     0x13
        dec     si
        jnz     .retry
        jmp     short disk_error
.ok:    pop     si
        pop     cx
        pop     dx
        pop     ax
        add     ax, 1
        adc     dx, 0
        ret

missing:
        mov     si, msg_missing
        jmp     short fail
disk_error:
        mov     si, msg_disk
fail:                                   ; DS is always 0 here
.next:  lodsb
        or      al, al
        jz      .wait
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        jmp     .next
.wait:  xor     ax, ax                  ; wait for a key, then reboot
        int     0x16
        int     0x19

msg_disk:       db 'Disk error', 0
msg_missing:    db 'No '
filename:       db 'LIONSDOSSYS', 0

code_end:
        times 510 - ($ - $$) db 0
        dw      0xAA55
