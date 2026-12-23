; SPDX-License-Identifier: GPL-3.0-only
; EMM386.KMD: a V86 monitor for a 386 or later, in place of EMM386.EXE. A
; kernel module (docs/MODULES.md), after XMS.KMD, as EMM386 comes after HIMEM:
;
;   MODULE=EMM386.KMD       in CONFIG.SYS
;   LOADMOD /U EMM386       leaves V86 mode again (as EMM386 OFF)
;
; So far the monitor alone (docs/PLAN.md, EMM386.KMD step 1): DOS runs in V86
; mode, nothing is remapped yet. To come: DMA, upper memory, EMS, VCPI.
;
; Below 1 MB stays only what is here up to stub_end: INT 15h and the way back
; to real mode. The monitor itself, its tables and stack are in an extended
; memory block from XMS.KMD, seen at linear address MON (110000h); its code
; and data selectors have their base there minus pm_start, so that its labels
; are its offsets. The page tables map the first 1 MB and 64 KB one to one
; for V86 mode, the HMA to the bottom of memory instead while A20 is off: A20
; stays on for the monitor, and what programs do to switch it (port 92h, the
; keyboard controller's output port, so also the BIOS's INT 15h AX=24xxh) is
; trapped and done in the page tables.
;
; Every interrupt from V86 mode comes to the monitor (IOPL 3: CLI, STI,
; PUSHF, POPF and IRET run as they are) and goes on to the vector in the
; real-mode table. Exceptions 8 to 0Eh and the IRQs on the same vectors are
; told apart by the stack: only an exception leaves an error code. A general
; protection fault is a trapped port, a HLT, a breakpoint (a HLT here, where
; the monitor does INT 15h AH=87h and the way back) or a privileged
; instruction, which ends with a message.
        cpu     386
        org     0

%include "kmd.inc"

        kmd     'EMM386', init, exit, 0

MON     equ     0x110000                ; the monitor's linear address
WIN_SRC equ     0x380000                ; windows for INT 15h AH=87h, 17
WIN_DST equ     0x3A0000                ; pages each
S_CODE  equ     0x08                    ; selectors
S_DATA  equ     0x10                    ;   the monitor's, base MON - pm_start
S_FLAT  equ     0x18                    ;   all memory as V86 mode sees it
S_TSS   equ     0x20
S_CODE16 equ    0x28                    ;   here, for the way back
S_DATA16 equ    0x30                    ;   base 0, 64 KB, for real mode
VM      equ     0x20000                 ; EFLAGS
IOPL3   equ     0x3000

; ---- what stays below 1 MB --------------------------------------------------

old15:  dd      0
xms:    dd      0                       ; XMS.KMD's entry
handle: dw      0                       ; the monitor's block
a20off: db      0                       ; 1: A20 was off when it ended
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
        retf    2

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

; ---- unloading: EMM386 OFF ----------------------------------------------------

exit:   mov     ax, 0x3515
        int     0x21
        mov     dx, m_hooked
        cmp     bx, int15
        jne     .no
        mov     ax, es
        mov     bx, cs
        cmp     ax, bx
        jne     .no
        call    bp_off                  ; real mode from here on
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
.free:  mov     ah, 0x0D
        mov     dx, [handle]
        call    far [xms]
        mov     ah, 0x0A
        mov     dx, [handle]
        call    far [xms]
        clc
        retf
.no:    stc
        retf

m_hooked:       db 'EMM386: another program took INT 15h', 0
stub_end:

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
.386:   smsw    ax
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
        mov     ah, 9                   ; the block, with room to align it
        mov     dx, (R_SIZE + 4096 + 1023) / 1024
        call    far [xms]
        mov     [handle], dx
        mov     dx, m_mem
        or      ax, ax
        jz      .fail
        mov     dx, [handle]
        mov     ah, 0x0C
        call    far [xms]
        or      ax, ax                  ; AX = 1: locked
        jz      .free
        shl     edx, 16                 ; where it is: DX:BX
        mov     dx, bx
        mov     eax, edx
        add     eax, 4095
        and     eax, ~4095
        mov     [phys], eax
        sub     eax, edx
        mov     [off0], eax             ; the monitor in the block
        xor     eax, eax
        mov     ax, cs
        shl     eax, 4
        mov     [stublin], eax
        mov     [rmseg], cs
        call    a20test
        mov     [a20v], al
        call    tables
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
        pushf
        pop     word [sv_fl]
        cli
        mov     [sv_ss], ss
        mov     [sv_sp], sp
        mov     [sv_ds], ds
        mov     [sv_es], es
        mov     [sv_fs], fs
        mov     [sv_gs], gs
        mov     [sv_cs], cs
        mov     word [sv_ip], .v86
        mov     eax, [phys]
        add     eax, R_PD
        mov     cr3, eax
        o32 lgdt [gdtr]
        o32 lidt [idtr]
        mov     eax, cr0
        or      eax, 0x80000001         ; protection and paging
        mov     cr0, eax
        jmp     dword S_CODE:pm_enter
.v86:   mov     ah, 6                   ; V86 mode: A20 back as it was
        call    far [xms]
        mov     ax, stub_end
        clc
        retf
.free:  mov     ah, 0x0D                ; unlocked (if it was) and freed
        mov     dx, [handle]
        call    far [xms]
        mov     ah, 0x0A
        mov     dx, [handle]
        call    far [xms]
        mov     dx, m_mem
.fail:  stc
        retf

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
tables: mov     ecx, pm_end - pm_start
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
        mov     di, buf + R_IOPM - R_GDT
        or      byte [di + 0x60 / 8], 1 << (0x60 % 8)
        or      byte [di + 0x64 / 8], 1 << (0x64 % 8)
        or      byte [di + 0x92 / 8], 1 << (0x92 % 8)
        mov     ecx, 4096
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
        jne     .mon
        mov     di, buf + 256 * 4       ; A20 off: the HMA wraps
        mov     eax, 7
        mov     cx, 16
.wrap:  mov     [di], eax
        add     di, 4
        add     eax, 4096
        loop    .wrap
.mon:   mov     di, buf + (MON >> 12) * 4       ; the monitor, its own
        mov     eax, [phys]
        or      al, 3
        mov     cx, R_SIZE / 4096
.own:   mov     [di], eax
        add     di, 4
        add     eax, 4096
        loop    .own
        mov     ecx, 4096
        mov     ebx, R_PT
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

gdtr:   dw      7 * 8 - 1
        dd      MON + R_GDT
idtr:   dw      256 * 8 - 1
        dd      MON + R_IDT
;                limit   access flags+limit 16-19
d_code:  db     0xFF, 0xFF, 0x9A, 0xCF
d_data:  db     0xFF, 0xFF, 0x92, 0xCF
d_flat:  db     0xFF, 0xFF, 0x92, 0xCF
d_tss:   dw     R_IOPM + 8192 - R_TSS
         db     0x89, 0x00
d_code16: db    0xFF, 0xFF, 0x9A, 0x00
d_data16: db    0xFF, 0xFF, 0x92, 0x00
phys:   dd      0                       ; where the monitor is
off0:   dd      0                       ; and there in the block

m_cpu:  db      'EMM386: needs a 386 or later', 0
m_pm:   db      'EMM386: the processor is in protected mode already', 0
m_xms:  db      'EMM386: needs XMS.KMD before it', 0
m_mem:  db      'EMM386: not enough extended memory', 0

; ---- the monitor, 32 bits, in its block ---------------------------------------

        align   16, db 0
pm_start:
        bits    32

stublin: dd     0                       ; where the part below 1 MB is
a20v:   db      1                       ; A20 as programs see it: 1 on
kbc:    db      0                       ; the keyboard controller: 1 after
                                        ; D1h (output port next), 2 after D0h

pm_enter:
        mov     ax, S_DATA
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, TOS
        mov     ax, S_FLAT
        mov     fs, ax
        mov     ax, S_TSS
        ltr     ax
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
        jmp     near entry
        nop
%assign n n + 1
%endrep

entry:  cmp     esp, TOS - 44           ; an error code: an exception
        je      .error
        cmp     esp, TOS - 40           ; else from V86 mode: an interrupt
        jne     inside
        pushad
        mov     ebp, esp
        call    segs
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
        movzx   ebx, byte [ebp + F_INT]
        mov     eax, [fs:ebx * 4]       ; the vector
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
back:   popad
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
        jmp     back

halt:   mov     ax, [ebp + F_CS]
        mov     ebx, [stublin]
        shr     ebx, 4
        cmp     ax, bx
        jne     skip                    ; a program's HLT: nothing to wait for
        mov     ax, [ebp + F_EIP]
        cmp     ax, bp_move
        je      move
        cmp     ax, bp_off
        je      off
        jmp     skip

; IN and OUT: the ports of A20 are done here, the rest goes to the port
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
        in      al, dx
        call    inport
        mov     [ebp + F_EAX], al
        jmp     skip
.outb:  mov     al, [ebp + F_EAX]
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
        jmp     back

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
.page:  mov     [edi], eax
        add     edi, 4
        add     eax, 4096
        loop    .page
        pop     edi
        pop     ecx
        pop     eax
        and     eax, 4095
        add     eax, edi
        ret

; Back to real mode, where bp_off was called (EMM386 OFF)
off:    mov     ebx, [stublin]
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
R_SIZE  equ     R_PT + 4096
TOS     equ     pm_start + R_TOS        ; offsets for the monitor's selectors
T_PT    equ     pm_start + R_PT

; behind it, only while it starts: tables are made here, and an XMS move
buf     equ     pm_end
mv_len  equ     buf + 4096
mv_sh   equ     mv_len + 4
mv_so   equ     mv_sh + 2
mv_dh   equ     mv_so + 4
mv_do   equ     mv_dh + 2
kmd_end equ     mv_do + 4
