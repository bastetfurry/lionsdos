/* SPDX-License-Identifier: GPL-3.0-only */
/* net.h on DOS: TCPIP.KMD's entry, found as the assembly tools find it
   (utils/net.inc: tcpfind), called through dosasm.asm's tcall */
#include <bios.h>
#include <conio.h>
#include <dos.h>
#include <string.h>
#include "net.h"

struct tregs { unsigned ax, bx, cx, dx, si, di, ds, es, carry; };
extern void __cdecl tcall(struct tregs *r, void (__far *entry)(void));

enum { T_RESOLVE = 3, T_STAMP = 4, T_TOPEN = 11, T_TSEND = 13, T_TRECV = 14,
       T_TSTATUS = 15, T_TCLOSE = 16, T_TFREE = 17, T_TABORT = 18 };
enum { S_CLOSED = 0, S_ESTAB = 4 };
#define IDLE 1092                       /* ticks: 60 s */

static void (__far *entry)(void);
static volatile int stopped;

static int call(struct tregs *r)
{
    tcall(r, entry);
    return r->carry ? -(int)r->ax : 0;
}

static unsigned ticks(void)
{
    return *(volatile unsigned __far *)MK_FP(0x40, 0x6c);
}

static void __interrupt __far ctrlc(void)
{
    stopped = 1;
}

/* Esc, Ctrl-C or Ctrl-Break? */
static int stop(void)
{
    unsigned key = _bios_keybrd(_KEYBRD_READY);
    if (key && ((key & 0xff) == 27 || (key & 0xff) == 3)) {
        _bios_keybrd(_KEYBRD_READ);
        stopped = 1;
    }
    if (stopped) {
        stopped = 0;
        return 1;
    }
    return 0;
}

int net_init(void)
{
    union REGS r;
    struct SREGS s;
    unsigned char __far *m;
    void __far *none = 0;
    void __far * __far *head;
    r.x.ax = 0x4c44;
    r.x.bx = 5;                         /* KM_LIST */
    s.es = FP_SEG(&none);
    r.x.di = FP_OFF(&none);
    int86x(0x2f, &r, &r, &s);
    head = MK_FP(s.es, r.x.di);
    for (m = *head; m; m = *(unsigned char __far * __far *)(m + 20)) {
        if (!_fmemcmp(m + 12, "TCPIP   ", 8)) {
            entry = (void (__far *)(void))MK_FP(FP_SEG(m), 26);
            _dos_setvect(0x23, ctrlc);
            return 0;
        }
    }
    return -NE_NOSTACK;
}

int net_resolve(const char *name, uint8_t ip[4])
{
    struct tregs r;
    memset(&r, 0, sizeof r);
    r.ax = T_RESOLVE << 8;
    r.ds = FP_SEG(name);
    r.si = FP_OFF(name);
    r.es = FP_SEG(ip);
    r.di = FP_OFF(ip);
    return call(&r);
}

static int status(int h, unsigned *ax)
{
    struct tregs r;
    int e;
    memset(&r, 0, sizeof r);
    r.ax = T_TSTATUS << 8;
    r.bx = h;
    e = call(&r);
    *ax = r.ax;
    return e;
}

int net_connect(const uint8_t ip[4], unsigned port)
{
    static uint8_t where[6];
    struct tregs r;
    unsigned st;
    int e, h;
    memcpy(where, ip, 4);
    where[4] = (uint8_t)port;           /* (a word, as the 8086 keeps it) */
    where[5] = (uint8_t)(port >> 8);
    memset(&r, 0, sizeof r);
    r.ax = T_TOPEN << 8;
    r.ds = FP_SEG(where);
    r.si = FP_OFF(where);
    if ((e = call(&r)) != 0)
        return e;
    h = r.ax;
    for (;;) {
        if (stop()) {
            net_abort(h);
            return -NE_STOP;
        }
        if ((e = status(h, &st)) != 0) {
            net_abort(h);
            return e;
        }
        if ((st & 0xff) == S_CLOSED) {
            net_abort(h);
            return st >> 8 ? -(int)(st >> 8) : -NE_TIMEOUT;
        }
        if ((st & 0xff) >= S_ESTAB)
            return h;
    }
}

int net_send(int h, const void *data, unsigned len)
{
    const char *p = data;
    unsigned since = ticks();
    while (len) {
        struct tregs r;
        int e;
        memset(&r, 0, sizeof r);
        r.ax = T_TSEND << 8;
        r.bx = h;
        r.ds = FP_SEG(p);
        r.si = FP_OFF(p);
        r.cx = len;
        if ((e = call(&r)) != 0)
            return e;
        if (r.cx) {
            p += r.cx;
            len -= r.cx;
            since = ticks();
        } else if (stop())
            return -NE_STOP;
        else if (ticks() - since > IDLE)
            return -NE_TIMEOUT;
    }
    return 0;
}

int net_recv(int h, void *data, unsigned len)
{
    unsigned since = ticks();
    for (;;) {
        struct tregs r;
        int e;
        memset(&r, 0, sizeof r);
        r.ax = T_TRECV << 8;
        r.bx = h;
        r.es = FP_SEG(data);
        r.di = FP_OFF(data);
        r.cx = len;
        if ((e = call(&r)) != 0)
            return e == -NE_CLOSED ? 0 : e;
        if (r.cx)
            return r.cx;
        if (stop())
            return -NE_STOP;
        if (ticks() - since > IDLE)
            return -NE_TIMEOUT;
    }
}

int net_poll(int h, void *data, unsigned len)
{
    struct tregs r;
    int e;
    memset(&r, 0, sizeof r);
    r.ax = T_TRECV << 8;
    r.bx = h;
    r.es = FP_SEG(data);
    r.di = FP_OFF(data);
    r.cx = len;
    if ((e = call(&r)) != 0)
        return e;
    return r.cx;
}

void net_close(int h)
{
    struct tregs r;
    memset(&r, 0, sizeof r);
    r.ax = T_TCLOSE << 8;
    r.bx = h;
    call(&r);
    r.ax = T_TFREE << 8;
    r.bx = h;
    call(&r);
}

void net_abort(int h)
{
    struct tregs r;
    memset(&r, 0, sizeof r);
    r.ax = T_TABORT << 8;
    r.bx = h;
    call(&r);
}

uint32_t net_stamp(void)
{
    struct tregs r;
    if (!entry) {                       /* (no TCPIP.KMD: SSH -keygen) the timer
                                           chip's counter and the ticks */
        unsigned lo, hi;
        _disable();
        outp(0x43, 0);
        lo = inp(0x40);
        hi = inp(0x40);
        _enable();
        return (uint32_t)ticks() << 16 | (hi << 8 | lo);
    }
    memset(&r, 0, sizeof r);
    r.ax = T_STAMP << 8;
    call(&r);
    return (uint32_t)r.dx << 16 | r.ax;
}

uint32_t net_ms(void)
{
    union REGS r;
    r.h.ah = 0;                         /* the ticks since midnight */
    int86(0x1a, &r, &r);
    return ((uint32_t)r.x.cx << 16 | r.x.dx) * 2197 / 40;     /* 54.925 ms */
}

const char *net_error(int err)
{
    static const char *const text[] = {
        "error", "bad function", "bad handle", "no free connection", "nothing came",
        "no answer", "no route to the host", "name not known",
        "no address yet: IPCONFIG /RENEW", "too long", "the packet driver failed",
        "closed by the other side", "connection refused", "not connected" };
    if (err < 0)
        err = -err;
    if (err == NE_NOSTACK)
        return "TCPIP.KMD is not loaded";
    if (err == NE_STOP)
        return "interrupted";
    return text[err < (int)(sizeof text / sizeof text[0]) ? err : 0];
}
