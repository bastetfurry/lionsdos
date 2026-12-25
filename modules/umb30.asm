; SPDX-License-Identifier: GPL-3.0-only
; UMB30.386: a virtual device driver (VxD) for Windows 3.0 in 386 enhanced
; mode, which knows nothing of upper memory. Windows 3.1 and later learn of
; it from the EMM import structure and do not need this.
;
; EMM386.KMD names this file, which lies next to it, when Windows 3.0 starts
; (INT 2Fh AX=1605h); Windows loads it. Nothing of it is in memory otherwise.
; It claims the pages of upper memory, so that nobody uses the addresses for
; something else, and maps EMM386.KMD's memory there in each virtual machine:
; it is one memory for all, like DOS's low memory.
;
; Written from the Windows DDK's Virtual Device Adaptation Guide. The file is
; a "linear executable" (LE) with one object of one page, laid out here by
; hand, so that NASM is enough to build it.
        cpu     386
        bits    32
        org     0

%macro VMMcall 1                        ; a service of the VMM (device 1)
        int     0x20
        dw      %1, 1
%endmacro
PhysIntoV86     equ 0x5E                ; C calls: the caller clears the stack
TestGlobalV86Mem equ 0x5F
Assign_Device_V86_Pages equ 0x72
Hook_Device_Service equ 0x90

Sys_Critical_Init equ 0                 ; messages
Device_Init     equ 1
Create_VM       equ 7

BLOCKS  equ     8                       ; as UMBS in emm386.asm

; Addresses need a fixup each: fix makes one for the dword just assembled
%assign fixes 0
%macro fix 1                            ; the target
%assign fixes fixes + 1
fixat_%[fixes] equ $ - 4 - image
fixto_%[fixes] equ %1 - image
%endmacro

; ---- DOS: it is no program ---------------------------------------------------

mz:     db      'MZ'
        dw      128, 1, 0, 4, 0, 0xFFFF, 0, 0xB8, 0, 0, 0, 0x40, 0
        times   0x3C - ($ - mz) db 0
        dd      le - mz
        db      0xB8, 0x01, 0x4C, 0xCD, 0x21    ; mov ax, 4C01h / int 21h
        times   128 - ($ - mz) db 0

; ---- the LE header -------------------------------------------------------------

le:     db      'LE', 0, 0
        dd      0
        dw      2, 4                    ; a 386, Windows 386
        dd      0
        dd      0x8020                  ; a virtual device driver, linked
        dd      1                       ; pages
        dd      0, 0, 0, 0              ; no start, no stack
        dd      4096                    ; a page
        dd      image_end - image       ; the last one
        dd      fix_end - fixpages, 0
        dd      fixpages - objects, 0
        dd      objects - le, 1
        dd      pagemap - le
        dd      0, 0, 0                 ; no iterated pages, no resources
        dd      names - le
        dd      entries - le
        dd      0, 0
        dd      fixpages - le
        dd      fixrecs - le
        dd      imports - le, 0
        dd      imports - le
        dd      0
        dd      image - mz              ; the pages, from the file's start
        dd      1                       ; loaded at once
        dd      nonres - mz, nonres_end - nonres
        times   0xC0 - ($ - le) db 0
        dw      0, 0x0300               ; device number: none; DDK 3.0

objects:
        dd      image_end - image, 0, 0x2045, 1, 1, 0
pagemap:
        db      0, 0, 1, 0
names:  db      5, 'UMB30'
        dw      0
        db      0
entries:
        db      1, 3                    ; one, 32 bits,
        dw      1                       ; in object 1:
        db      3
        dd      ddb - image
        db      0
fixpages:
        dd      0, fixrecs_end - fixrecs
fixrecs:
%macro fixrec 1
        db      7, 0                    ; a 32-bit offset in this file
        dw      fixat_%1
        db      1
        dw      fixto_%1
%endmacro
%assign i 1
%rep    13
        fixrec  i
%assign i i + 1
%endrep
fixrecs_end:
imports:
        db      0
fix_end:
nonres: db      9, 'UMB30_DDB'
        dw      1
        db      0
nonres_end:

; ---- the driver -------------------------------------------------------------------

        align   16, db 0
image:
ddb:    dd      0
        dw      0x0300, 0               ; DDK 3.0, no number
        db      1, 0                    ; version 1.0
        dw      0
        db      'UMB30   '
        dd      0                       ; initialized first
        dd      control - image
        fix     control
        dd      0, 0, 0, 0
.ref:   dd      0                       ; what EMM386.KMD gave Windows: the
        dd      0, 0                    ; far address of its blocks (umbt)

real:   dd      0                       ; the service before ours
phys:   dd      0                       ; the first physical page
bend:   dd      0                       ; behind the last block
blocks: times   BLOCKS * 2 dd 0         ; each: the first page, pages

; Message EAX, EBX = the virtual machine: carry if it failed
control:
        cmp     eax, Sys_Critical_Init
        je      init
        cmp     eax, Device_Init
        je      map
        cmp     eax, Create_VM
        je      map
        clc
        ret

; Copy the blocks, claim their pages, map them
init:   pushad
        mov     edx, [ddb.ref - image]
        fix     ddb.ref
        movzx   esi, dx
        shr     edx, 16
        shl     edx, 4
        lea     esi, [edx + esi]        ; umbt; before it the first page's
        mov     eax, [esi - 4]          ; address, behind it umbend
        shr     eax, 12
        mov     [phys - image], eax
        fix     phys
        movzx   ecx, word [esi + BLOCKS * 5]
        add     ecx, edx                ; the last block's end
        mov     edi, blocks - image
        fix     blocks
.block: cmp     esi, ecx
        jae     .hook
        movzx   eax, word [esi]         ; the segment, a paragraph in
        shr     eax, 8
        stosd
        movzx   edx, word [esi + 2]     ; paragraphs, one less
        inc     edx
        shr     edx, 8
        xchg    eax, edx
        stosd
        push    ecx
        push    byte 0
        push    byte 0                  ; for all machines
        push    eax
        push    edx
        VMMcall Assign_Device_V86_Pages
        add     esp, 16
        pop     ecx
        cmp     eax, 1
        jc      .out                    ; somebody has them
        add     esi, 5
        jmp     .block
.hook:  mov     [bend - image], edi
        fix     bend
        mov     eax, 0x00010000 + TestGlobalV86Mem
        mov     esi, isglobal - image
        fix     isglobal
        VMMcall Hook_Device_Service
        jc      .out
        mov     [real - image], esi
        fix     real
        call    map
.out:   popad
        ret

; Upper memory into the machine EBX
map:    pushad
        mov     esi, blocks - image
        fix     blocks
        mov     edi, [phys - image]
        fix     phys
.block: cmp     esi, [bend - image]
        fix     bend
        je      .done                   ; (no carry)
        push    byte 0
        push    dword [esi + 4]
        push    dword [esi]
        push    ebx
        push    edi
        VMMcall PhysIntoV86
        add     esp, 20
        cmp     eax, 1
        jc      .done
        add     edi, [esi + 4]
        add     esi, 8
        jmp     .block
.done:  popad
        ret

; _TestGlobalV86Mem(address, bytes, flags): 1 for what lies in a block of
; upper memory, the same in all machines
isglobal:
        push    esi
        push    ecx
        push    edx
        mov     eax, [esp + 16]
        mov     ecx, [esp + 20]
        lea     ecx, [eax + ecx - 1]
        shr     eax, 12
        shr     ecx, 12
        mov     esi, blocks - image
        fix     blocks
.block: cmp     esi, [bend - image]
        fix     bend
        je      .no
        mov     edx, eax
        sub     edx, [esi]
        cmp     edx, [esi + 4]
        jae     .next
        mov     edx, ecx
        sub     edx, [esi]
        cmp     edx, [esi + 4]
        jae     .next
        mov     al, 1
        movzx   eax, al
        pop     edx
        pop     ecx
        pop     esi
        ret
.next:  add     esi, 8
        jmp     .block
.no:    pop     edx
        pop     ecx
        pop     esi
        jmp     [real - image]
        fix     real
image_end:

%if fixes != 13
%error the number of fixup records above is wrong
%endif
