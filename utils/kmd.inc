; SPDX-License-Identifier: GPL-3.0-only
; The header of a kernel module (.KMD), a LionsDOS extension (MODULES.md).
; A module is assembled at offset 0 of its own segment, header first:
;
;       %include "kmd.inc"
;       kmd     'NAME', init, exit      ; exit 0: it cannot be unloaded
;
; LOADMOD loads the file to offset 0 of a block of KMD.paras paragraphs and
; calls init far, with CS = DS = the module's segment and ES:SI = the
; arguments (they end with 0). Carry: it is not loaded, DX = a message in its
; segment (ends with 0; DX = 0: none). Otherwise AX = the bytes it keeps
; from offset 0 (0: all of the block). /U calls exit far the same way; carry
; and DX: it stays.

KMD_VERSION     equ     1

struc KMD
.sig:   resb 3                          ; 'KMD'
.ver:   resb 1                          ; KMD_VERSION
.paras: resw 1                          ; memory needed, paragraphs
.init:  resw 1
.exit:  resw 1
.name:  resb 8                          ; upper case, blanks after it
.next:  resd 1                          ; the next module (LOADMOD links)
.keep:  resw 1                          ; paragraphs it keeps (LOADMOD)
endstruc

%macro kmd 3                            ; name, init, exit
        db      'KMD', KMD_VERSION
        dw      (kmd_end - $$ + 15) / 16
        dw      %2, %3
%%name: db      %1
        times   8 - ($ - %%name) db ' '
        dd      0
        dw      0
%endmacro
; (the module puts "kmd_end:" after its last byte, its BSS too)

; INT 2Fh AX=4C44h, BX = one of these (kernel/module.asm)
KM_LINKDEV      equ     5
KM_UNLINKDEV    equ     6
KM_LIST         equ     7
