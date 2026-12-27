/* SPDX-License-Identifier: GPL-3.0-only */
/* X.509 certificates (RFC 5280), as far as TLS needs them: what a
   certificate says, whether its issuer signed it, whether it names the host;
   and the chain up to a root in CERTS.DAT */
#ifndef X509_H
#define X509_H
#include <stdint.h>

enum { K_NONE, K_RSA, K_P256, K_P384 };                       /* keys */
enum { SG_NONE, SG_RSA256, SG_RSA384, SG_RSA512, SG_EC256, SG_EC384, SG_EC512 };

typedef struct {
    const uint8_t *der; unsigned derlen;           /* all of it */
    const uint8_t *tbs; unsigned tbslen;           /* what is signed */
    const uint8_t *issuer; unsigned issuerlen;     /* the Names, whole */
    const uint8_t *subject; unsigned subjectlen;
    long from, until;                              /* days since 1970 */
    int keytype;
    const uint8_t *key; unsigned keylen;           /* 04 x y, or RSA's n */
    const uint8_t *e; unsigned elen;               /* RSA's e */
    int sigalg;
    const uint8_t *sig; unsigned siglen;
    int ca;                                        /* basicConstraints cA */
    const uint8_t *san; unsigned sanlen;           /* subjectAltName's names */
} cert;

enum {
    XE_OK, XE_BAD, XE_EXPIRED, XE_NOTYET, XE_HOST, XE_ISSUER, XE_SIG, XE_NOTCA, XE_DEEP,
    XE_ALG, XE_STORE
};
extern const char *const x509_errors[];

int x509_parse(cert *c, const uint8_t *der, unsigned len);
/* c signed with the key; 0 if so */
int x509_signed(const cert *c, int keytype, const uint8_t *key, unsigned keylen,
                const uint8_t *e, unsigned elen);
int x509_host(const cert *c, const char *host);
long x509_days(int y, int m, int d);
/* CA certificates found good before (CURLS keeps them in CERTS.LRN): the
   chain ends at one as at a root. On an XT each signature of P-384 is
   minutes, and a server waits 5 for all of the handshake */
#define LRN_MAX 16
typedef struct { uint8_t hash[16]; long until; } learned;
extern learned x509_lrn[LRN_MAX];
extern int x509_nlrn, x509_lrn_new;      /* how many; whether new ones came */

/* The server's certificates, its own first: does it lead to a root of the
   store or a learned one, does the first name the host, are all valid
   today? XE_; when it leads, the CA certificates on the way are learned */
int x509_chain(cert *certs, int n, const char *host, long today, const uint8_t *store,
               unsigned storelen);
#endif
