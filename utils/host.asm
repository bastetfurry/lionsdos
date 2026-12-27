; SPDX-License-Identifier: GPL-3.0-only
; HOST: the address of a name, asked of the DNS server, as Unix's host
; says it. Ours, not in MS-DOS; it needs TCPIP.KMD.
;
;   HOST name
;
; Errorlevel 1 if the name is not known, 2 on other errors.

        cpu     8086
        org     0x100

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'HOST', ' name'
        cld
        mov     word [argp], 0
        call    nextarg
        jc      usage
        mov     [name], si
        call    nextarg
        jnc     usage
        call    tcpfind
        jc      fail
        mov     si, [name]
        mov     di, ip
        mov     ah, T_RESOLVE
        tcall
        jc      .no
        mov     si, [name]
        call    puts
        call    say
        db      ' has address ', 0
        mov     si, ip
        call    putip
        call    nl
        mov     ax, 0x4C00
        int     0x21
.no:    cmp     ax, TE_NONAME
        jne     .err
        call    say
        db      'Host ', 0
        mov     si, [name]
        call    puts
        call    say
        db      ' not found', 13, 10, 0
        mov     ax, 0x4C01
        int     0x21
.err:   call    say
        db      'host: ', 0
        call    neterr
        call    nl
        jmp     short fail

usage:  call    say
        db      'Usage: HOST name', 13, 10, 0
fail:   mov     ax, 0x4C02
        int     0x21

        %include "net.inc"

argp:   dw      0
tcpip:  dd      0
name:   dw      0
ip:     dd      0
