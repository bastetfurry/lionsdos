; SPDX-License-Identifier: GPL-3.0-only
; V86.COM: says whether DOS runs in V86 mode (under a memory manager such as
; EMM386) or in real mode. SMSW is allowed in both, MOV from CR0 is emulated
; in V86 mode. "V86 X" then also writes CR3, what V86 mode does not allow:
; EMM386 has to stop with its message. (In real mode, paging off, it is
; harmless.)
        cpu     386
        org     0x100

        mov     eax, cr0
        mov     dx, m_real
        test    al, 1
        jz      .say
        mov     dx, m_v86
.say:   mov     ah, 9
        int     0x21
        cmp     byte [0x80], 0
        je      .ret
        xor     eax, eax
        mov     cr3, eax
.ret:   ret

m_real: db      'real mode', 13, 10, '$'
m_v86:  db      'V86 mode', 13, 10, '$'
