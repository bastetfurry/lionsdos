; SPDX-License-Identifier: GPL-3.0-only
; EMM386.KMD: a V86 monitor for a 386 or later, in place of EMM386.EXE, with
; upper memory and EMS. A kernel module (docs/MODULES.md), after XMS.KMD, as
; EMM386 comes after HIMEM:
;
;   MODULE=EMM386.KMD [KB] [RAM | NOEMS] [FRAME=seg] [I=from-to] [X=from-to]
;                     [H=handles]
;   LOADMOD /U EMM386       leaves V86 mode again (as EMM386 OFF)
;
; As with MS-DOS 5's EMM386: KB of EMS (256), 16 to 4080; RAM: upper memory
; too, NOEMS: upper memory instead of EMS. FRAME: the page frame's segment,
; else the first free 64 KB from C000h. I and X: segments for upper memory
; and the frame that are free (I) or not (X) where it would think otherwise.
; H: EMS handles, 2 to 255 (64).
;
; Below 1 MB stays only what is here up to stub_end: INT 15h, the way back
; to real mode, XMS's upper memory blocks; with EMS also the EMS core
; (emscore.inc) and its tables. The monitor itself, its tables and stack are
; in an extended memory block from XMS.KMD, seen at linear address MON
; (110000h); its code and data selectors have their base there minus
; pm_start, so that its labels are its offsets. The page tables map the
; first 1 MB and 64 KB one to one for V86 mode, but for upper memory and the
; page frame's windows, which show pages of a second block, the pool; the
; HMA shows the bottom of memory instead while A20 is off: A20 stays on for
; the monitor, and what programs do to switch it (port 92h, the keyboard
; controller's output port, so also the BIOS's INT 15h AX=24xxh) is trapped
; and done in the page tables.
;
; Every interrupt from V86 mode comes to the monitor (IOPL 3: CLI, STI,
; PUSHF, POPF and IRET run as they are) and goes on to the vector in the
; real-mode table. Exceptions 8 to 0Eh and the IRQs on the same vectors are
; told apart by the stack: only an exception leaves an error code. A general
; protection fault is a trapped port, a HLT, a breakpoint (a HLT here, where
; the monitor does INT 15h AH=87h, an EMS window and the way back) or a
; privileged instruction, which ends with a message.
;
; DMA: the two 8237s' ports are trapped. What a program writes to a
; channel's address, count and page is kept, and given to the controller
; when the channel is unmasked, through the page tables: memory that is not
; where V86 mode sees it (upper memory, EMS) gets its physical address, and
; where that is not one piece, or crosses 64 KB, the transfer goes through a
; buffer of 16 KB in the pool, copied back when the transfer is done.
;
; VDS (INT 4Bh AH=81h) gives drivers of controllers that do their own DMA
; the physical addresses, and a buffer of 16 KB of its own.
;
; VCPI 1.0 gives DOS extenders (DOS/4GW) protected mode and memory of their
; own, see there. Windows in 386 enhanced mode takes the processor over and
; gives it back, see "Windows".
        cpu     386
        org     0

%include "kmd.inc"
%include "xmscore.inc"

        kmd     'EMM386', init, exit, dev

MON     equ     0x110000                ; the monitor's linear address
WIN_SRC equ     0x380000                ; windows for INT 15h AH=87h, 17
WIN_DST equ     0x3A0000                ; pages each
WIN_DMA equ     0x3C0000                ; the DMA buffer, 4 pages, and
WIN_VDS equ     0x3C4000                ; VDS's
DMABUF  equ     0x4000
S_CODE  equ     0x08                    ; selectors
S_DATA  equ     0x10                    ;   the monitor's, base MON - pm_start
S_FLAT  equ     0x18                    ;   all memory as V86 mode sees it
S_TSS   equ     0x20
S_CODE16 equ    0x28                    ;   here, for the way back
S_DATA16 equ    0x30                    ;   base 0, 64 KB, for real mode
VM      equ     0x20000                 ; EFLAGS
IOPL3   equ     0x3000
UPAGES  equ     80                      ; 4 KB pages from A000h to EFFFh
UMBS    equ     8                       ; upper memory blocks at most

; ---- what stays below 1 MB --------------------------------------------------

old15:  dd      0
xms:    dd      0                       ; XMS.KMD's entry
xmsgo:  dd      0                       ; and behind its hook
xorig:  db      0, 0, 0, 0, 0           ; its first 5 bytes
handle: dw      0                       ; the monitor's block
hpool:  dw      0                       ; the pool's
flags:  db      F_EMS                   ; F_EMS, F_UMB
a20off: db      0                       ; 1: A20 was off when it ended
F_EMS   equ     1
F_UMB   equ     2
; V86 mode is entered with these and left with them (the way back)
sv_ip:  dw      0
sv_cs:  dw      0
sv_fl:  dw      0
sv_sp:  dw      0
sv_ss:  dw      0
sv_ds:  dw      0
sv_es:  dw      0
sv_fs:  dw      0
sv_gs:  dw      0
ivt:    dw      0x3FF                   ; the real-mode interrupt table
        dd      0
w_phys: dd      0                       ; upper memory's pages, for UMB30.386
umbt:   times UMBS * 5 db 0             ; upper blocks: segment, paragraphs,
umbend: dw      umbt                    ; 1 if given; behind the last
; Windows
w_gdtr: dw      7 * 8 - 1               ; to enter V86 mode again
        dd      MON + R_GDT
w_idtr: dw      256 * 8 - 1
        dd      MON + R_IDT
w_cr3:  dd      0
w_imp:  dd      0                       ; the import structure's address
w_67:   dw      ndev.int67 - ndev, 0    ; INT 67h: the device's segment
w_old67: dd     0                       ; without EMS: what was there
w_dev:  dw      ndev                    ; the device: EMS's, or ndev
w_2f:   dd      0                       ; INT 2Fh's vector
w_name: db      'Q'                     ; the device's letter without Windows
w_ver:  dw      0                       ; Windows' version, 0300h is 3.0
w_out:  db      0                       ; 1: Windows has the processor

int15:  cmp     ah, 0x87                ; moves: the monitor's
        je      bp_move
        cmp     ah, 0x89                ; into protected mode: not here
        je      .no
        jmp     far [cs:old15]
.no:    mov     ah, 0x86
        stc
        retf    2
bp_move:
        hlt                             ; the monitor: AH and carry set
        retf    2                       ; (Windows has its own INT 15h)

bp_off: hlt                             ; the monitor goes to rm16, which
        ret                             ; comes back here in real mode

rm16:   mov     ax, S_DATA16            ; still protected mode, 16 bits
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     eax, cr0
        and     eax, 0x7FFFFFFE         ; no paging, no protection
        mov     cr0, eax
        db      0xEA                    ; jmp far rmseg:rm_real
        dw      rm_real
rmseg:  dw      0
rm_real:
        lidt    [cs:ivt]
        mov     ss, [cs:sv_ss]
        mov     sp, [cs:sv_sp]
        mov     ds, [cs:sv_ds]
        mov     es, [cs:sv_es]
        mov     fs, [cs:sv_fs]
        mov     gs, [cs:sv_gs]
        push    word [cs:sv_fl]
        push    word [cs:sv_cs]
        push    word [cs:sv_ip]
        iret

; ---- Windows in 386 enhanced mode ------------------------------------------------
;
; As it starts it says so with INT 2Fh AX=1605h and gets the address of
; w_switch, which it calls to leave V86 mode (AX = 0), and to enter it again
; when it ends (AX = 1), then comes AX=1606h. In between it has the memory as
; the import structure says (winimp, below), whose address it asks of the
; device EMMXXXX0. With NOEMS there is only EMMQXXX0, which no program looks
; for, but as long as Windows runs. Standard mode uses VCPI: no EMMXXXX0
; then, as with EMM386.EXE.
;
; The monitor sends INT 2Fh with these two here instead of to its vector, so
; whoever has INT 2Fh is behind it, and nothing is hooked.

w_int2f:
        push    ax
        mov     [cs:w_ver], di
        pushf
        call    far [cs:w_2f]
        pop     ax
        push    ax
        push    di
        mov     di, [cs:w_dev]
        mov     ah, [cs:w_name]
        cmp     al, 5
        jne     .name                   ; 1606h: as it was
        or      cx, cx                  ; somebody refused
        jnz     .iret
        mov     ah, 'Q'
        test    dl, 1
        jnz     .name
        mov     ax, ds                  ; another callback already?
        or      ax, si
        mov     cl, 1
        jnz     .iret
        push    cs
        pop     ds
        test    byte [flags], F_UMB
        jz      .give
        cmp     word [w_ver], 0x030A    ; Windows 3.0 has no upper memory
        jae     .give                   ; without UMB30.386, a virtual device
        mov     [w_sis + 2], bx         ; driver: it is to load it
        mov     [w_sis + 4], es
        push    dx
        mov     dx, w_file              ; there?
        mov     ax, 0x3D00
        int     0x21
        jnc     .there
        mov     dx, m_nofile
        mov     ah, 9
        int     0x21
        pop     dx
        xor     si, si
        mov     ds, si
        jmp     .iret                   ; (CL = 1: refused)
.there: mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        pop     dx
        push    cs
        pop     es
        mov     bx, w_sis
.give:  mov     cl, 0
        mov     si, w_switch
        mov     ah, 'X'
.name:  mov     [cs:di + 10 + 3], ah
.iret:  pop     di
        pop     ax
        iret

; far: AX = 0 to real mode, 1 to V86 mode. Interrupts are off and stay so.
w_switch:
        pushf
        pushad
        push    ds
        push    es
        push    fs
        push    gs
        push    cs
        pop     ds
        or      ax, ax
        jnz     .on
        cmp     byte [w_out], 0
        jne     .done
bp_win: hlt                             ; the monitor writes the import
        mov     byte [w_out], 1         ; structure and goes to rm16
        cmp     byte [a20off], 0        ; A20 as programs had it
        je      w_switch.done
        mov     ah, 5
        call    far [xms]
        jmp     short w_switch.off
w_switch.on:
        cmp     byte [w_out], 0
        je      w_switch.done
        mov     ah, 5                   ; A20 on for the monitor
        call    far [xms]
        call    enterv86
        mov     byte [w_out], 0
w_switch.off:
        mov     ah, 6
        call    far [xms]
w_switch.done:
        pop     gs
        pop     fs
        pop     es
        pop     ds
        popad
        popf
        clc
        retf

; From real mode into V86 mode, interrupts as they are; DS = CS
enterv86:
        pushf
        pop     word [sv_fl]
        cli
        pop     word [sv_ip]
        mov     [sv_ss], ss
        mov     [sv_sp], sp
        mov     [sv_ds], ds
        mov     [sv_es], es
        mov     [sv_fs], fs
        mov     [sv_gs], gs
        mov     [sv_cs], cs
        mov     eax, [w_cr3]
        mov     cr3, eax
        o32 lgdt [w_gdtr]
        o32 lidt [w_idtr]
        mov     eax, cr0
        or      eax, 0x80000001         ; protection and paging
        mov     cr0, eax
        jmp     dword S_CODE:pm_enter

; the device's strategy routine: IOCTL read of 6 bytes, the first 1: the
; import structure's address and its version
w_strat:
        mov     word [es:bx + 3], 0x0100
        cmp     byte [es:bx + 2], 3
        jne     .ret
        push    eax
        push    di
        push    es
        cmp     word [es:bx + 18], 6
        jb      .bad
        les     di, [es:bx + 14]
        cmp     byte [es:di], 1
        jne     .bad
        mov     eax, [cs:w_imp]
        mov     [es:di], eax
        mov     ax, 0x0B01              ; 1.11
        cmp     word [cs:w_ver], 0x030A
        jae     .v
        mov     ah, 0                   ; 1.00 for Windows 3.0
.v:     mov     [es:di + 4], ax
        pop     es
        jmp     short .pop
.bad:   pop     es
        mov     word [es:bx + 3], 0x8103
.pop:   pop     di
        pop     eax
.ret:   retf

; XMS 10h to 12h: upper memory blocks; the rest goes on to XMS.KMD
xmshook:
        cmp     ah, 0x10
        je      .req
        cmp     ah, 0x11
        je      .rel
        cmp     ah, 0x12
        je      .none
        jmp     far [cs:xmsgo]
.none:  xor     ax, ax                  ; 12h, a block's size: not here
        mov     bl, 0x80
        retf
.req:   push    si                      ; DX paragraphs: the first free
        push    di                      ; block as large
        mov     si, umbt
        xor     di, di                  ; (the largest free one)
.look:  cmp     si, [cs:umbend]
        jae     .small
        cmp     byte [cs:si + 4], 0
        jne     .next
        mov     bx, [cs:si + 2]
        cmp     bx, dx
        jae     .take
        cmp     bx, di
        jbe     .next
        mov     di, bx
.next:  add     si, 5
        jmp     .look
.take:  mov     byte [cs:si + 4], 1
        mov     dx, bx
        mov     bx, [cs:si]
        mov     ax, 1
        jmp     short .ret
.small: mov     dx, di
        mov     bl, 0xB0                ; a smaller one is free
        or      di, di
        jnz     .fail
        mov     bl, 0xB1                ; none
.fail:  xor     ax, ax
.ret:   pop     di
        pop     si
        retf
.rel:   push    si                      ; DX = a block's segment: free again
        mov     si, umbt
.find:  cmp     si, [cs:umbend]
        jae     .bad
        cmp     dx, [cs:si]
        je      .found
        add     si, 5
        jmp     .find
.found: cmp     byte [cs:si + 4], 0
        je      .bad
        mov     byte [cs:si + 4], 0
        pop     si
        mov     ax, 1
        retf
.bad:   pop     si
        xor     ax, ax
        mov     bl, 0xB2
        retf

; ---- unloading: EMM386 OFF ----------------------------------------------------

exit:   mov     ax, 0x3515              ; nothing changes until all is right
        int     0x21
        mov     dx, m_hook15
        cmp     bx, int15
        jne     .no
        mov     ax, es
        mov     bx, cs
        cmp     ax, bx
        jne     .no
        mov     ax, 0xDEFF              ; a DOS extender at work
        int     0x67
        mov     dx, m_vcpi
        or      bx, bx
        jnz     .no
        test    byte [flags], F_UMB
        jz      .ems
        mov     dx, m_umbuse            ; DOS has its upper memory
        mov     si, umbt
.used:  cmp     si, [umbend]
        jae     .hook
        cmp     byte [si + 4], 0
        jne     .no
        add     si, 5
        jmp     .used
.hook:  les     bx, [xms]
        mov     dx, m_hookx
        cmp     byte [es:bx], 0xEA
        jne     .no
        cmp     word [es:bx + 1], xmshook
        jne     .no
        mov     ax, cs
        cmp     [es:bx + 3], ax
        jne     .no
.ems:   test    byte [flags], F_EMS
        jz      .noems
        call    ems_exit                ; INT 67h back, or why not
        jnc     .go
        jmp     .no
.noems: mov     ax, 0x3567
        int     0x21
        mov     dx, m_hooked
        mov     ax, es
        cmp     bx, [w_67]
        jne     .no
        cmp     ax, [w_67 + 2]
        jne     .no
        push    ds
        lds     dx, [w_old67]
        mov     ax, 0x2567
        int     0x21
        pop     ds
.go:    test    byte [flags], F_UMB
        jz      .off
        les     di, [xms]               ; XMS's entry as it was
        mov     si, xorig
        mov     cx, 5
        cli
        rep     movsb
        sti
.off:   call    bp_off                  ; real mode from here on
        push    ds
        lds     dx, [old15]
        mov     ax, 0x2515
        int     0x21
        pop     ds
        cmp     byte [a20off], 0        ; A20 is on: off again, if it was,
        je      .free                   ; as XMS.KMD sees it
        mov     ah, 5
        call    far [xms]
        mov     ah, 6
        call    far [xms]
.free:  mov     dx, [handle]
        call    xfree
        mov     dx, [hpool]
        call    xfree
        clc
        retf
.no:    stc
        retf

; XMS block DX unlocked and freed
xfree:  push    dx
        mov     ah, 0x0D
        call    far [xms]
        pop     dx
        mov     ah, 0x0A
        call    far [xms]
        ret

m_hook15:       db 'EMM386: another program took INT 15h', 0
m_hooked:       db 'EMM386: another program took INT 67h', 0
m_hookx:        db 'EMM386: another program hooked XMS', 0
m_umbuse:       db 'EMM386: its upper memory is in use', 0
m_vcpi:         db 'EMM386: a DOS extender uses it', 0

m_nofile: db    'EMM386: no UMB30.386', 13, 10, '$'
w_sis:  db      3, 0                    ; Windows 3.0's startup information:
        dd      0                       ; the next one's, the driver's file,
        dw      w_file, 0               ; and what it gets
        dw      umbt, 0
        dd      0

        align   16, db 0
ndev:   dd      -1                      ; the device without EMS.
        dw      0xC000
        dw      w_strat, w_strat.ret
        db      'EMMQXXX0'
.int67: mov     ah, 0x84                ; INT 67h has no functions then, but
        iret                            ; VCPI's; Windows wants it in this
                                        ; segment, for the name
w_file: times   80 db 0                 ; UMB30.386's path
stub_end:                               ; NOEMS keeps this, up to the path's
                                        ; end

; ---- EMS, kept only with it ---------------------------------------------------

%define EMS_IOCTL w_strat
%include "emscore.inc"

; window AL shows page CL: the monitor writes the page tables
ems_win:
bp_map: hlt
        ret

tables:                                 ; EMS's tables, over init

; ---- the start, in real mode --------------------------------------------------

init:   mov     dx, m_cpu               ; 8086 code until it knows better
        pushf
        pop     bx
        mov     ax, 0x7000              ; IOPL and NT: a 386 keeps them, a
        push    ax                      ; 286 clears them in real mode, an
        popf                            ; 8086 sets bits 12-15 always
        pushf
        pop     ax
        push    bx
        popf
        and     ax, 0xF000
        cmp     ax, 0x7000
        je      .386
        stc                             ; (a short jump: 8086 code)
        retf
.386:   push    si
        push    ds
        push    es
        mov     si, di                  ; our file's full path: UMB30.386 is
        push    es                      ; next to it
        push    ds
        pop     es
        pop     ds
        mov     di, buf
        mov     ah, 0x60
        int     0x21
        push    es
        pop     ds
        mov     si, buf
        mov     di, w_file
        mov     bx, di
.path:  lodsb
        stosb
        cmp     al, '\'
        jne     .pnext
        mov     bx, di
.pnext: or      al, al
        jnz     .path
        mov     di, bx
        mov     si, m_umb30
        mov     cx, 10
        rep     movsb
        mov     [fileend], di
        pop     es
        pop     ds
        pop     si
        call    args
        jc      .fail
        smsw    ax
        mov     dx, m_pm
        test    al, 1
        jnz     .fail
        mov     ax, 0x4300
        int     0x2F
        mov     dx, m_xms
        cmp     al, 0x80
        jne     .fail
        push    es
        mov     ax, 0x4310
        int     0x2F
        mov     [xms], bx
        mov     [xms + 2], es
        pop     es
        call    scan
        call    layout
        jc      .fail
        mov     dx, (R_SIZE + 4096 + 1023) / 1024
        call    xalloc                  ; the monitor's block
        jc      .fail
        mov     [handle], dx
        add     eax, 4095
        and     eax, ~4095
        mov     [phys], eax
        sub     eax, ebx
        mov     [off0], eax             ; the monitor in the block
        mov     dx, [poolkb]
        call    xalloc                  ; the pool's: the DMA buffer, upper
        jc      .free                   ; memory, EMS, 16 KB aligned
        mov     [hpool], dx
        add     eax, 0x3FFF
        and     eax, ~0x3FFF
        mov     [b_phys], eax
        add     eax, 2 * DMABUF
        mov     [umbphys], eax
        movzx   ecx, word [umbkb]
        add     ecx, 15
        and     cl, ~15
        shl     ecx, 10
        add     eax, ecx
        mov     [ems_phys], eax
        movzx   eax, word [frame]
        shl     eax, 4
        mov     [frame_lin], eax
        xor     eax, eax
        mov     ax, cs
        shl     eax, 4
        mov     [stublin], eax
        mov     [rmseg], cs
        call    a20test
        mov     [a20v], al
        call    xmscore
        call    tables_
        jc      .free
        mov     ah, 5                   ; A20 on for the monitor (and off
        call    far [xms]               ; again in V86 mode, below)
        mov     ax, 0x3515
        int     0x21
        mov     [old15], bx
        mov     [old15 + 2], es
        push    ds
        pop     es
        mov     dx, int15
        mov     ax, 0x2515
        int     0x21
        test    byte [flags], F_UMB
        jz      .ems
        les     di, [xms]               ; XMS's entry hooked, as the
        mov     eax, [es:di]            ; specification wants it
        mov     [xorig], eax
        mov     al, [es:di + 4]
        mov     [xorig + 4], al
        lea     ax, [di + 5]
        mov     [xmsgo], ax
        mov     [xmsgo + 2], es
        cli
        mov     byte [es:di], 0xEA
        mov     word [es:di + 1], xmshook
        mov     [es:di + 3], cs
        sti
        push    ds
        pop     es
.ems:   test    byte [flags], F_EMS
        jz      .no67
        mov     ax, 0x3567
        int     0x21
        mov     [old67], bx
        mov     [old67 + 2], es
        mov     [mseg], cs
        push    ds
        mov     ax, cs
        mov     [w_dev], word dev
        mov     byte [w_name], 'X'
        add     ax, (dev - $$) / 16
        mov     word [w_67], entry - dev
        mov     [w_67 + 2], ax
        mov     ds, ax
        mov     dx, entry - dev
        mov     ax, 0x2567
        int     0x21
        pop     ds
        push    ds
        pop     es
        jmp     .v86go
.no67:  mov     ax, 0x3567
        int     0x21
        mov     [w_old67], bx
        mov     [w_old67 + 2], es
        push    ds
        pop     es
        mov     ax, cs
        add     ax, (ndev - $$) / 16
        mov     [w_67 + 2], ax
        push    ds
        mov     ds, ax
        mov     dx, ndev.int67 - ndev
        mov     ax, 0x2567
        int     0x21
        pop     ds
.v86go: mov     eax, [phys]
        add     eax, R_PD
        mov     [w_cr3], eax
        mov     eax, [b_phys]
        mov     [w_imp], eax
        mov     eax, [umbphys]
        mov     [w_phys], eax
        mov     [w_sis + 8], cs
        mov     [w_sis + 12], cs
        call    enterv86
        mov     ah, 6                   ; V86 mode: A20 back as it was
        call    far [xms]
        mov     di, buf                 ; VCPI's reserve: its first block,
        mov     cx, [keep]              ; which stays that large
        jcxz    .banner
.keep:  mov     ax, 0xDE04
        int     0x67
        or      ah, ah
        jnz     .kept
        mov     [di], edx
        add     di, 4
        loop    .keep
.kept:  cmp     di, buf
        je      .banner
        sub     di, 4
        mov     edx, [di]
        mov     ax, 0xDE05
        int     0x67
        jmp     .kept
.banner:
        call    banner
        test    byte [flags], F_EMS
        jz      .noems
        jmp     ems_ready               ; the tables, over this
.noems: mov     word [KMD.dev], ndev    ; no EMMXXXX0 then
        mov     ax, [fileend]
        clc
        retf
.free:  mov     dx, [hpool]
        or      dx, dx
        jz      .free2
        call    xfree
.free2: mov     dx, [handle]
        call    xfree
.mem:   mov     dx, m_mem
.fail:  stc
        retf

; An XMS block of DX KB, locked: DX = its handle, EAX = EBX = where it is;
; carry if not
xalloc: mov     ah, 9
        call    far [xms]
        or      ax, ax
        jz      .no
        push    dx
        mov     ah, 0x0C
        call    far [xms]
        pop     cx
        or      ax, ax                  ; AX = 1: locked
        jz      .free
        shl     edx, 16                 ; where it is: DX:BX
        mov     dx, bx
        mov     eax, edx
        mov     ebx, edx
        mov     dx, cx
        clc
        ret
.free:  mov     dx, cx
        mov     ah, 0x0A
        call    far [xms]
.no:    mov     dx, m_mem
        stc
        ret

; XMS.KMD's table of blocks, which VCPI's pages come from: [x_phys] = its
; core, 0 if the XMS driver is another one. And what else VCPI wants to know.
xmscore:
        mov     eax, [phys]
        add     eax, R_PD
        mov     [v_cr3], eax
        mov     ah, 5                   ; A20: the core may be in the HMA
        call    far [xms]
        push    es
        les     bx, [xms]
        cmp     dword [es:bx], 0x909003EB       ; its entry
        jne     .out
        les     bx, [es:bx - 7]         ; the core, see xms.asm
        cmp     byte [es:bx], 0xE9
        jne     .out
        mov     ax, [es:bx + CORE.hend]
        mov     cx, [es:bx + CORE.handles]
        sub     ax, cx
        cmp     ax, HANDLES * H_size
        jne     .out
        sub     cx, bx                  ; from the core's start
        movzx   ecx, cx
        mov     [x_first], ecx
        movzx   eax, word [es:bx + CORE.poolkb]
        mov     [x_poolkb], eax
        movzx   ecx, word [es:bx + CORE.pool]
        mov     [x_pool], ecx
        add     eax, ecx                ; the highest page
        shr     eax, 2
        dec     eax
        shl     eax, 12
        mov     [v_max], eax
        shr     ecx, 12                 ; its reserve: 8 pages, and one for
        add     ecx, 8                  ; each 4 MB
        mov     [keep], cx
        shl     ecx, 2
        mov     [v_keep], cx
        xor     eax, eax
        mov     ax, es
        shl     eax, 4
        movzx   ebx, bx
        add     eax, ebx
        mov     [x_phys], eax
.out:   pop     es
        mov     ah, 6
        call    far [xms]
        ret

; ---- the arguments -------------------------------------------------------------

; ES:SI: carry and DX = the usage if wrong
args:
.next:  mov     al, [es:si]
        inc     si
        cmp     al, ' '
        je      .next
        cmp     al, 9
        je      .next
        or      al, al
        jz      .ok
        dec     si
        cmp     al, '0'
        jb      .word
        cmp     al, '9'
        ja      .word
        mov     ebx, 10                 ; KB of EMS
        call    number
        jc      .bad
        cmp     ax, 16
        jb      .bad
        cmp     ax, MAXP * 16
        ja      .bad
        mov     [emskb], ax
        jmp     .end
.word:  mov     di, k_ram
        call    keyword
        jc      .noems
        or      byte [flags], F_UMB
        jmp     .end
.noems: mov     di, k_noems
        call    keyword
        jc      .frame
        and     byte [flags], ~F_EMS
        or      byte [flags], F_UMB
        jmp     .end
.frame: mov     di, k_frame
        call    keyword
        jc      .hand
        mov     ebx, 16
        call    number
        jc      .bad
        test    ax, 0x03FF
        jnz     .bad
        cmp     ax, 0xA000
        jb      .bad
        cmp     ax, 0xE000
        ja      .bad
        mov     [frarg], ax
        jmp     .end
.hand:  mov     di, k_hand
        call    keyword
        jc      .incl
        mov     ebx, 10
        call    number
        jc      .bad
        cmp     ax, 2
        jb      .bad
        cmp     ax, MAXP
        ja      .bad
        mov     [nhand], ax
        jmp     .end
.incl:  mov     cl, 1
        mov     di, k_incl
        call    keyword
        jnc     .range
        mov     cl, 0
        mov     di, k_excl
        call    keyword
        jc      .bad
.range: mov     di, [nrng]              ; I= and X=: from-to, kept for scan
        cmp     di, rng + 8 * 5
        jae     .bad
        mov     [di + 4], cl
        mov     ebx, 16
        call    number
        jc      .bad
        mov     [di], ax
        cmp     byte [es:si], '-'
        jne     .bad
        inc     si
        call    number
        jc      .bad
        mov     [di + 2], ax
        cmp     ax, [di]
        jb      .bad
        add     word [nrng], 5
.end:   mov     al, [es:si]             ; a blank or the end next
        cmp     al, ' '
        je      .next
        cmp     al, 9
        je      .next
        or      al, al
        jz      .ok
.bad:   mov     dx, m_usage             ; (number takes DX)
        stc
        ret
.ok:    clc
        ret

; ES:SI = digits in base EBX: AX, SI behind them; carry if none or too large
number: xor     eax, eax
        xor     cx, cx
.digit: mov     dl, [es:si]
        cmp     dl, 'a'
        jb      .upper
        sub     dl, 0x20
.upper: sub     dl, '0'
        cmp     dl, 10
        jb      .value
        sub     dl, 'A' - '0' - 10
        cmp     dl, 10
        jb      .end
.value: cmp     dl, bl
        jae     .end
        movzx   edx, dl
        imul    eax, ebx
        add     eax, edx
        cmp     eax, 0xFFFF
        ja      .bad
        inc     si
        inc     cx
        jmp     .digit
.end:   cmp     cx, 1                   ; (carry: none)
        ret
.bad:   stc
        ret

; DS:DI = a word in upper case (with '=' if it has a value): is it at ES:SI,
; in any case? Then SI behind it; else carry.
keyword:
        push    si
.char:  mov     al, [di]
        or      al, al
        jz      .yes
        mov     ah, [es:si]
        cmp     ah, 'a'
        jb      .cmp
        sub     ah, 0x20
.cmp:   cmp     al, ah
        jne     .no
        inc     di
        inc     si
        jmp     .char
.yes:   cmp     byte [di - 1], '='      ; a word alone: a blank after it
        je      .ok
        mov     al, [es:si]
        cmp     al, ' '
        je      .ok
        cmp     al, 9
        je      .ok
        or      al, al
        jnz     .no
.ok:    pop     ax
        clc
        ret
.no:    pop     si
        stc
        ret

; ---- upper memory --------------------------------------------------------------

; Which 4 KB pages from C000h to EFFFh are free: no ROM there, all the same
; (00h or FFh), 16 KB at a time, E000h to EFFFh only as a whole; then I=
; and X=. As MS-DOS 5's EMM386 finds them.
scan:   push    es
        mov     bx, 0xC000
.even:  mov     es, bx
        xor     di, di
        mov     al, [es:di]
        cmp     al, 0
        je      .test
        cmp     al, 0xFF
        jne     .other
.test:  mov     cx, 4096
        repe    scasb
        jne     .other
        call    upidx
        mov     byte [upage + si], 1
.other: add     bx, 0x100
        cmp     bx, 0xF000
        jb      .even
        mov     bx, 0xC000              ; ROMs, every 2 KB: not their pages
.rom:   mov     es, bx
        cmp     word [es:0], 0xAA55
        jne     .norom
        movzx   ax, byte [es:2]
        shl     ax, 5                   ; 512 bytes each: paragraphs
        jz      .norom
        call    upidx
        mov     cx, ax
        add     cx, 0xFF
        shr     cx, 8                   ; its pages
        add     cx, si
        cmp     cx, UPAGES
        jbe     .clear
        mov     cx, UPAGES
.clear: mov     byte [upage + si], 0
        inc     si
        cmp     si, cx
        jb      .clear
        add     ax, 0x7F
        and     ax, ~0x7F
        add     bx, ax
        jc      .whole
        cmp     bx, 0xF000
        jb      .rom
        jmp     .whole
.norom: add     bx, 0x80
        cmp     bx, 0xF000
        jb      .rom
.whole: mov     si, (0xC000 - 0xA000) >> 8      ; 16 KB at a time
.k16:   mov     cx, 4
        cmp     si, (0xE000 - 0xA000) >> 8      ; E000h: 64 KB
        jne     .all
        mov     cx, 16
.all:   push    cx
        push    si
.one:   cmp     byte [upage + si], 0
        je      .used
        inc     si
        loop    .one
        pop     si
        pop     cx
        jmp     .k16n
.used:  pop     si
        pop     cx
        push    si
.zero:  mov     byte [upage + si], 0
        inc     si
        loop    .zero
        pop     si
        mov     cx, 4
        cmp     si, (0xE000 - 0xA000) >> 8
        jne     .k16n
        mov     cx, 16
.k16n:  add     si, cx
        cmp     si, UPAGES
        jb      .k16
        mov     di, rng                 ; I= first, then X=
        mov     dl, 1
        call    ranges
        mov     di, rng
        mov     dl, 0
        call    ranges
        pop     es
        ret

; BX = a segment from A000h: SI = its page
upidx:  mov     si, bx
        sub     si, 0xA000
        shr     si, 8
        ret

; the ranges of kind DL: their pages DL
ranges: cmp     di, [nrng]
        jae     .ret
        cmp     [di + 4], dl
        jne     .next
        mov     ax, [di]
        mov     cx, [di + 2]
        cmp     cx, 0xA000
        jb      .next
        cmp     ax, 0xF000
        jae     .next
        cmp     ax, 0xA000
        jae     .from
        mov     ax, 0xA000
.from:  cmp     cx, 0xF000
        jb      .to
        mov     cx, 0xEFFF
.to:    mov     bx, ax
        call    upidx
        mov     bx, cx
        mov     cx, si
        call    upidx
        xchg    cx, si
.page:  mov     [upage + si], dl
        inc     si
        cmp     si, cx
        jbe     .page
.next:  add     di, 5
        jmp     ranges
.ret:   ret

; The page frame (pages 2) and the upper blocks (1); the pool's size.
; Carry and DX if no room for the frame.
layout: test    byte [flags], F_EMS
        jz      .umb
        mov     ax, [frarg]
        or      ax, ax
        jnz     .take
        mov     ax, 0xC000              ; 64 KB from C000h, D000h, E000h,
.try64: call    frfree                  ; else from any 16 KB
        jnc     .take
        add     ax, 0x1000
        cmp     ax, 0xE000
        jbe     .try64
        mov     ax, 0xC000
.try16: call    frfree
        jnc     .take
        add     ax, 0x400
        cmp     ax, 0xE000
        jbe     .try16
        mov     dx, m_frame
        stc
        ret
.take:  mov     [frame], ax
        mov     bx, ax
        call    upidx
        mov     cx, 16
.fr:    mov     byte [upage + si], 2
        inc     si
        loop    .fr
        mov     ax, [emskb]
        shr     ax, 4
        mov     [npages], ax
        shl     ax, 1
        add     ax, tables
        mov     [htab], ax
.umb:   xor     si, si                  ; no upper memory: none free
        test    byte [flags], F_UMB
        jnz     .blocks
.none:  cmp     byte [upage + si], 1
        jne     .nn
        mov     byte [upage + si], 0
.nn:    inc     si
        cmp     si, UPAGES
        jb      .none
        jmp     .size
.blocks:
        mov     di, umbt                ; runs of free pages: the blocks
.run:   cmp     si, UPAGES
        jae     .size
        cmp     byte [upage + si], 1
        je      .start
        inc     si
        jmp     .run
.start: cmp     di, umbt + UMBS * 5
        jae     .drop
        mov     ax, si                  ; a paragraph in, one shorter, as
        shl     ax, 8                   ; MS-DOS 5's EMM386 gives them
        add     ax, 0xA001
        mov     [di], ax
        mov     word [di + 2], -1
.grow:  add     word [di + 2], 0x100
        add     word [umbkb], 4
        inc     si
        cmp     si, UPAGES
        jae     .end
        cmp     byte [upage + si], 1
        je      .grow
.end:   mov     byte [di + 4], 0
        add     di, 5
        mov     [umbend], di
        jmp     .run
.drop:  mov     byte [upage + si], 0    ; too many blocks: not this one
        inc     si
        jmp     .run
.size:  mov     ax, [umbkb]             ; the pool: DMA buffer, upper
        add     ax, 15                  ; memory in 16 KB, EMS, and 12 KB
        and     al, ~15                 ; for its alignment
        add     ax, 2 * DMABUF / 1024 + 12
        test    byte [flags], F_EMS
        jz      .pool
        add     ax, [emskb]
.pool:  mov     [poolkb], ax
        clc
        ret

; AX = a segment: carry unless its 64 KB are free
frfree: push    ax
        mov     bx, ax
        call    upidx
        mov     cx, 16
.page:  cmp     byte [upage + si], 1
        jne     .no
        inc     si
        loop    .page
        pop     ax
        clc
        ret
.no:    pop     ax
        stc
        ret

; ---- what it says --------------------------------------------------------------

banner: mov     dx, m_name
        call    say
        test    byte [flags], F_EMS
        jz      .umb
        mov     ax, [npages]
        shl     ax, 4
        call    sayu
        mov     dx, m_ems
        call    say
        mov     ax, [frame]
        call    sayx
        mov     dx, m_h
        call    say
        test    byte [flags], F_UMB
        jz      .crlf
        mov     dx, m_comma
        call    say
.umb:   mov     ax, [umbkb]
        call    sayu
        mov     dx, m_umb
        call    say
.crlf:  mov     dx, m_crlf
say:    mov     ah, 9
        int     0x21
        ret

; AX in decimal, in hexadecimal
sayu:   mov     bx, 10
        jmp     short sayn
sayx:   mov     bx, 16
sayn:   mov     di, num + 6
        mov     byte [di], '$'
.digit: xor     dx, dx
        div     bx
        add     dl, '0'
        cmp     dl, '9'
        jbe     .put
        add     dl, 7
.put:   dec     di
        mov     [di], dl
        or      ax, ax
        jnz     .digit
        mov     dx, di
        jmp     say

; ---- into protected mode --------------------------------------------------------

; AL = 1 if A20 is on: memory does not wrap at 1 MB
a20test:
        push    ds
        push    es
        xor     ax, ax
        mov     ds, ax
        dec     ax
        mov     es, ax
        mov     ax, [0]
        mov     bx, [es:0x10]
        not     word [es:0x10]
        cmp     ax, [0]
        mov     [es:0x10], bx
        mov     al, 1
        je      .out
        dec     al
.out:   pop     es
        pop     ds
        ret

; The monitor into its block: its code and data, then GDT, IDT, TSS and the
; I/O bitmap, the page directory and table. Carry if a move failed.
tables_:
        mov     ecx, pm_end - pm_start
        mov     si, pm_start
        xor     ebx, ebx
        call    put
        jc      .ret
        call    clear                   ; GDT, IDT, TSS, the bitmap's start
        mov     di, buf + 8             ; (0: the null descriptor)
        mov     eax, MON - pm_start
        mov     si, d_code
        call    desc
        mov     eax, MON - pm_start     ; (desc takes EAX apart)
        mov     si, d_data
        call    desc
        xor     eax, eax
        mov     si, d_flat
        call    desc
        mov     eax, MON + R_TSS
        mov     si, d_tss
        call    desc
        mov     eax, [stublin]
        mov     si, d_code16
        call    desc
        xor     eax, eax
        mov     si, d_data16
        call    desc
        mov     di, buf + R_IDT - R_GDT
        mov     ax, gates               ; all 256 to gates, 8 bytes each
        mov     cx, 256
.gate:  mov     [di], ax
        mov     word [di + 2], S_CODE
        mov     word [di + 4], 0xEE00   ; interrupt gate, 32 bits, DPL 3
        mov     word [di + 6], 0
        add     di, 8
        add     ax, 8
        loop    .gate
        mov     di, buf + R_TSS - R_GDT
        mov     dword [di + 4], TOS     ; ESP0
        mov     word [di + 8], S_DATA   ; SS0
        mov     word [di + 102], R_IOPM - R_TSS
        mov     si, trapped             ; the ports the monitor wants
.port:  lodsw
        cmp     ax, 0xFFFF
        je      .ports
        mov     bx, ax
        shr     bx, 3
        and     al, 7
        mov     cl, al
        mov     al, 1
        shl     al, cl
        or      [buf + R_IOPM - R_GDT + bx], al
        jmp     .port
.ports: mov     ecx, 4096
        mov     ebx, R_GDT
        call    putbuf
        jc      .ret
        call    clear                   ; the rest of the bitmap
        mov     ebx, R_GDT + 4096
.rest:  mov     ecx, R_IOPM + 8192
        sub     ecx, ebx
        cmp     ecx, 4096
        jbe     .last
        mov     ecx, 4096
.last:  call    putbuf
        jc      .ret
        add     ebx, ecx
        cmp     ebx, R_IOPM + 8192
        jb      .rest
        mov     word [buf], 0xFFFF      ; the bitmap ends with a byte of FFh
        mov     ecx, 2
        mov     ebx, R_IOPM + 8192
        call    putbuf
        jc      .ret
        call    clear                   ; the page directory
        mov     eax, [phys]
        add     eax, R_PT
        or      al, 7
        mov     [buf], eax
        mov     ecx, 4096
        mov     ebx, R_PD
        call    putbuf
        jc      .ret
        call    clear                   ; the page table: 1 MB and 64 KB
        mov     di, buf                 ; as they are, for V86 mode
        mov     eax, 7
        mov     cx, 272
.map:   mov     [di], eax
        add     di, 4
        add     eax, 4096
        loop    .map
        cmp     byte [a20v], 0
        jne     .umb
        mov     di, buf + 256 * 4       ; A20 off: the HMA wraps
        mov     eax, 7
        mov     cx, 16
.wrap:  mov     [di], eax
        add     di, 4
        add     eax, 4096
        loop    .wrap
.umb:   mov     si, upage               ; upper memory from the pool
        mov     di, buf + (0xA0000 >> 12) * 4
        mov     eax, [umbphys]
        or      al, 7
        mov     cx, UPAGES
.upage: cmp     byte [si], 1
        jne     .unext
        mov     [di], eax
        add     eax, 4096
.unext: inc     si
        add     di, 4
        loop    .upage
        mov     di, buf + (WIN_DMA >> 12) * 4   ; the DMA buffers
        mov     eax, [b_phys]
        or      al, 3
        mov     cx, 2 * DMABUF / 4096
.dma:   mov     [di], eax
        add     di, 4
        add     eax, 4096
        loop    .dma
        mov     di, buf + (MON >> 12) * 4       ; the monitor, its own
        mov     eax, [phys]
        or      al, 3
        mov     cx, R_SIZE / 4096
.own:   mov     [di], eax
        add     di, 4
        add     eax, 4096
        loop    .own
        mov     eax, [x_phys]           ; behind it XMS.KMD's core, two
        and     eax, ~4095              ; pages
        or      al, 3
        mov     [di], eax
        add     eax, 4096
        mov     [di + 4], eax
        mov     ecx, 4096
        mov     ebx, R_PT
        call    putbuf
        jc      .ret
        call    clear                   ; VCPI has no pages yet
        mov     ecx, 4096
        mov     ebx, R_BITS
        call    putbuf
.ret:   ret

clear:  push    ds
        pop     es
        mov     di, buf
        mov     cx, 2048
        xor     ax, ax
        rep     stosw
        ret

; EAX = base, SI = limit (2 bytes), access, flags: a descriptor at DI
desc:   mov     dx, [si]
        mov     [di], dx
        mov     [di + 2], ax
        shr     eax, 16
        mov     [di + 4], al
        mov     dl, [si + 2]
        mov     [di + 5], dl
        mov     dl, [si + 3]
        mov     [di + 6], dl
        mov     [di + 7], ah
        add     di, 8
        ret

; ECX bytes from DS:SI (putbuf: from buf) to the monitor's offset EBX
putbuf: mov     si, buf
put:    push    ebx
        push    ecx
        inc     ecx                     ; XMS moves an even number
        and     cl, 0xFE
        mov     [mv_len], ecx
        mov     word [mv_sh], 0
        mov     [mv_so], si
        mov     [mv_so + 2], ds
        mov     ax, [handle]
        mov     [mv_dh], ax
        add     ebx, [off0]
        mov     [mv_do], ebx
        mov     si, mv_len
        mov     ah, 0x0B
        call    far [xms]
        pop     ecx
        pop     ebx
        cmp     ax, 1
        ret                             ; carry: AX = 0, it failed

;                limit   access flags+limit 16-19
d_code:  db     0xFF, 0xFF, 0x9A, 0xCF
d_data:  db     0xFF, 0xFF, 0x92, 0xCF
d_flat:  db     0xFF, 0xFF, 0x92, 0xCF
d_tss:   dw     R_IOPM + 8192 - R_TSS
         db     0x89, 0x00
d_code16: db    0xFF, 0xFF, 0x9A, 0x00
d_data16: db    0xFF, 0xFF, 0x92, 0x00
; the ports: A20's, the DMA controllers' and their page registers
trapped: dw     0x60, 0x64, 0x92
%assign p 0
%rep 16
        dw      p
%assign p p + 1
%endrep
        dw      0x81, 0x82, 0x83, 0x87, 0x89, 0x8A, 0x8B, 0x8F
%assign p 0xC0
%rep 32
        dw      p
%assign p p + 1
%endrep
        dw      0xFFFF
fileend: dw     0                       ; behind UMB30.386's path
keep:   dw      0                       ; pages of VCPI's reserve
phys:   dd      0                       ; where the monitor is
off0:   dd      0                       ; and there in the block
emskb:  dw      256
umbkb:  dw      0
poolkb: dw      0
frarg:  dw      0                       ; FRAME=
nrng:   dw      rng
rng:    times 8 * 5 db 0                ; I= and X=: from, to, 1 or 0
upage:  times UPAGES db 0               ; 1 free, 2 the frame's
num:    times 7 db 0

k_ram:   db     'RAM', 0
k_noems: db     'NOEMS', 0
k_frame: db     'FRAME=', 0
k_hand:  db     'H=', 0
k_incl:  db     'I=', 0
k_excl:  db     'X=', 0
m_cpu:  db      'EMM386: needs a 386 or later', 0
m_pm:   db      'EMM386: the processor is in protected mode already', 0
m_xms:  db      'EMM386: needs XMS.KMD before it', 0
m_umb30:        db 'UMB30.386', 0
m_mem:  db      'EMM386: not enough extended memory', 0
m_frame: db     'EMM386: no 64 KB free for the page frame (FRAME=, X=, NOEMS)', 0
m_usage: db     'EMM386: [KB] [RAM|NOEMS] [FRAME=] [I=] [X=] [H=]', 0
m_name: db      'EMM386: $'
m_ems:  db      ' KB EMS, page frame at $'
m_h:    db      'h$'
m_comma: db     ', $'
m_umb:  db      ' KB upper memory$'
m_crlf: db      13, 10, '$'

; ---- the monitor, 32 bits, in its block ---------------------------------------

        align   16, db 0
pm_start:
        bits    32

stublin: dd     0                       ; where the part below 1 MB is
frame_lin: dd   0                       ; the page frame
umbphys: dd     0                       ; upper memory's pages, up to
ems_phys: dd    0                       ; EMS's pages
b_phys: dd      0                       ; the DMA buffer, VDS's behind it
b_vds:  db      0                       ; 1: VDS's is in use
d_off:  times 8 db 0                    ; how often VDS switched a channel's
                                        ; translation off
a20v:   db      1                       ; A20 as programs see it: 1 on
kbc:    db      0                       ; the keyboard controller: 1 after
                                        ; D1h (output port next), 2 after D0h
; the DMA channels as programs set them
d_addr: times 8 dw 0
d_count: times 8 dw 0
d_hw:   times 8 dw 0                    ; the address given to the controller
d_page: times 8 db 0
d_mode: times 8 db 0
d_mask: dd      0xFF                    ; bit n: channel n masked
d_ff:   dd      0                       ; bit n: controller n's flip-flop
b_chan: db      0xFF                    ; the channel using the buffer
b_dir:  db      0                       ; its mode's transfer bits
b_lin:  dd      0                       ; the program's memory
b_len:  dd      0
pageports: db   0x87, 0x83, 0x81, 0x82, 0x8F, 0x8B, 0x89, 0x8A
; VCPI
        align   4, db 0
v_cr3:  dd      0                       ; the monitor's page directory
v_max:  dd      0                       ; the highest page there is
v_holes: dd     0                       ; free pages within VCPI's blocks
v_given: dd     0                       ; pages given out
v_res:  dd      0                       ; the reserve: its block, 0 none yet,
v_keep: dw      0                       ; and KB
v_pic1: dw      0x08                    ; the interrupt controllers' vectors
v_pic2: dw      0x70
v_gdtr: dw      7 * 8 - 1
        dd      MON + R_GDT
v_idtr: dw      256 * 8 - 1
        dd      MON + R_IDT
v_eip:  dd      0                       ; where a switch goes on
v_cs:   dd      0
v_esp:  dd      0
v_ss:   dd      0
v_es:   dd      0
v_ds:   dd      0
v_fs:   dd      0
v_gs:   dd      0
x_phys: dd      0                       ; XMS.KMD's core; 0: not there
x_first: dd     0                       ; its handles, from there
x_pool: dd      0                       ; KB of the pool, and where it starts
x_poolkb: dd    0

pm_enter:
        mov     ax, S_DATA
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, TOS
        mov     ax, S_FLAT
        mov     fs, ax
        and     byte [pm_start + R_GDT + S_TSS + 5], ~2 ; (not busy, after
        mov     ax, S_TSS                               ; Windows)
        ltr     ax
        mov     al, 1                   ; A20 is on (AH=6 switches it off)
        call    a20
        or      byte [fs:0x47B], 0x20   ; VDS is there
        mov     ebx, [stublin]
        xor     eax, eax
        mov     ax, [fs:ebx + sv_gs]
        push    eax
        mov     ax, [fs:ebx + sv_fs]
        push    eax
        mov     ax, [fs:ebx + sv_ds]
        push    eax
        mov     ax, [fs:ebx + sv_es]
        push    eax
        mov     ax, [fs:ebx + sv_ss]
        push    eax
        mov     ax, [fs:ebx + sv_sp]
        push    eax
        mov     ax, [fs:ebx + sv_fl]
        and     ax, ~0x7000             ; no NT, IOPL 3
        or      eax, VM | IOPL3 | 2
        push    eax
        xor     eax, eax
        mov     ax, [fs:ebx + sv_cs]
        push    eax
        mov     ax, [fs:ebx + sv_ip]
        push    eax
        iretd

; The frame of an interrupt from V86 mode, at EBP after PUSHAD
F_EDI   equ     0
F_ESI   equ     4
F_EBX   equ     16
F_EDX   equ     20
F_ECX   equ     24
F_EAX   equ     28
F_INT   equ     32
F_EIP   equ     36
F_CS    equ     40
F_EFL   equ     44
F_ESP   equ     48
F_SS    equ     52
F_ES    equ     56
F_DS    equ     60
F_FS    equ     64
F_GS    equ     68

        align   8, db 0x90
gates:
%assign n 0
%rep 256
        db      0x6A, n                 ; push the vector
        jmp     near trap
        nop
%assign n n + 1
%endrep

trap:   cmp     esp, TOS - 44           ; an error code: an exception
        je      .error
        cmp     esp, TOS - 40           ; else from V86 mode: an interrupt
        jne     inside
        pushad
        mov     ebp, esp
        call    segs
        cmp     byte [ebp + F_INT], 0x4B
        je      vds
        cmp     byte [ebp + F_INT], 0x67
        jne     reflect
        cmp     byte [ebp + F_EAX + 1], 0xDE
        je      vcpi
        jmp     reflect
.error: push    eax                     ; the vector over the error code
        mov     eax, [esp + 4]
        mov     [esp + 8], eax
        pop     eax
        add     esp, 4
        pushad
        mov     ebp, esp
        call    segs
        movzx   eax, byte [ebp + F_INT]
        cmp     al, 0x0D
        je      gp
        jmp     panic

segs:   mov     ax, S_DATA
        mov     ds, ax
        mov     es, ax
        mov     ax, S_FLAT
        mov     fs, ax
        cld
        ret

; The interrupt goes on to its vector in V86 mode, as the 8086 would take it
reflect:
        call    dmachk                  ; a transfer through the buffer done?
        movzx   ebx, byte [ebp + F_INT]
        mov     eax, [fs:ebx * 4]       ; the vector
        cmp     bl, 0x2F
        jne     .to
        mov     ecx, [ebp + F_EAX]      ; Windows starts or ends: first here
        sub     cx, 0x1605
        cmp     cx, 1
        ja      .to
        mov     ecx, [stublin]
        mov     [fs:ecx + w_2f], eax
        mov     eax, ecx
        shl     eax, 12
        mov     ax, w_int2f
.to:
        movzx   ecx, word [ebp + F_SS]
        shl     ecx, 4
        movzx   edx, word [ebp + F_ESP]
        sub     dx, 6
        mov     [ebp + F_ESP], edx
        add     ecx, edx
        mov     dx, [ebp + F_EIP]
        mov     [fs:ecx], dx
        mov     dx, [ebp + F_CS]
        mov     [fs:ecx + 2], dx
        mov     dx, [ebp + F_EFL]
        mov     [fs:ecx + 4], dx
        movzx   edx, ax
        mov     [ebp + F_EIP], edx
        shr     eax, 16
        mov     [ebp + F_CS], eax
        and     dword [ebp + F_EFL], ~0x40300   ; no IF, TF, AC
resume: popad
        add     esp, 4
        iretd

; A general protection fault in V86 mode: what did the instruction want?
gp:     movzx   esi, word [ebp + F_CS]
        shl     esi, 4
        movzx   eax, word [ebp + F_EIP]
        add     esi, eax
        mov     edi, esi                ; its start
        xor     ecx, ecx                ; CL: 1 with 66h, a 32-bit operand
.pref:  mov     al, [fs:esi]
        inc     esi
        cmp     al, 0x66
        jne     .seg
        mov     cl, 1
        jmp     .pref
.seg:   cmp     al, 0x26                ; segments and 67h do not matter here
        je      .pref
        cmp     al, 0x2E
        je      .pref
        cmp     al, 0x36
        je      .pref
        cmp     al, 0x3E
        je      .pref
        cmp     al, 0x64
        je      .pref
        cmp     al, 0x65
        je      .pref
        cmp     al, 0x67
        je      .pref
        cmp     al, 0xF4
        je      halt
        cmp     al, 0x0F
        je      twobyte
        mov     ah, al                  ; IN and OUT: E4-E7, EC-EF
        and     ah, 0xF4
        cmp     ah, 0xE4
        je      io
        jmp     panic

skip:   sub     esi, edi                ; on behind the instruction
        add     [ebp + F_EIP], si
        jmp     resume

halt:   mov     ax, [ebp + F_CS]
        mov     ebx, [stublin]
        shr     ebx, 4
        cmp     ax, bx
        jne     skip                    ; a program's HLT: nothing to wait for
        mov     ax, [ebp + F_EIP]
        cmp     ax, bp_move
        je      move
        cmp     ax, bp_map
        je      mapwin
        cmp     ax, bp_win
        je      win
        cmp     ax, bp_off
        je      off
        jmp     skip

; IN and OUT: the ports of A20 and DMA are done here, the rest goes to the port
io:     movzx   edx, word [ebp + F_EDX]
        test    al, 8
        jnz     .dx
        movzx   edx, byte [fs:esi]      ; a port number in the instruction
        inc     esi
.dx:    mov     ah, al
        test    ah, 1
        jz      .byte
        or      cl, cl
        jnz     .dword
        test    ah, 2                   ; words
        jnz     .outw
        in      ax, dx
        mov     [ebp + F_EAX], ax
        jmp     skip
.outw:  mov     ax, [ebp + F_EAX]
        out     dx, ax
        jmp     skip
.dword: test    ah, 2
        jnz     .outd
        in      eax, dx
        mov     [ebp + F_EAX], eax
        jmp     skip
.outd:  mov     eax, [ebp + F_EAX]
        out     dx, eax
        jmp     skip
.byte:  test    ah, 2
        jnz     .outb
        call    dmain
        jc      .got
        in      al, dx
        call    inport
.got:   mov     [ebp + F_EAX], al
        jmp     skip
.outb:  mov     al, [ebp + F_EAX]
        call    dmaout
        jc      skip
        call    outport
        out     dx, al
        jmp     skip

; AL read from port DX: what programs see of A20
inport: cmp     dx, 0x92
        je      .bit
        cmp     dx, 0x60
        jne     .ret
        cmp     byte [kbc], 2           ; the output port after D0h
        mov     byte [kbc], 0
        jne     .ret
.bit:   and     al, ~2
        mov     ah, [a20v]
        add     ah, ah
        or      al, ah
.ret:   ret

; AL to be written to port DX: A20 from it, and on for the hardware
outport:
        cmp     dx, 0x92
        je      .a20
        cmp     dx, 0x64
        je      .cmd
        cmp     dx, 0x60
        jne     .ret
        cmp     byte [kbc], 1
        mov     byte [kbc], 0
        jne     .ret
.a20:   push    eax
        shr     al, 1
        and     al, 1
        call    a20
        pop     eax
        or      al, 2
.ret:   ret
.cmd:   mov     byte [kbc], 1
        cmp     al, 0xD1
        je      .ret
        mov     byte [kbc], 2
        cmp     al, 0xD0
        je      .ret
        mov     byte [kbc], 0
        cmp     al, 0xDD                ; A20 off and on, on some
        je      .dd
        cmp     al, 0xDF
        jne     .ret
.dd:    push    eax
        and     al, 2
        shr     al, 1
        call    a20
        pop     eax
        mov     al, 0xDF
        ret

; A20 for programs: AL = 1 on, 0 off. Off, the HMA shows the bottom of memory.
a20:    cmp     al, [a20v]
        je      .ret
        mov     [a20v], al
        push    eax
        push    ecx
        push    edi
        mov     edi, T_PT + 256 * 4
        mov     eax, 7
        or      byte [a20v], 0
        jz      .map
        or      eax, 0x100000
.map:   mov     ecx, 16
.page:  mov     [edi], eax
        add     edi, 4
        add     eax, 4096
        loop    .page
        mov     eax, cr3                ; the old pages forgotten
        mov     cr3, eax
        pop     edi
        pop     ecx
        pop     eax
.ret:   ret

; ---- DMA ------------------------------------------------------------------------

; Port DX: carry if not the DMA controllers'. Else EBX = the channel and ECX
; 0 its address, 1 its count, 2 its page; or ECX = 3 and EBX = a controller's
; register, 0-7 the first's (08h-0Fh), 8-15 the second's (D0h-DEh).
dmadec: cmp     edx, 0x10
        jb      .first
        cmp     edx, 0xC0
        jb      .page
        cmp     edx, 0xE0
        jae     .no
        test    dl, 1
        jnz     .no
        lea     ebx, [edx - 0xC0]
        cmp     ebx, 0x10
        jae     .reg2
        mov     ecx, ebx                ; C0h-CEh: channels 4-7, words
        shr     ecx, 1
        and     ecx, 1
        shr     ebx, 2
        add     ebx, 4
        clc
        ret
.reg2:  shr     ebx, 1                  ; D0h-DEh
        mov     ecx, 3
        clc
        ret
.first: mov     ebx, edx
        cmp     ebx, 8
        jae     .reg1
        mov     ecx, ebx
        and     ecx, 1
        shr     ebx, 1
        clc
        ret
.reg1:  sub     ebx, 8
        mov     ecx, 3
        clc
        ret
.page:  mov     ebx, 7
.pp:    cmp     dl, [pageports + ebx]
        je      .pg
        dec     ebx
        jns     .pp
.no:    stc
        ret
.pg:    mov     ecx, 2
        clc
        ret

; IN AL, DX: carry and AL if it is the DMA controllers'
dmain:  push    esi
        push    edi
        push    edx
        call    dmadec
        jc      .no
        call    dmachk
        cmp     ecx, 2
        ja      .no                     ; a register: the controller's
        je      .page
        call    hwword                  ; address or count: where it is now
        or      ecx, ecx
        jnz     .ff
        sub     ax, [d_hw + ebx * 2]    ; the address as the program sees it
        add     ax, [d_addr + ebx * 2]
.ff:    mov     edx, ebx
        shr     edx, 2
        bt      dword [d_ff], edx
        jnc     .low
        mov     al, ah
.low:   btc     dword [d_ff], edx
        jmp     short .yes
.page:  mov     al, [d_page + ebx]
.yes:   stc
        jmp     short .out
.no:    clc
.out:   pop     edx
        pop     edi
        pop     esi
        ret

; OUT DX, AL: carry if done here, else the controller gets it as it is
dmaout: push    eax
        push    esi
        push    edi
        push    edx
        call    dmadec
        jc      .pass
        call    dmachk
        cmp     ecx, 2
        jb      .word
        je      .page
        mov     edi, ebx                ; a register
        and     edi, 7
        mov     esi, ebx
        shr     esi, 3                  ; of this controller
        movzx   ebx, al
        and     ebx, 3
        lea     ebx, [ebx + esi * 4]    ; (the channel, for some)
        cmp     edi, 2
        je      .single
        cmp     edi, 3
        je      .mode
        cmp     edi, 4
        je      .ff
        cmp     edi, 5
        je      .clear
        cmp     edi, 6
        je      .unall
        cmp     edi, 7
        je      .all
        jmp     .pass
.single:
        test    al, 4
        jz      .unmask
        bts     dword [d_mask], ebx
        call    dmachk                  ; masked: a transfer through the
        jmp     .pass                   ; buffer is over
.unmask:
        btr     dword [d_mask], ebx
        call    prog
        jmp     .pass
.mode:  mov     [d_mode + ebx], al
        jmp     .pass
.ff:    btr     dword [d_ff], esi
        jmp     .pass
.clear: btr     dword [d_ff], esi             ; all masked
        mov     al, 0x0F
        jmp     short .all
.unall: mov     al, 0                   ; all unmasked
.all:   mov     ah, 4                   ; each as AL's bits say
        mov     ebx, esi
        shl     ebx, 2
.bit:   shr     al, 1
        jnc     .bitu
        bts     dword [d_mask], ebx
        jmp     short .bitn
.bitu:  btr     dword [d_mask], ebx
        call    prog
.bitn:  inc     ebx
        dec     ah
        jnz     .bit
        call    dmachk
        jmp     .pass
.word:  lea     edi, [d_addr + ebx * 2] ; address or count, a byte of it
        jecxz   .wbyte
        lea     edi, [d_count + ebx * 2]
.wbyte: mov     edx, ebx
        shr     edx, 2
        bt      dword [d_ff], edx
        adc     edi, 0
        mov     [edi], al
        btc     dword [d_ff], edx
        jmp     short .new
.page:  mov     [d_page + ebx], al
.new:   bt      dword [d_mask], ebx           ; unmasked: at once
        jc      .done
        call    prog
.done:  pop     edx
        pop     edi
        pop     esi
        pop     eax
        stc
        ret
.pass:  pop     edx
        pop     edi
        pop     esi
        pop     eax
        clc
        ret

; EBX = a channel, ECX = 0 its address, 1 its count: AX, from the controller
hwword: push    edx
        mov     edx, 0x0C               ; the flip-flop: the low byte first
        cmp     ebx, 4
        jb      .first
        mov     edx, 0xD8
.first: out     dx, al
        lea     edx, [ebx * 2 + ecx]
        cmp     ebx, 4
        jb      .port
        lea     edx, [ebx * 4 + 0xC0 - 16]
        lea     edx, [edx + ecx * 2]
.port:  in      al, dx
        mov     ah, al
        in      al, dx
        xchg    al, ah
        pop     edx
        ret

; Channel EBX to the controller as the program set it, through the page
; tables (and the buffer). Keeps all.
prog:   pushad
        cmp     ebx, 4                  ; the cascade
        je      .ret
        cmp     [b_chan], bl            ; the buffer's: over
        jne     .calc
        call    bdone
.calc:  movzx   eax, word [d_addr + ebx * 2]
        movzx   ecx, word [d_count + ebx * 2]
        inc     ecx
        movzx   edx, byte [d_page + ebx]
        cmp     ebx, 4
        jb      .bytes
        shl     eax, 1                  ; channels 4-7 count words
        shl     ecx, 1
        and     dl, 0xFE
.bytes: shl     edx, 16
        add     eax, edx
        cmp     byte [d_off + ebx], 0   ; VDS: it is physical
        jne     .phys
        call    xlate
.phys:  mov     ebp, eax                ; the physical address
        mov     esi, eax
        mov     edx, 0x0C
        lea     edi, [ebx * 2]
        cmp     ebx, 4
        jb      .write
        mov     edx, 0xD8
        shr     esi, 1
        lea     edi, [ebx * 4 + 0xC0 - 16]
.write: out     dx, al                  ; the flip-flop
        mov     edx, edi
        mov     eax, esi
        mov     [d_hw + ebx * 2], ax
        out     dx, al
        mov     al, ah
        out     dx, al
        inc     edx                     ; the count
        cmp     ebx, 4
        jb      .count
        inc     edx
.count: mov     ax, [d_count + ebx * 2]
        out     dx, al
        mov     al, ah
        out     dx, al
        movzx   edx, byte [pageports + ebx]
        mov     eax, ebp
        shr     eax, 16
        out     dx, al
.ret:   popad
        ret

; EAX = the transfer's start as V86 mode sees it, ECX its bytes, EBX the
; channel: EAX = where the controller is to go
xlate:
%ifdef NODMA
        ret
%endif
        cmp     eax, 0x110000           ; above: physical already
        jae     .ret
        mov     esi, eax
        shr     esi, 12
        mov     edi, [T_PT + esi * 4]
        and     edi, ~0xFFF
        push    edi                     ; its first page
        lea     edx, [eax + ecx - 1]
        shr     edx, 12                 ; its last
.page:  cmp     esi, edx
        je      .whole
        inc     esi
        add     edi, 4096
        cmp     esi, 0x400
        jae     .apart
        push    eax
        mov     eax, [T_PT + esi * 4]
        and     eax, ~0xFFF
        cmp     eax, edi
        pop     eax
        jne     .apart
        jmp     .page
.whole: pop     edi                     ; one piece: there, unless it
        mov     edx, eax                ; crosses 64 KB (128 KB for words)
        and     edx, 0xFFF
        add     edi, edx
        lea     edx, [edi + ecx - 1]
        cmp     edx, 0x1000000
        jae     .buf
        xor     edx, edi
        and     edx, 0xFFFF0000
        cmp     ebx, 4
        jb      .cross
        and     edx, 0xFFFE0000
.cross: or      edx, edx
        jnz     .buf
        mov     eax, edi
.ret:   ret
.apart: pop     edi
        mov     edx, eax
        and     edx, 0xFFF
        add     edi, edx
.buf:   cmp     ecx, DMABUF             ; through the buffer, if it can
        ja      .asis
        cmp     byte [b_chan], 0xFF
        jne     .asis
        test    byte [d_mode + ebx], 0x10       ; not round and round
        jnz     .asis
        mov     [b_chan], bl
        mov     [b_lin], eax
        mov     [b_len], ecx
        mov     dl, [d_mode + ebx]
        and     dl, 0x0C
        mov     [b_dir], dl
        cmp     dl, 0x08                ; from memory: into the buffer now
        jne     .bphys
        push    ds
        push    es
        mov     esi, eax
        mov     edi, WIN_DMA
        mov     ax, S_FLAT
        mov     ds, ax
        mov     es, ax
        rep     movsb
        pop     es
        pop     ds
.bphys: mov     eax, [b_phys]
        ret
.asis:  mov     eax, edi                ; else as well as it goes
        ret

; The buffer's transfer done (its count past 0, or the channel masked):
; into memory, copied to where the program wanted it. Keeps all. Only what
; the controller has moved: a BIOS may write a new address without masking
; the channel first (the 8237 does that itself at the end of a transfer), and
; each byte of it looks like another transfer then, which never runs.
dmachk: cmp     byte [b_chan], 0xFF
        je      .ret
        pushad
        movzx   ebx, byte [b_chan]
        bt      dword [d_mask], ebx
        jc      .done
        mov     ecx, 1
        call    hwword
        cmp     ax, 0xFFFF
        jne     .out
.done:  call    bdone
.out:   popad
.ret:   ret

bdone:  cmp     byte [b_dir], 0x04      ; into memory
        jne     .free
        pushad
        movzx   ebx, byte [b_chan]
        mov     ecx, 1                  ; what is left, less 1
        call    hwword
        inc     ax
        movzx   eax, ax
        cmp     ebx, 4
        jb      .bytes
        add     eax, eax
.bytes: mov     ecx, [b_len]
        sub     ecx, eax
        jbe     .none
        push    ds
        push    es
        mov     esi, WIN_DMA
        mov     edi, [b_lin]
        mov     ax, S_FLAT
        mov     ds, ax
        mov     es, ax
        rep     movsb
        pop     es
        pop     ds
.none:  popad
.free:  mov     byte [b_chan], 0xFF
        ret

; 0Fh: control registers can be read, the rest is the end
twobyte:
        mov     al, [fs:esi]
        inc     esi
        cmp     al, 0x20                ; MOV r32, CRn
        jne     priv
        mov     al, [fs:esi]
        inc     esi
        cmp     al, 0xC0
        jb      priv
        mov     bl, al                  ; the register
        and     ebx, 7
        shr     al, 3
        and     al, 7
        jz      .cr0
        cmp     al, 2
        je      .cr2
        cmp     al, 3
        jne     priv
        mov     eax, cr3
        jmp     .put
.cr2:   mov     eax, cr2
        jmp     .put
.cr0:   mov     eax, cr0
.put:   neg     ebx                     ; PUSHAD: EAX at the top, EDI at 0
        mov     [ebp + F_EAX + ebx * 4], eax
        jmp     skip

priv:   cmp     word [ebp + F_CS], 0xF000       ; the BIOS: Ctrl+Alt+Del,
        je      reset                           ; the restart that follows
        jmp     panic

; EMS: window AL shows page CL (FFh: what is there without it)
mapwin: movzx   eax, byte [ebp + F_EAX]
        and     eax, 3
        shl     eax, 14
        add     eax, [frame_lin]
        mov     edi, eax
        shr     edi, 12
        lea     edi, [T_PT + edi * 4]
        movzx   ecx, byte [ebp + F_ECX]
        cmp     cl, 0xFF
        je      .page
        shl     ecx, 14
        add     ecx, [ems_phys]
        mov     eax, ecx
.page:  or      al, 7
        mov     ecx, 4
.pte:   mov     [edi], eax
        add     edi, 4
        add     eax, 4096
        loop    .pte
        mov     eax, cr3
        mov     cr3, eax
        inc     word [ebp + F_EIP]      ; on behind the HLT
        jmp     resume

; INT 15h AH=87h: CX words, ES:SI the BIOS's descriptors (source at 12h,
; destination at 1Ah). Below 1 MB as V86 mode sees it, above physically.
move:   movzx   esi, word [ebp + F_ES]
        shl     esi, 4
        movzx   eax, word [ebp + F_ESI]
        add     esi, eax
        movzx   ecx, word [ebp + F_ECX]
        cmp     ecx, 0x8000
        ja      .error
        add     ecx, ecx
        push    ecx
        lea     ebx, [esi + 0x10]
        mov     edi, WIN_SRC
        call    window
        push    eax
        lea     ebx, [esi + 0x18]
        mov     edi, WIN_DST
        call    window
        mov     edi, eax
        pop     esi
        pop     ecx
        mov     eax, cr3
        mov     cr3, eax
        push    ds
        push    es
        mov     ax, S_FLAT
        mov     ds, ax
        mov     es, ax
        push    ecx
        shr     ecx, 2
        rep     movsd
        pop     ecx
        and     ecx, 3
        rep     movsb
        pop     es
        pop     ds
        mov     byte [ebp + F_EAX + 1], 0
        and     byte [ebp + F_EFL], ~1
        jmp     .out
.error: mov     byte [ebp + F_EAX + 1], 2
        or      byte [ebp + F_EFL], 1
.out:   inc     word [ebp + F_EIP]      ; on behind the HLT
        jmp     resume

; The descriptor at linear EBX, ECX bytes: EAX = where to copy, through the
; window at EDI if it is above 1 MB
window: mov     al, [fs:ebx + 7]
        shl     eax, 24
        mov     edx, [fs:ebx + 2]
        and     edx, 0xFFFFFF
        or      eax, edx
        cmp     eax, 0x100000
        jae     .phys
        ret
.phys:  push    eax
        push    ecx
        push    edi
        mov     edx, eax                ; the pages, as many as it touches
        and     edx, 4095
        add     ecx, edx
        add     ecx, 4095
        shr     ecx, 12
        and     eax, ~4095
        or      al, 3
        shr     edi, 12
        lea     edi, [T_PT + edi * 4]
        jecxz   .none
.page:  mov     [edi], eax
        add     edi, 4
        add     eax, 4096
        loop    .page
.none:  pop     edi
        pop     ecx
        pop     eax
        and     eax, 4095
        add     eax, edi
        ret

; Back to real mode, where bp_off was called (EMM386 OFF)
off:    cmp     dword [x_phys], 0       ; VCPI's reserve
        je      .stub
        call    xfirst
.block: cmp     byte [esi + H.used], V_BLOCK
        jne     .next
        mov     byte [esi + H.used], 0
.next:  add     esi, H_size
        cmp     esi, edi
        jb      .block
.stub:  mov     ebx, [stublin]
; (Windows, too)
leave_: and     byte [fs:0x47B], ~0x20
        mov     ax, [ebp + F_EIP]
        inc     ax
        mov     [fs:ebx + sv_ip], ax
        mov     ax, [ebp + F_CS]
        mov     [fs:ebx + sv_cs], ax
        mov     ax, [ebp + F_EFL]
        mov     [fs:ebx + sv_fl], ax
        mov     ax, [ebp + F_ESP]
        mov     [fs:ebx + sv_sp], ax
        mov     ax, [ebp + F_SS]
        mov     [fs:ebx + sv_ss], ax
        mov     ax, [ebp + F_DS]
        mov     [fs:ebx + sv_ds], ax
        mov     ax, [ebp + F_ES]
        mov     [fs:ebx + sv_es], ax
        mov     ax, [ebp + F_FS]
        mov     [fs:ebx + sv_fs], ax
        mov     ax, [ebp + F_GS]
        mov     [fs:ebx + sv_gs], ax
        mov     al, [a20v]
        xor     al, 1
        mov     [fs:ebx + a20off], al
        jmp     S_CODE16:rm16

; ---- VDS --------------------------------------------------------------------------
;
; The Virtual DMA Services 1.0 (Microsoft's application note PW0519), INT 4Bh
; AH=81h, for drivers whose controllers do their own DMA, which no trapped
; port shows. ES:DI is a descriptor, struc DDS. Memory never moves, so locking
; it is only asking where it is. Above 1 MB and the HMA linear addresses are
; physical ones. The buffer is not the one of the trapped controllers: a
; driver may keep it, and a diskette be read meanwhile.

struc DDS
.size:  resd 1
.off:   resd 1
.seg:   resw 1
.id:    resw 1                          ; the buffer: 1, or 0 for none
.phys:  resd 1
.avail  equ .phys                       ; scatter/gather: entries there are,
.used   equ .phys + 2                   ; and needed
.list:
endstruc

vds:    cmp     byte [ebp + F_EAX + 1], 0x81
        jne     reflect
        movzx   edi, word [ebp + F_ES]  ; EDI = the descriptor
        shl     edi, 4
        movzx   eax, word [ebp + F_EDI]
        add     edi, eax
        movzx   ebx, byte [ebp + F_EAX]
        mov     edx, [ebp + F_EDX]      ; DX = the flags
        mov     al, 0x0F                ; no such function
        sub     ebx, 2
        jb      .error
        cmp     ebx, 0x0C - 2
        ja      .error
        mov     al, 0x10                ; reserved flags
        test    dx, [d_res + ebx * 2]
        jnz     .error
        call    [d_funcs + ebx * 4]
        jc      .error
        and     byte [ebp + F_EFL], ~1
        jmp     resume
.error: mov     [ebp + F_EAX], al
        or      byte [ebp + F_EFL], 1
        jmp     resume

d_funcs: dd     d_version, d_lock, d_unlock, d_sg, d_ok, d_request, d_release
        dd      d_in, d_out, d_disable, d_enable
d_res:  dw      ~0, ~0x3E, ~2, ~0xC0, ~0xC0, ~2, ~2, ~0, ~0, ~0, ~0

d_version:
        mov     word [ebp + F_EAX], 0x0100
        mov     word [ebp + F_EBX], 'LD'
        mov     word [ebp + F_ECX], 1
        mov     word [ebp + F_ESI], DMABUF >> 16
        mov     word [ebp + F_EDI], DMABUF & 0xFFFF
        mov     word [ebp + F_EDX], 0
d_ok:   clc
        ret

; EAX = the descriptor's region, ECX its bytes
d_region:
        movzx   eax, word [fs:edi + DDS.seg]
        shl     eax, 4
        add     eax, [fs:edi + DDS.off]
        mov     ecx, [fs:edi + DDS.size]
        ret

; ESI = where linear EAX is
d_where:
        mov     esi, eax
        cmp     eax, 0x110000
        jae     .ret
        shr     esi, 12
        mov     esi, [T_PT + esi * 4]
        xor     esi, eax                ; the page's, and the place in it
        and     esi, ~0xFFF
        xor     esi, eax
.ret:   ret

; ESI = where linear EAX is, EDX = how much of ECX bytes is there in one piece
d_span: call    d_where
        push    eax
        push    ebx
        push    esi
        mov     ebx, esi
        mov     edx, eax                ; to the end of the page
        or      edx, ~0xFFF
        neg     edx
.next:  cmp     edx, ecx
        jae     .all
        lea     esi, [eax + edx]        ; from there on all is where it seems
        cmp     esi, 0x110000 + 4096
        jae     .all
        push    eax
        mov     eax, esi
        call    d_where
        pop     eax
        sub     esi, edx
        cmp     esi, ebx
        jne     .ret
        add     edx, 4096
        jmp     .next
.all:   mov     edx, ecx
.ret:   pop     esi
        pop     ebx
        pop     eax
        ret

d_lock: call    d_region
        mov     ebx, edx                ; BL = the flags
        call    d_span
        mov     word [fs:edi + DDS.id], 0
        mov     al, 1                   ; not in one piece
        cmp     edx, ecx
        jb      .no
        test    bl, 0x30                ; crossing 64 KB, 128 KB?
        jz      .ok
        mov     eax, 0x10000
        test    bl, 0x10
        jnz     .border
        add     eax, eax
.border:
        lea     edx, [eax - 1]
        and     edx, esi
        sub     eax, edx                ; so much up to there
        cmp     eax, ecx
        jae     .ok
        mov     edx, eax
        mov     al, 2
.no:    test    bl, 4                   ; the buffer instead?
        jnz     .fail
        call    d_take
        jnc     .buf
.fail:  mov     [fs:edi + DDS.size], edx
        stc
        ret
.ok:    mov     [fs:edi + DDS.phys], esi
.buf:   clc
        ret

d_request:
        mov     ebx, edx
        mov     ecx, [fs:edi + DDS.size]

; The buffer for ECX bytes, with them if BL says so. Carry: AL = the error.
; Keeps EDX
d_take: mov     al, 6
        cmp     byte [b_vds], 0
        jne     .no
        mov     al, 5
        cmp     ecx, DMABUF
        ja      .no
        inc     byte [b_vds]
        mov     word [fs:edi + DDS.id], 1
        mov     eax, [b_phys]
        add     eax, DMABUF
        mov     [fs:edi + DDS.phys], eax
        test    bl, 2
        jz      .ok
        xor     eax, eax
        jmp     d_copyin
.ok:    clc
        ret
.no:    stc
        ret

d_unlock:
        cmp     word [fs:edi + DDS.id], 0
        je      d_ok
        mov     eax, [fs:edi + DDS.phys]
        sub     eax, [b_phys]
        cmp     eax, DMABUF
        jne     d_mine.no
        cmp     word [fs:edi + DDS.id], 1
        jne     d_mine.no
        mov     al, 8                   ; it was not locked
        cmp     byte [b_vds], 0
        je      d_mine.err
d_release:
        call    d_mine
        jc      .ret
        test    dl, 2
        jz      .free
        xor     eax, eax
        call    d_copyout
        jc      .ret
.free:  mov     byte [b_vds], 0
.ret:   ret

; Carry and AL if the descriptor has not our buffer
d_mine: cmp     word [fs:edi + DDS.id], 1
        jne     .no
        cmp     byte [b_vds], 1
        jne     .no
        ret                             ; (no carry: equal)
.no:    mov     al, 0x0A
.err:   stc
        ret

d_in:   call    d_mine
        jc      d_release.ret
        call    d_place
d_copyin:                               ; to the buffer's EAX
        call    d_fits
        jc      d_release.ret
        xchg    esi, edi
        jmp     short d_copy
d_out:  call    d_mine
        jc      d_release.ret
        call    d_place
d_copyout:
        call    d_fits
        jc      d_release.ret
d_copy: push    ds
        push    es
        mov     ax, S_FLAT
        mov     ds, ax
        mov     es, ax
        rep     movsb
        pop     es
        pop     ds
        clc
        ret

d_place:                                ; EAX = BX:CX
        mov     eax, [ebp + F_EBX]
        shl     eax, 16
        mov     ax, [ebp + F_ECX]
        ret

; ESI = the buffer's byte EAX, EDI, ECX = the region; carry and AL if that
; is more than the buffer
d_fits: mov     esi, eax
        call    d_region
        cmp     esi, DMABUF
        ja      .no
        cmp     ecx, DMABUF
        ja      .no
        lea     edi, [esi + ecx]
        cmp     edi, DMABUF
        ja      .no
        mov     edi, eax
        cmp     eax, 0x110000 - DMABUF  ; above: through a window
        jb      .low
        mov     edi, WIN_DST
        call    window.phys
        mov     edi, eax
        mov     eax, cr3
        mov     cr3, eax
.low:   add     esi, WIN_VDS
        clc
        ret
.no:    mov     al, 0x0B
        stc
        ret

; Scatter/gather: the pieces, or the pages' table entries
d_sg:   call    d_region
        mov     ebx, edi                ; EBX = the next entry
        test    dl, 0x40
        jnz     .pages
        push    dword 0                 ; bytes in the list
        push    ecx
        xor     ecx, ecx                ; CX = entries
        xchg    ecx, [esp]
.piece: call    d_span
        inc     word [esp]
        push    eax
        mov     ax, [esp + 4]
        cmp     ax, [fs:edi + DDS.avail]
        pop     eax
        ja      .on
        mov     [fs:ebx + DDS.list], esi
        mov     [fs:ebx + DDS.list + 4], edx
        add     ebx, 8
        add     [esp + 4], edx
.on:    add     eax, edx
        sub     ecx, edx
        jnz     .piece
        pop     ecx
        pop     edx
        jmp     short .used
.pages: push    ecx                     ; the place in the first page
        mov     edx, eax
        and     edx, 0xFFF
        and     eax, ~0xFFF
        lea     ecx, [ecx + edx + 0xFFF]
        shr     ecx, 12
        push    ecx
        push    edx
        movzx   edx, word [fs:edi + DDS.avail]
        cmp     ecx, edx
        jbe     .each
        mov     ecx, edx
.each:  jecxz   .paged
        call    d_where
        or      esi, 1
        mov     [fs:ebx + DDS.list], esi
        add     ebx, 4
        add     eax, 4096
        dec     ecx
        jmp     .each
.paged: pop     eax                     ; EAX = the place
        pop     ecx
        pop     esi                     ; (the size)
        shl     edx, 12
        sub     edx, eax                ; EDX = bytes the list can hold
        ja      .most
        xor     edx, edx
.most:  cmp     cx, [fs:edi + DDS.avail]
        ja      .used
        mov     [ebp + F_EBX], ax
.used:  mov     [fs:edi + DDS.used], cx
        cmp     cx, [fs:edi + DDS.avail]
        ja      .few
        clc
        ret
.few:   mov     [fs:edi + DDS.size], edx
        mov     al, 9
        stc
        ret

; Channel BX as its driver programs it, and back: counted
d_disable:
        call    d_chan
        jc      d_release.ret
        mov     al, 0x0D
        cmp     byte [d_off + ebx], 0xFF
        je      d_mine.err
        inc     byte [d_off + ebx]
        clc
        ret
d_enable:
        call    d_chan
        jc      d_release.ret
        mov     al, 0x0E
        cmp     byte [d_off + ebx], 0
        je      d_mine.err
        and     byte [ebp + F_EFL], ~0x40
        dec     byte [d_off + ebx]
        jnz     .ok
        or      byte [ebp + F_EFL], 0x40
.ok:    clc
        ret
d_chan: movzx   ebx, word [ebp + F_EBX]
        mov     al, 0x0C
        cmp     ebx, 8
        cmc
        ret

; ---- Windows --------------------------------------------------------------------
;
; The "EMM import structure" of the Global EMM Import Specification, 1.11,
; which Microsoft kept to itself: laid out as Taku Okazaki found it (Dr.
; Dobb's Journal, September 1994) and as EMM386.EXE 4.48 fills it. It tells
; Windows what lies where below 1 MB, in 64 frames of 16 KB, and the EMS
; handles with their pages, so that upper memory and EMS stay as they are.
; It goes into the DMA buffer, which nobody else uses then, the handles' page
; tables behind it.

IMP     equ     WIN_DMA
IMP_MAP equ     0x3000                  ; the page tables, 255 * 16 bytes

win:    cmp     byte [b_chan], 0xFF     ; the buffer free
        je      .free
        call    bdone
.free:  push    ebp
        mov     ax, S_FLAT
        mov     es, ax
        mov     ebp, [stublin]
        mov     edi, IMP
        cmp     word [fs:ebp + w_ver], 0x030A
        setb    [w_v30]
        mov     eax, 4                  ; flags, 0, the size (below)
        mov     cx, 0x010B              ; version 1.11
        jae     .v
        mov     al, 0                   ; or 1.00
        mov     cl, 0
.v:     stosd
        mov     eax, ecx
        stosw
        xor     eax, eax
        stosd
        xor     ebx, ebx                ; EBX = a page below 1 MB
        xor     edx, edx                ; DL = frames with upper memory
.frame: call    window_of
        jc      .noems
        mov     ax, 0xFF03              ; an EMS window: whose page?
        stosw
        mov     ax, 0x7FFF              ; (nobody's)
        movzx   esi, byte [fs:ebp + map + ecx]
        cmp     esi, 0xFF
        je      .log
        mov     ax, [fs:ebp + tables + esi * 2]
        mov     [es:edi - 1], al
        shr     ax, 8
.log:   stosw
        mov     al, cl
        mov     ah, 0
        stosw
        jmp     .next
.noems: xor     esi, esi                ; which of its 4 pages are upper
        mov     ax, 0xAA00              ; memory: AL = the type, AH the flags
        cmp     byte [w_v30], 0
        je      .page
        mov     ah, 0
.page:  lea     ecx, [ebx + esi]
        call    isumb
        jc      .no
        bts     eax, esi                ; (bits 2 to 5, below)
        lea     ecx, [esi * 2 + 8]
        btc     eax, ecx                ; 10 -> 01
        inc     ecx
        btc     eax, ecx
.no:    inc     esi
        cmp     esi, 4
        jb      .page
        shl     al, 2
        stosb
        push    eax
        cmp     al, 1                   ; carry: none
        mov     al, dl
        cmc
        adc     dl, 0
        cmp     dl, al
        jne     .index
        mov     al, 0xFF
.index: stosb
        mov     ax, 0xFFFF
        stosw
        stosb
        pop     eax
        mov     al, ah
        stosb
.next:  add     ebx, 4
        cmp     ebx, 256
        jb      .frame
        mov     al, 4                   ; 4 for each EMS window, and 4
        test    byte [fs:ebp + flags], F_EMS
        jz      .umbs
        mov     al, 20
.umbs:  stosb
        mov     al, dl                  ; upper memory: where its pages are
        stosb
        or      al, al
        jnz     .some
        cmp     byte [w_v30], 0
        jne     .some
        or      byte [es:IMP], 0x10
.some:  xor     ebx, ebx
.uframe:
        xor     esi, esi                ; a frame with any?
.uany:  lea     ecx, [ebx + esi]
        call    isumb
        jnc     .uhas
        inc     esi
        cmp     esi, 4
        jb      .uany
        jmp     .unext
.uhas:  xor     esi, esi
.upage: lea     ecx, [ebx + esi]
        call    isumb
        mov     eax, 0
        jc      .uput
        mov     eax, [T_PT + ecx * 4]
        shr     eax, 12
.uput:  stosd
        inc     esi
        cmp     esi, 4
        jb      .upage
.unext: add     ebx, 4
        cmp     ebx, 256
        jb      .uframe

        mov     ebx, edi                ; the EMS handles: how many
        mov     al, 0
        stosb
        test    byte [fs:ebp + flags], F_EMS
        jz      .nohandles
        mov     dword [w_map], IMP + IMP_MAP
        movzx   esi, word [fs:ebp + htab]
        add     esi, ebp
        xor     edx, edx                ; DL = a handle
.handle:
        test    byte [fs:esi + H_FLAGS], OPEN
        jz      .hnext
        inc     byte [es:ebx]
        mov     al, dl                  ; its number, 1 but for the system's
        stosb
        cmp     dl, 1
        cmc
        setc    al
        stosb
        mov     eax, [fs:esi + H_NAME]
        stosd
        mov     eax, [fs:esi + H_NAME + 4]
        stosd
        push    ebx
        push    edx
        mov     ebx, [w_map]
        mov     dh, 0                   ; its pages in their order
.log2:  movzx   ecx, word [fs:ebp + npages]
.find:  dec     ecx
        js      .all
        cmp     [fs:ebp + tables + ecx * 2], dx
        jne     .find
        mov     eax, ecx
        shl     eax, 14
        add     eax, [ems_phys]
        or      al, 0x67
        push    ebx
        mov     ebx, [w_map]
        mov     ecx, 4
.pte:   mov     [es:ebx], eax
        add     ebx, 4
        add     eax, 4096
        loop    .pte
        mov     [w_map], ebx
        pop     ebx
        inc     dh
        jmp     .log2
.all:   movzx   eax, dh
        stosw
        or      eax, eax
        jz      .nomap
        lea     eax, [ebx - IMP]
        add     eax, [b_phys]
.nomap: stosd
        pop     edx
        pop     ebx
.hnext: add     esi, HSIZE
        inc     edx
        cmp     dx, [fs:ebp + nhand]
        jb      .handle
.nohandles:
        cmp     byte [w_v30], 0         ; 1.00 ends here
        jne     .size
        mov     eax, [fs:ebp + w_67]
        stosd
        xor     eax, eax                ; the HMA is where it is
        stosd
        mov     ebx, edi                ; EMS's free pages, for Windows
        stosb
        test    byte [fs:ebp + flags], F_EMS
        jz      .nofree
        xor     ecx, ecx
        xor     edx, edx                ; EDX = 1: the page before was free
.fpage: cmp     word [fs:ebp + tables + ecx * 2], -1
        jne     .used
        or      edx, edx
        jnz     .more
        inc     edx
        inc     byte [es:ebx]
        mov     eax, ecx
        shl     eax, 14
        add     eax, [ems_phys]
        shr     eax, 12
        stosd
        xor     eax, eax
        stosd
.more:  add     dword [es:edi - 4], 4
        jmp     .fnext
.used:  xor     edx, edx
.fnext: inc     ecx
        cmp     cx, [fs:ebp + npages]
        jb      .fpage
.nofree:
        mov     al, 0                   ; XMS: XMS.KMD goes on
        stosb
        mov     ebx, edi                ; upper memory blocks still free
        stosb
        mov     esi, umbt
.block: cmp     si, [fs:ebp + umbend]
        jae     .names
        cmp     byte [fs:ebp + esi + 4], 0
        jne     .bnext
        inc     byte [es:ebx]
        mov     eax, [fs:ebp + esi]
        stosd
.bnext: add     esi, 5
        jmp     .block
.names: mov     esi, w_names
        mov     ecx, 40
        rep     movsb
.size:  lea     eax, [edi - IMP]
        mov     [es:IMP + 2], ax
        pop     ebp
        mov     ax, S_DATA
        mov     es, ax
        mov     ebx, [stublin]
        jmp     leave_

w_v30:  db      0                       ; 1: as Windows 3.0 wants it
w_map:  dd      0                       ; where the next page table goes
w_names: db     'LIONSDOS            EMM386.KMD          '

; EBX = the first page of a frame: ECX = its EMS window; carry: it is none
window_of:
        test    byte [fs:ebp + flags], F_EMS
        jz      .no
        mov     ecx, ebx
        shl     ecx, 12
        sub     ecx, [frame_lin]
        jb      .ret
        shr     ecx, 14
        cmp     ecx, 4
        cmc
.ret:   ret
.no:    stc
        ret

; ECX = a page below 1 MB: carry unless it is upper memory. Keeps all
isumb:  cmp     byte [w_v30], 1         ; (Windows 3.0's table has none)
        je      .no
        push    eax
        mov     eax, [T_PT + ecx * 4]
        and     eax, ~4095
        cmp     eax, [umbphys]
        jb      .out
        cmp     eax, [ems_phys]
        cmc
.out:   pop     eax
        ret
.no:    stc
        ret

; ---- VCPI 1.0 ---------------------------------------------------------------------
;
; For DOS extenders: they get protected mode with page tables, GDT, IDT and
; task of their own, through INT 67h AH=DEh from V86 mode (answered here,
; whoever has INT 67h) and a far call to vcpi_pm from protected mode. What
; both sides see at the same place is the first megabyte, the HMA and the
; monitor's block: DE01h copies that much of the page table (V_PAGES).
;
; Its memory is what is free of XMS, in pages of 4 KB: the monitor enters
; them in XMS.KMD's table of handles as blocks of its own (H.used = 2,
; locked), which grow with each page, and a bitmap (T_BITS, a bit a page from
; 1 MB on) says which of their pages are given out. A block shrinks when its
; last pages are free, and goes with the last one, so a program that gives
; all back leaves nothing behind. Only the first block, made at the start,
; keeps v_keep KB: DOS/4GW takes all of XMS and then wants pages from here
; for its page tables.

V_BLOCK equ     2                       ; H.used

vcpi:   movzx   eax, byte [ebp + F_EAX]
        cmp     al, 0x0C
        ja      .own
        mov     byte [ebp + F_EAX + 1], 0
        call    [vfuncs + eax * 4]
        jmp     resume
.own:   cmp     al, 0xFF                ; exit's: BX = pages given out
        jne     .none
        mov     eax, [v_given]
        mov     [ebp + F_EBX], ax
        jmp     resume
.none:  mov     byte [ebp + F_EAX + 1], 0x8F
        jmp     resume

vfuncs: dd      v_there, v_iface, v_top, v_count, v_get, v_put, v_page
        dd      v_cr0, v_rdr, v_wdr, v_rpic, v_wpic, v_enter

v_there:                                ; 00: version 1.0
        mov     word [ebp + F_EBX], 0x0100
        ret

; 01: the client's page table at ES:DI, DI behind what is filled; three
; descriptors at DS:SI; EBX = the entry
v_iface:
        movzx   edi, word [ebp + F_ES]
        shl     edi, 4
        movzx   eax, word [ebp + F_EDI]
        add     edi, eax
        mov     esi, T_PT
        mov     ecx, V_PAGES
.page:  lodsd
        and     ah, ~0x0E               ; bits 9 to 11: ours to clear
        mov     [fs:edi], eax
        add     edi, 4
        loop    .page
        add     word [ebp + F_EDI], V_PAGES * 4
        movzx   edi, word [ebp + F_DS]
        shl     edi, 4
        movzx   eax, word [ebp + F_ESI]
        add     edi, eax
        mov     esi, pm_start + R_GDT + S_CODE  ; code, data, all memory
        mov     cl, 6
.desc:  lodsd
        mov     [fs:edi], eax
        add     edi, 4
        loop    .desc
        mov     dword [ebp + F_EBX], vcpi_pm
        ret

v_top:  mov     eax, [v_max]            ; 02
        mov     [ebp + F_EDX], eax
        ret

v_count:                                ; 03
        call    pages
        mov     [ebp + F_EDX], edx
        ret

v_get:  call    pageget                 ; 04
        jc      v_err
        mov     [ebp + F_EDX], edx
        ret

v_put:  mov     edx, [ebp + F_EDX]      ; 05
        call    pageput
        jc      v_err
        ret

v_err:  mov     [ebp + F_EAX + 1], ah
        ret

v_page: movzx   ecx, word [ebp + F_ECX] ; 06: where page CX of the first
        mov     ah, 0x8B                ; megabyte is
        cmp     ecx, 0x100
        jae     v_err
        mov     eax, [T_PT + ecx * 4]
        and     eax, ~4095
        mov     [ebp + F_EDX], eax
        ret

v_cr0:  mov     eax, cr0                ; 07
        mov     [ebp + F_EBX], eax
        ret

v_rdr:  call    v_array                 ; 08: DR0 to DR7 to ES:DI
        mov     eax, dr0
        mov     [fs:edi], eax
        mov     eax, dr1
        mov     [fs:edi + 4], eax
        mov     eax, dr2
        mov     [fs:edi + 8], eax
        mov     eax, dr3
        mov     [fs:edi + 12], eax
        mov     eax, dr6
        mov     [fs:edi + 24], eax
        mov     eax, dr7
        mov     [fs:edi + 28], eax
        ret

v_wdr:  call    v_array                 ; 09: from there
        mov     eax, [fs:edi]
        mov     dr0, eax
        mov     eax, [fs:edi + 4]
        mov     dr1, eax
        mov     eax, [fs:edi + 8]
        mov     dr2, eax
        mov     eax, [fs:edi + 12]
        mov     dr3, eax
        mov     eax, [fs:edi + 24]
        mov     dr6, eax
        mov     eax, [fs:edi + 28]
        mov     dr7, eax
        ret

v_array:
        movzx   edi, word [ebp + F_ES]
        shl     edi, 4
        movzx   eax, word [ebp + F_EDI]
        add     edi, eax
        ret

v_rpic: mov     ax, [v_pic1]            ; 0A
        mov     [ebp + F_EBX], ax
        mov     ax, [v_pic2]
        mov     [ebp + F_ECX], ax
        ret

v_wpic: mov     ax, [ebp + F_EBX]       ; 0B
        mov     [v_pic1], ax
        mov     ax, [ebp + F_ECX]
        mov     [v_pic2], ax
        ret

; 0C: into the client's protected mode. ESI = the linear address of CR3, of
; the addresses of GDTR and IDTR, of LDTR, TR and where to go on
v_enter:
        mov     esi, [ebp + F_ESI]
        mov     eax, [fs:esi + 0x10]
        mov     [v_eip], eax
        mov     ax, [fs:esi + 0x14]
        mov     [v_cs], ax
        mov     dx, [fs:esi + 0x0C]
        movzx   ecx, word [fs:esi + 0x0E]
        mov     edi, [fs:esi + 4]
        mov     ebx, [fs:edi + 2]       ; the GDT
        lgdt    [fs:edi]
        mov     edi, [fs:esi + 8]
        lidt    [fs:edi]
        mov     eax, [fs:esi]
        mov     cr3, eax
        mov     eax, ecx                ; its task is not busy
        and     eax, 0xFFF8
        and     byte [fs:ebx + eax + 5], ~2
        lldt    dx
        ltr     cx
        mov     esp, ebp
        popad
        jmp     far dword [v_eip]

; The client's far call from protected mode. CS + 8 is the monitor's data,
; CS + 16 all memory
vcpi_pm:
        cmp     ax, 0xDE0C
        je      .back
        pushfd
        cli
        push    ds
        push    ebx
        push    ecx
        push    esi
        push    edi
        mov     bx, cs
        add     ebx, 8
        mov     ds, bx
        cld
        cmp     ah, 0xDE
        jne     .none
        cmp     al, 3
        je      .count
        cmp     al, 4
        je      .get
        cmp     al, 5
        je      .put
.none:  mov     ah, 0x8F
        jmp     .out
.count: push    eax
        call    pages
        pop     eax
        jmp     .good
.get:   push    eax
        call    pageget
        jmp     .done
.put:   push    eax
        call    pageput
.done:  mov     ebx, eax
        pop     eax
        mov     ah, bh
        jc      .out
.good:  mov     ah, 0
.out:   pop     edi
        pop     esi
        pop     ecx
        pop     ebx
        pop     ds
        popfd
        retf

; back to V86 mode: the stack has the return address, EIP, CS, room for the
; flags, ESP, SS, ES, DS, FS, GS
.back:  cli
        mov     ax, cs
        add     eax, 8
        mov     ds, ax
        pop     eax
        pop     eax
        pop     dword [v_eip]
        pop     dword [v_cs]
        pop     eax
        pop     dword [v_esp]
        pop     dword [v_ss]
        pop     dword [v_es]
        pop     dword [v_ds]
        pop     dword [v_fs]
        pop     dword [v_gs]
        mov     eax, [v_cr3]
        mov     cr3, eax
        lgdt    [v_gdtr]
        lidt    [v_idtr]
        mov     ax, S_DATA
        mov     ds, ax
        mov     ss, ax
        mov     esp, TOS
        clts
        xor     eax, eax
        lldt    ax
        and     byte [pm_start + R_GDT + S_TSS + 5], ~2
        mov     al, S_TSS
        ltr     ax
        push    dword [v_gs]
        push    dword [v_fs]
        push    dword [v_ds]
        push    dword [v_es]
        push    dword [v_ss]
        push    dword [v_esp]
        push    dword VM | IOPL3 | 2
        push    dword [v_cs]
        push    dword [v_eip]
        iretd

; The memory, DS = the monitor's data. All take EAX, EBX, ECX, ESI and EDI
; for themselves.

; EDX = pages free: between XMS's blocks and within VCPI's
pages:  mov     edx, [v_holes]
        cmp     dword [x_phys], 0
        je      .ret
        xor     eax, eax                ; from the pool's start, and from
        call    .gap                    ; behind each block
        call    xfirst
.each:  cmp     byte [esi + H.used], 0
        je      .next
        movzx   eax, word [esi + H.base]
        movzx   ecx, word [esi + H.size]
        jecxz   .next
        add     eax, ecx
        call    .gap
.next:  add     esi, H_size
        cmp     esi, edi
        jb      .each
.ret:   ret
.gap:   call    xgap
        jnc     .ret
        sub     ecx, eax
        shr     ecx, 2
        add     edx, ecx
        ret

; ESI = XMS.KMD's handles, EDI = their end
xfirst: mov     esi, [x_phys]
        and     esi, 4095
        add     esi, XCORE
        add     esi, [x_first]
        lea     edi, [esi + HANDLES * H_size]
        ret

; EAX = KB in the pool, the end of a block: the free room from there: EAX =
; its first whole page, ECX = its end, both in KB; carry if there is one.
; Keeps the rest.
xgap:   push    esi
        push    edi
        push    ebx
        mov     ecx, [x_pool]
        call    xfirst
.each:  cmp     byte [esi + H.used], 0
        je      .next
        cmp     word [esi + H.size], 0
        je      .next
        movzx   ebx, word [esi + H.base]
        cmp     ebx, eax
        jb      .next
        cmp     ebx, ecx
        jae     .next
        mov     ecx, ebx
.next:  add     esi, H_size
        cmp     esi, edi
        jb      .each
        mov     ebx, [x_poolkb]         ; pages are 4 KB of memory, not of
        add     eax, ebx                ; the pool
        add     eax, 3
        and     al, ~3
        sub     eax, ebx
        lea     ebx, [eax + 3]
        cmp     ebx, ecx                ; carry: 4 KB at least
        pop     ebx
        pop     edi
        pop     esi
        ret

; A page: EDX = where it is; carry and AH = 88h if there is none
pageget:
        cmp     dword [x_phys], 0
        je      .none
        call    xfirst
        cmp     dword [v_holes], 0
        je      .grow
.hole:  cmp     byte [esi + H.used], V_BLOCK    ; one given back within a
        jne     .hnext                          ; block
        call    xspan
.bit:   bt      [T_BITS], eax
        jnc     .take
        inc     eax
        cmp     eax, ecx
        jb      .bit
.hnext: add     esi, H_size
        cmp     esi, edi
        jb      .hole
        call    xfirst
.grow:  cmp     byte [esi + H.used], V_BLOCK    ; room behind one of ours?
        jne     .gnext
        movzx   eax, word [esi + H.base]
        movzx   ecx, word [esi + H.size]
        add     eax, ecx
        call    xgap                    ; (a whole page: it stays there)
        jc      .add
.gnext: add     esi, H_size
        cmp     esi, edi
        jb      .grow
        call    xfirst                  ; a new one: a handle first
.free:  cmp     byte [esi + H.used], 0
        je      .handle
        add     esi, H_size
        cmp     esi, edi
        jb      .free
.none:  mov     ah, 0x88
        stc
        ret
.handle:
        mov     ebx, esi
        xor     eax, eax
        call    xgap
        jc      .new
        call    xfirst
.try:   cmp     byte [esi + H.used], 0
        je      .tnext
        movzx   eax, word [esi + H.base]
        movzx   ecx, word [esi + H.size]
        add     eax, ecx
        call    xgap
        jc      .new
.tnext: add     esi, H_size
        cmp     esi, edi
        jb      .try
        jmp     .none
.new:   mov     esi, ebx
        cmp     dword [v_res], 0
        jne     .block
        mov     [v_res], esi
.block:
        mov     byte [esi + H.used], V_BLOCK
        mov     byte [esi + H.locks], 1
        mov     [esi + H.base], ax
        mov     word [esi + H.size], 0
.add:   add     word [esi + H.size], 4
        add     eax, [x_poolkb]
        shr     eax, 2
        sub     eax, 256
        inc     dword [v_holes]
.take:  bts     [T_BITS], eax
        dec     dword [v_holes]
        inc     dword [v_given]
        lea     edx, [eax + 256]
        shl     edx, 12
        clc
        ret

; ESI = a block of VCPI's: its pages, as the bitmap has them: EAX = the
; first, ECX = behind the last
xspan:  movzx   eax, word [esi + H.base]
        add     eax, [x_poolkb]
        movzx   ecx, word [esi + H.size]
        add     ecx, eax
        shr     eax, 2
        shr     ecx, 2
        sub     eax, 256
        sub     ecx, 256
        ret

; The page at EDX back; carry and AH = 8Ah if it was not given out
pageput:
        mov     ebx, edx
        shr     ebx, 12
        sub     ebx, 256
        jb      .bad
        cmp     ebx, 4096 * 8
        jae     .bad
        btr     [T_BITS], ebx
        jnc     .bad
        inc     dword [v_holes]
        dec     dword [v_given]
        call    xfirst
.look:  cmp     byte [esi + H.used], V_BLOCK
        jne     .next
        call    xspan
        cmp     ebx, eax
        jb      .next
        cmp     ebx, ecx
        jb      .shrink
.next:  add     esi, H_size
        cmp     esi, edi
        jb      .look
        jmp     .bad                    ; (cannot be)
.shrink:
        cmp     esi, [v_res]            ; the reserve stays
        jne     .last
        mov     ax, [v_keep]
        cmp     [esi + H.size], ax
        jbe     .ok
.last:  dec     ecx                     ; free pages at its end: XMS's again
        bt      [T_BITS], ecx
        jc      .ok
        dec     dword [v_holes]
        sub     word [esi + H.size], 4
        jnz     .shrink
        mov     byte [esi + H.used], 0
.ok:    clc
        ret
.bad:   mov     ah, 0x8A
        stc
        ret

; An exception in the monitor itself
inside: push    eax
        cld
        mov     ax, S_DATA
        mov     ds, ax
        mov     ax, S_FLAT
        mov     fs, ax
        mov     esi, m_inside
        call    message
        mov     eax, [esp + 4]
        call    hex2
        jmp     stop

; The end: what happened, and a restart after Enter
panic:  mov     esi, m_exc
        call    message
        mov     al, [ebp + F_INT]
        call    hex2
        mov     esi, m_at
        call    print
        mov     ax, [ebp + F_CS]
        call    hex4
        mov     al, ':'
        call    char
        mov     ax, [ebp + F_EIP]
        call    hex4
stop:   mov     esi, m_enter
        call    print
.key:   in      al, 0x64
        test    al, 1
        jz      .key
        in      al, 0x60
        cmp     al, 0x1C                ; Enter
        jne     .key
reset:  mov     al, 0xFE                ; the keyboard controller resets
        out     0x64, al
        in      al, 0x92                ; else port 92h
        or      al, 1
        out     0x92, al
.stop:  hlt
        jmp     .stop

; a message in the top line: on a monochrome card at B0000h
message: mov    dword [cursor], 0xB8000
        cmp     word [fs:0x463], 0x3B4  ; the CRT controller's port, BIOS data
        jne     print
        mov     dword [cursor], 0xB0000
print:  lodsb
        or      al, al
        jz      .ret
        call    char
        jmp     print
.ret:   ret

char:   mov     edi, [cursor]
        mov     ah, 0x4F                ; white on red
        mov     [fs:edi], ax
        add     dword [cursor], 2
        ret

hex4:   push    eax
        mov     al, ah
        call    hex2
        pop     eax
hex2:   push    eax
        shr     al, 4
        call    .digit
        pop     eax
.digit: and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     char
        add     al, 'A' - '9' - 1
        jmp     char

cursor: dd      0
m_inside: db    ' EMM386: an error in the memory manager itself, exception ', 0
m_exc:  db      ' EMM386: a program did what V86 mode does not allow, exception ', 0
m_at:   db      ' at ', 0
m_enter: db     '. Press Enter to restart. ', 0

        align   4, db 0
pm_end:
        bits    16

; ---- the monitor's block: where things are, from pm_start ---------------------

R_GDT   equ     (pm_end - pm_start + 15) & ~15
R_IDT   equ     R_GDT + 64
R_TSS   equ     R_IDT + 256 * 8
R_IOPM  equ     R_TSS + 104
R_STACK equ     (R_IOPM + 8192 + 16 + 15) & ~15
R_TOS   equ     R_STACK + 4096
R_PD    equ     (R_TOS + 4095) & ~4095
R_PT    equ     R_PD + 4096
R_BITS  equ     R_PT + 4096             ; VCPI's pages
R_SIZE  equ     R_BITS + 4096
TOS     equ     pm_start + R_TOS        ; offsets for the monitor's selectors
T_PT    equ     pm_start + R_PT
T_BITS  equ     pm_start + R_BITS
XCORE   equ     pm_start + R_SIZE       ; XMS.KMD's core, two pages
V_PAGES equ     (MON + R_SIZE) / 4096 + 2       ; what a VCPI client gets

; behind it, only while it starts: tables are made here, and an XMS move
buf     equ     pm_end
mv_len  equ     buf + 4096
mv_sh   equ     mv_len + 4
mv_so   equ     mv_sh + 2
mv_dh   equ     mv_so + 4
mv_do   equ     mv_dh + 2
kmd_end equ     mv_do + 4

%if (tables - $$) + MAXP * (2 + HSIZE) > (kmd_end - $$)
%error "EMS's tables are longer than the module"
%endif
