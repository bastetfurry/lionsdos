/* SPDX-License-Identifier: GPL-3.0-only */
/* X.509 certificates in DER, and the chain to a root (x509.h). CERTS.DAT,
   made by tools/mkcerts.py from the host's roots: "LCA1", the count (a
   word), then per root the first 8 bytes of SHA-256 of its subject Name, the
   key's type (K_), its length (a word) and the key: for RSA e's length (a
   byte), e and n; for the curves the point */
#include <string.h>
#include "crypto.h"
#include "x509.h"

const char *const x509_errors[] = {
    "ok", "a certificate cannot be read", "a certificate has expired",
    "a certificate is not valid yet", "the certificate is for another name",
    "the certificate's issuer is not known", "a certificate's signature is wrong",
    "a certificate signs without being a CA", "the chain is too long",
    "a certificate uses what we cannot check", "CERTS.DAT cannot be read"
};

typedef struct { uint8_t tag; const uint8_t *start, *p; unsigned len; } tlv;

static int get(const uint8_t **pp, const uint8_t *end, tlv *t)
{
    const uint8_t *p = *pp;
    unsigned len;
    if (p >= end || end - p < 2)
        return -1;
    t->start = p;
    t->tag = *p++;
    len = *p++;
    if (len & 0x80) {
        unsigned n = len & 0x7f;
        if (n == 0 || n > 2 || (unsigned)(end - p) < n)
            return -1;
        for (len = 0; n--;)
            len = len << 8 | *p++;
    }
    if ((unsigned)(end - p) < len)
        return -1;
    t->p = p;
    t->len = len;
    *pp = p + len;
    return 0;
}

static int expect(const uint8_t **pp, const uint8_t *end, tlv *t, uint8_t tag)
{
    return get(pp, end, t) || t->tag != tag ? -1 : 0;
}

static unsigned whole(const tlv *t)
{
    return (unsigned)(t->p - t->start) + t->len;
}

static int oid(const tlv *t, const uint8_t *o, unsigned len)
{
    return t->tag == 0x06 && t->len == len && !memcmp(t->p, o, len);
}

static const uint8_t o_rsa[] = { 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01 };
static const uint8_t o_ec[] = { 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01 };
static const uint8_t o_p256[] = { 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07 };
static const uint8_t o_p384[] = { 0x2b, 0x81, 0x04, 0x00, 0x22 };
static const uint8_t o_rsasig[] = { 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01 };  /* .11 .12 .13 */
static const uint8_t o_ecsig[] = { 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03 };         /* .2 .3 .4 */
static const uint8_t o_san[] = { 0x55, 0x1d, 0x11 };
static const uint8_t o_bc[] = { 0x55, 0x1d, 0x13 };

long x509_days(int y, int m, int d)
{
    long era, yoe, doy, doe;
    y -= m <= 2;
    era = y / 400;
    yoe = y - era * 400;
    doy = (153L * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097L + doe - 719468L;
}

static int digits(const uint8_t *p, unsigned n)
{
    int v = 0;
    while (n--) {
        if (*p < '0' || *p > '9')
            return -1;
        v = v * 10 + (*p++ - '0');
    }
    return v;
}

static int when(const tlv *t, long *days)
{
    const uint8_t *p = t->p;
    int y;
    if (t->tag == 0x17 && t->len >= 11) {               /* UTCTime YYMMDD.. */
        y = digits(p, 2);
        y += y < 50 ? 2000 : 1900;
        p += 2;
    } else if (t->tag == 0x18 && t->len >= 13) {        /* GeneralizedTime */
        y = digits(p, 4);
        p += 4;
    } else
        return -1;
    *days = x509_days(y, digits(p, 2), digits(p + 2, 2));
    return y < 0 ? -1 : 0;
}

int x509_parse(cert *c, const uint8_t *der, unsigned len)
{
    const uint8_t *p = der, *end = der + len, *q, *qend, *r;
    tlv t, u, tbs;
    memset(c, 0, sizeof *c);
    if (expect(&p, end, &t, 0x30))
        return -1;
    c->der = der;
    c->derlen = (unsigned)(t.p + t.len - der);
    q = t.p;
    qend = t.p + t.len;
    if (expect(&q, qend, &tbs, 0x30))
        return -1;
    c->tbs = tbs.start;
    c->tbslen = whole(&tbs);
    if (expect(&q, qend, &t, 0x30))                     /* signatureAlgorithm */
        return -1;
    r = t.p;
    if (get(&r, t.p + t.len, &u))
        return -1;
    if (u.len == sizeof o_rsasig + 1 && !memcmp(u.p, o_rsasig, sizeof o_rsasig)) {
        uint8_t k = u.p[sizeof o_rsasig];
        c->sigalg = k == 11 ? SG_RSA256 : k == 12 ? SG_RSA384 : k == 13 ? SG_RSA512 : SG_NONE;
    } else if (u.len == sizeof o_ecsig + 1 && !memcmp(u.p, o_ecsig, sizeof o_ecsig)) {
        uint8_t k = u.p[sizeof o_ecsig];
        c->sigalg = k == 2 ? SG_EC256 : k == 3 ? SG_EC384 : k == 4 ? SG_EC512 : SG_NONE;
    }
    if (expect(&q, qend, &t, 0x03) || t.len < 2 || t.p[0])     /* the signature */
        return -1;
    c->sig = t.p + 1;
    c->siglen = t.len - 1;

    q = tbs.p;
    qend = tbs.p + tbs.len;
    if (get(&q, qend, &t))
        return -1;
    if (t.tag == 0xa0 && get(&q, qend, &t))             /* (the version) */
        return -1;
    if (t.tag != 0x02 || expect(&q, qend, &t, 0x30))    /* serial, signature */
        return -1;
    if (expect(&q, qend, &t, 0x30))
        return -1;
    c->issuer = t.start;
    c->issuerlen = whole(&t);
    if (expect(&q, qend, &t, 0x30))                     /* validity */
        return -1;
    r = t.p;
    if (get(&r, t.p + t.len, &u) || when(&u, &c->from) || get(&r, t.p + t.len, &u)
        || when(&u, &c->until))
        return -1;
    if (expect(&q, qend, &t, 0x30))
        return -1;
    c->subject = t.start;
    c->subjectlen = whole(&t);
    if (expect(&q, qend, &t, 0x30))                     /* subjectPublicKeyInfo */
        return -1;
    {
        const uint8_t *s = t.p, *send = t.p + t.len, *a;
        tlv alg, ko, kp, bits;
        if (expect(&s, send, &alg, 0x30) || expect(&s, send, &bits, 0x03) || bits.len < 2)
            return -1;
        a = alg.p;
        if (get(&a, alg.p + alg.len, &ko))
            return -1;
        if (oid(&ko, o_rsa, sizeof o_rsa)) {
            const uint8_t *k = bits.p + 1, *kend = bits.p + bits.len;
            tlv seq, n, e;
            if (expect(&k, kend, &seq, 0x30))
                return -1;
            k = seq.p;
            if (expect(&k, seq.p + seq.len, &n, 0x02) || expect(&k, seq.p + seq.len, &e, 0x02))
                return -1;
            c->keytype = K_RSA;
            c->key = n.p;
            c->keylen = n.len;
            while (c->keylen > 1 && !*c->key) {
                c->key++;
                c->keylen--;
            }
            c->e = e.p;
            c->elen = e.len;
        } else if (oid(&ko, o_ec, sizeof o_ec) && !get(&a, alg.p + alg.len, &kp)) {
            c->keytype = oid(&kp, o_p256, sizeof o_p256) ? K_P256
                       : oid(&kp, o_p384, sizeof o_p384) ? K_P384 : K_NONE;
            c->key = bits.p + 1;
            c->keylen = bits.len - 1;
        }
    }
    while (q < qend) {                                  /* [3]: the extensions */
        if (get(&q, qend, &t))
            return -1;
        if (t.tag == 0xa3) {
            const uint8_t *s = t.p, *send = t.p + t.len;
            tlv all, ext, id, val;
            if (expect(&s, send, &all, 0x30))
                return -1;
            s = all.p;
            while (s < all.p + all.len) {
                const uint8_t *x;
                if (expect(&s, all.p + all.len, &ext, 0x30))
                    return -1;
                x = ext.p;
                if (get(&x, ext.p + ext.len, &id) || get(&x, ext.p + ext.len, &val))
                    return -1;
                if (val.tag == 0x01 && get(&x, ext.p + ext.len, &val))     /* critical */
                    return -1;
                if (val.tag != 0x04)
                    return -1;
                if (oid(&id, o_san, sizeof o_san)) {
                    const uint8_t *v = val.p;
                    tlv names;
                    if (expect(&v, val.p + val.len, &names, 0x30))
                        return -1;
                    c->san = names.p;
                    c->sanlen = names.len;
                } else if (oid(&id, o_bc, sizeof o_bc)) {
                    const uint8_t *v = val.p;
                    tlv seq, b;
                    if (expect(&v, val.p + val.len, &seq, 0x30))
                        return -1;
                    v = seq.p;
                    c->ca = seq.len && !get(&v, seq.p + seq.len, &b) && b.tag == 0x01
                            && b.len == 1 && b.p[0];
                }
            }
        }
    }
    return 0;
}

int x509_signed(const cert *c, int keytype, const uint8_t *key, unsigned keylen,
                const uint8_t *e, unsigned elen)
{
    const hash *h;
    uint8_t digest[HASH_MAX];
    switch (c->sigalg) {
    case SG_RSA256: case SG_EC256: h = &sha256; break;
    case SG_RSA384: case SG_EC384: h = &sha384; break;
    case SG_RSA512: case SG_EC512: h = &sha512; break;
    default: return -1;
    }
    hash_once(h, c->tbs, c->tbslen, digest);
    if (c->sigalg <= SG_RSA512)
        return keytype == K_RSA ? rsa_verify_pkcs1(key, keylen, e, elen, h, digest, c->sig,
                                                   c->siglen) : -1;
    if (keytype != K_P256 && keytype != K_P384)
        return -1;
    return ecdsa_verify_der(keytype == K_P256 ? P256 : P384, key, keylen, digest, h->size,
                            c->sig, c->siglen);
}

static int lower(int ch)
{
    return ch >= 'A' && ch <= 'Z' ? ch + 32 : ch;
}

static int same(const uint8_t *a, const char *b, unsigned len)
{
    while (len--)
        if (lower(*a++) != lower(*b++))
            return 0;
    return 1;
}

/* A dNSName: the host itself, or *.rest for one label before rest */
static int names(const uint8_t *name, unsigned len, const char *host)
{
    unsigned hl = (unsigned)strlen(host);
    if (len >= 2 && name[0] == '*' && name[1] == '.') {
        const char *dot = strchr(host, '.');
        if (!dot || dot == host)
            return 0;
        return strlen(dot) == len - 1 && same(name + 1, dot, len - 1);
    }
    return hl == len && same(name, host, len);
}

int x509_host(const cert *c, const char *host)
{
    const uint8_t *p = c->san, *end = c->san + c->sanlen;
    uint8_t ip[4];
    int isip = 0;
    unsigned i, v;
    const char *h = host;
    for (i = 0; i < 4; i++) {                           /* an address? */
        for (v = 0; *h >= '0' && *h <= '9'; h++)
            v = v * 10 + (*h - '0');
        if (v > 255 || (i < 3 && *h++ != '.'))
            break;
        ip[i] = (uint8_t)v;
    }
    isip = i == 4 && !*h;
    while (p && p < end) {
        tlv t;
        if (get(&p, end, &t))
            return 0;
        if (t.tag == 0x82 && !isip && names(t.p, t.len, host))
            return 1;
        if (t.tag == 0x87 && isip && t.len == 4 && !memcmp(t.p, ip, 4))
            return 1;
    }
    return 0;
}

/* The root in the store for the Name, or 0 */
static const uint8_t *root(const uint8_t *store, unsigned len, const uint8_t *name,
                           unsigned nlen)
{
    uint8_t h[32];
    const uint8_t *p = store + 6, *end = store + len;
    unsigned count;
    if (len < 6 || memcmp(store, "LCA1", 4))
        return 0;
    count = store[4] | (unsigned)store[5] << 8;
    hash_once(&sha256, name, nlen, h);
    while (count-- && p + 11 <= end) {     /* (not end - p: 16-bit, signed) */
        unsigned klen = p[9] | (unsigned)p[10] << 8;
        if (!memcmp(p, h, 8))
            return p;
        p += 11 + klen;
    }
    return 0;
}

static int signed_by_root(const cert *c, const uint8_t *r)
{
    int type = r[8];
    unsigned klen = r[9] | (unsigned)r[10] << 8;
    const uint8_t *k = r + 11;
    if (type == K_RSA) {
        unsigned elen = k[0];
        return x509_signed(c, K_RSA, k + 1 + elen, klen - 1 - elen, k + 1, elen);
    }
    return x509_signed(c, type, k, klen, 0, 0);
}

learned x509_lrn[LRN_MAX];
int x509_nlrn, x509_lrn_new;

static void fingerprint(const cert *c, uint8_t out[16])
{
    uint8_t h[32];
    hash_once(&sha256, c->der, c->derlen, h);
    memcpy(out, h, 16);
}

static int known(const cert *c, long today)
{
    uint8_t h[16];
    int i;
    fingerprint(c, h);
    for (i = 0; i < x509_nlrn; i++)
        if (!memcmp(x509_lrn[i].hash, h, 16))
            return today <= x509_lrn[i].until + 1;
    return 0;
}

/* c is good: in its place if there, else in that of the one that runs out
   first */
static void learn(const cert *c)
{
    uint8_t h[16];
    int i, at = x509_nlrn;
    fingerprint(c, h);
    for (i = 0; i < x509_nlrn; i++)
        if (!memcmp(x509_lrn[i].hash, h, 16))
            return;
    if (at == LRN_MAX) {
        for (at = 0, i = 1; i < LRN_MAX; i++)
            if (x509_lrn[i].until < x509_lrn[at].until)
                at = i;
    } else
        x509_nlrn++;
    memcpy(x509_lrn[at].hash, h, 16);
    x509_lrn[at].until = c->until;
    x509_lrn_new = 1;
}

static int good(cert **path, int len)
{
    int i;
    for (i = 1; i < len; i++)               /* (not the server's own) */
        learn(path[i]);
    return XE_OK;
}

int x509_chain(cert *certs, int n, const char *host, long today, const uint8_t *store,
               unsigned storelen)
{
    cert *cur = certs, *path[8];
    int depth, i;
    if (n < 1)
        return XE_BAD;
    if (!x509_host(cur, host))
        return XE_HOST;
    if (!store)
        return XE_STORE;
    for (depth = 0; depth < 8; depth++) {
        const uint8_t *r;
        cert *up = 0;
        path[depth] = cur;
        if (today < cur->from - 1)                      /* (a day either way: the
                                                           clock is local time) */
            return XE_NOTYET;
        if (today > cur->until + 1)
            return XE_EXPIRED;
        if (depth && cur->ca && known(cur, today))      /* (it signed the one below) */
            return good(path, depth + 1);
        if ((r = root(store, storelen, cur->issuer, cur->issuerlen)) != 0
            && !signed_by_root(cur, r))
            return good(path, depth + 1);
        for (i = 1; i < n; i++)                         /* its issuer, sent along */
            if (certs + i != cur && certs[i].subjectlen == cur->issuerlen
                && !memcmp(certs[i].subject, cur->issuer, cur->issuerlen)) {
                up = certs + i;
                break;
            }
        if (!up)
            return r ? XE_SIG : XE_ISSUER;
        if (!up->ca)
            return XE_NOTCA;
        if (up->keytype == K_NONE || cur->sigalg == SG_NONE)
            return XE_ALG;
        if (x509_signed(cur, up->keytype, up->key, up->keylen, up->e, up->elen))
            return XE_SIG;
        cur = up;
    }
    return XE_DEEP;
}
