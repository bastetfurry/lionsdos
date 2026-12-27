; SPDX-License-Identifier: GPL-3.0-only
; TELNET's terminal (utils/vt.inc) for C programs (SSH): vt.inc's code and
; data in a segment of their own, DS = CS while it runs. Large model, cdecl:
;
;   void vt_init(void);  void vt_done(void);  void vt_sync(void);
;   void vt_put(const char far *p, unsigned n);
;   unsigned vt_reply(char far *out);       answers waiting (ESC [ 6 n ...)
;   unsigned vt_key(unsigned key, char far *out);   INT 16h's key to bytes
;   unsigned vt_size(void);                 rows << 8 | columns

        cpu     8086
segment vt_TEXT class=CODE public

%macro  enter_ 0
        push    bp
        mov     bp, sp
        push    si
        push    di
        push    ds
        push    es
        push    cs
        pop     ds
%endmacro
%macro  leave_ 0
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     bp
        retf
%endmacro

        global  _vt_init, _vt_done, _vt_sync, _vt_put, _vt_reply, _vt_key, _vt_size
_vt_init:
        enter_
        mov     word [rlen], 0
        call    vtinit
        leave_

_vt_done:
        enter_
        call    vtdone
        leave_

_vt_sync:
        enter_
        call    vtsync
        leave_

_vt_size:
        enter_
        mov     ah, [vtrows]
        mov     al, [vtcols]
        leave_

_vt_put:
        enter_
        les     si, [bp + 6]
        mov     cx, [bp + 10]
        jcxz    .done
.next:  mov     al, [es:si]
        inc     si
        push    es
        call    vtput
        pop     es
        loop    .next
.done:  leave_

_vt_reply:
        enter_
        les     di, [bp + 6]
        mov     si, rbuf
        mov     cx, [rlen]
        mov     ax, cx
        cld
        rep     movsb
        mov     word [rlen], 0
        leave_

_vt_key:
        enter_
        mov     ax, [bp + 6]
        call    vtkey                   ; DS:SI, CX bytes
        les     di, [bp + 8]
        mov     ax, cx
        cld
        rep     movsb
        leave_

; vt.inc's answers, kept for vt_reply
vtreply:
        push    di
        mov     di, [rlen]
.next:  cmp     di, RMAX
        jae     .full
        lodsb
        mov     [di + rbuf], al
        inc     di
        loop    .next
.full:  mov     [rlen], di
        pop     di
        ret

RMAX    equ     32
rlen:   dw      0
rbuf:   times RMAX db 0

        %include "vt.inc"
