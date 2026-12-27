/* SPDX-License-Identifier: GPL-3.0-only */
/* A TLS 1.3 client (RFC 8446): TLS_CHACHA20_POLY1305_SHA256 with X25519;
   the server's certificates checked against CERTS.DAT */
#ifndef TLS_H
#define TLS_H
#include <stdint.h>

typedef struct {
    int h;                              /* net.h's connection */
    int verbose;                        /* the steps and their times, to stderr */
    uint8_t ckey[32], civ[12], skey[32], siv[12], csecret[32], ssecret[32];
    uint32_t cseq, sseq;
    unsigned rpos, rlen;                /* plaintext not yet read, in the record */
    int ended;
    uint8_t priv[32], pub[32];          /* our key share, made by tls_begin */
    int ready;
} tls;

enum {
    TLS_PROTO = 100,                    /* the server said what TLS 1.3 does not */
    TLS_VERSION,                        /* not TLS 1.3, or not our cipher or group */
    TLS_ALERT,                          /* it sent an alert: tls_alert says which */
    TLS_MAC,                            /* a record does not decrypt */
    TLS_SIG,                            /* its CertificateVerify is wrong */
    TLS_FINISHED,                       /* its Finished is wrong */
    TLS_CLIENTCERT,                     /* it wants a certificate of ours */
    TLS_MEMORY,                         /* not enough memory */
    TLS_CERT = 200                      /* + x509.h's X_ */
};
extern int tls_alert;

/* Our key, made before the connection (seconds on an XT: no server
   waits for it); tls_connect makes it if not */
void tls_begin(tls *t);
/* The handshake on the connection h: 0, or minus an error (net.h's or
   TLS_). insecure: no check of the certificates */
int tls_connect(tls *t, int h, const char *host, int insecure, const uint8_t *store,
                unsigned storelen);
int tls_write(tls *t, const void *data, unsigned len);
/* 1 to len bytes; 0 when the server is done (close_notify, or it closed) */
int tls_read(tls *t, void *data, unsigned len);
void tls_close(tls *t);                 /* close_notify */
const char *tls_error(int err);
#endif
