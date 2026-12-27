/* SPDX-License-Identifier: GPL-3.0-only */
/* TCP for C programs: on DOS through TCPIP.KMD (net.c), on the host through
   its sockets (nethost.c), so TLS can be tried there first. Errors are
   TCPIP.KMD's codes (utils/tcpip.inc's TE_), negative */
#ifndef NET_H
#define NET_H
#include <stdint.h>

enum {
    NE_FUNC = 1, NE_HANDLE, NE_NOSOCK, NE_NODATA, NE_TIMEOUT, NE_NOROUTE, NE_NONAME,
    NE_NOADDR, NE_SIZE, NE_SEND, NE_CLOSED, NE_RESET, NE_NOTCONN,
    NE_NOSTACK = 20,                    /* TCPIP.KMD is not loaded */
    NE_STOP                             /* Esc, Ctrl-C */
};

int net_init(void);
int net_resolve(const char *name, uint8_t ip[4]);
/* the connection's handle (0 and up), once it is made, or an error */
int net_connect(const uint8_t ip[4], unsigned port);
int net_send(int h, const void *data, unsigned len);      /* all of it: 0 */
/* what came, 1 to len bytes; 0 when the other side has sent all; an error
   when nothing came for 60 s (NE_TIMEOUT) */
int net_recv(int h, void *data, unsigned len);
/* the same without waiting: 0 when nothing is there now, -NE_CLOSED when
   the other side has sent all; no keys read (SSH's terminal wants them) */
int net_poll(int h, void *data, unsigned len);
void net_close(int h);                                    /* all sent, then away */
void net_abort(int h);
const char *net_error(int err);
/* for the random numbers: a counter that runs fast, and the time it is */
uint32_t net_stamp(void);
/* milliseconds since some start, for the meter and -v */
uint32_t net_ms(void);
#endif
