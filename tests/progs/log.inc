; SPDX-License-Identifier: GPL-3.0-only
; Log to QEMU's debug port, so that tests do not depend on DOS for output.
; SHOW label, what...   after a call, logs the listed registers; "cf" = carry

%macro SHOW 1-*
        call    log_save
        pushf
        call    log_inline
        db      %1, 0
%rotate 1
%rep %0 - 1
        call    log_inline
        db      ' ', %str(%1), '=', 0
        push    ax
        mov     ax, [cs:v_%1]
        call    log_hex
        pop     ax
%rotate 1
%endrep
        call    log_nl
        popf
%endmacro

%macro LOG 1+
        call    log_inline
        db      %1, 0
%endmacro

%macro log_code 0
log_save:
        mov     [cs:v_ax], ax
        mov     [cs:v_bx], bx
        mov     [cs:v_cx], cx
        mov     [cs:v_dx], dx
        mov     [cs:v_si], si
        mov     [cs:v_di], di
        mov     [cs:v_es], es
        mov     word [cs:v_cf], 0
        mov     byte [cs:v_al], al
        jnc     %%nc
        inc     word [cs:v_cf]
%%nc:   ret
log_inline:                             ; text follows the call
        push    bp
        mov     bp, sp
        push    ax
        push    si
        pushf
        mov     si, [bp + 2]
%%next: mov     al, [cs:si]
        inc     si
        or      al, al
        jz      %%end
        out     0xE9, al
        jmp     %%next
%%end:  mov     [bp + 2], si
        popf
        pop     si
        pop     ax
        pop     bp
        ret
log_nl: push    ax
        mov     al, 10
        out     0xE9, al
        pop     ax
        ret
log_str:                                ; DS:SI, zero-terminated
        push    ax
        push    si
%%snext: lodsb
        or      al, al
        jz      %%send
        out     0xE9, al
        jmp     %%snext
%%send:  pop     si
        pop     ax
        ret
log_hex:                                ; AX
        push    ax
        push    cx
        mov     cx, 4
%%digit:
        rol     ax, 1
        rol     ax, 1
        rol     ax, 1
        rol     ax, 1
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     %%ok
        add     al, 7
%%ok:   out     0xE9, al
        pop     ax
        loop    %%digit
        pop     cx
        pop     ax
        ret
v_ax:   dw 0
v_bx:   dw 0
v_cx:   dw 0
v_dx:   dw 0
v_si:   dw 0
v_di:   dw 0
v_es:   dw 0
v_cf:   dw 0
v_al:   dw 0
%endmacro
