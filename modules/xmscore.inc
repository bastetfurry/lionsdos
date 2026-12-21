; SPDX-License-Identifier: GPL-3.0-only
; Between XMS.KMD (xms.asm) and its core (xmscore.asm).

HIGH_ORG        equ     0xF000          ; the core's ORG in the HMA
HANDLES         equ     32

struc H                                 ; a handle: what callers get is its
.used:  resb 1                          ; offset in the core
.locks: resb 1
.base:  resw 1                          ; KB from the start of the pool
.size:  resw 1                          ; KB
endstruc

struc CORE                              ; the core's first bytes
.entry:         resb 4                  ; the XMS entry jumps here
.stub:          resd 1                  ; far: A20, AL = 0 off, 1 on, 2 test
.pool:          resw 1                  ; KB
.poolkb:        resw 1                  ; where the pool starts, KB
.hma:           resb 1                  ; 1: there is an HMA
.high:          resb 1                  ; 1: the core is in the HMA
.hmaused:       resb 1
.on:            resb 1                  ; A20 on for good
.locals:        resw 1                  ; A20 on, counted
.handles:       resw 1                  ; the handles: from here
.hend:          resw 1                  ; to here
endstruc
