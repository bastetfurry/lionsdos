/* SPDX-License-Identifier: GPL-3.0-only */
/* Ed25519 (RFC 8032): signing and checking, for SSH's host and user keys.
   The curve -x^2 + y^2 = 1 + d x^2 y^2 over 2^255 - 19 in extended
   coordinates (X, Y, Z, T: x = X/Z, y = Y/Z, x y = T/Z), on bn.c's
   Montgomery numbers; scalars mod L the same way. d, sqrt(-1) and the base
   point are worked out once, not written down */
#include <string.h>
#include "crypto.h"

typedef struct { limb x[16], y[16], z[16], t[16]; } pt;

static mont_ctx fp, fl;                 /* mod p, mod L */
static limb d1[16], d2[16], sqrtm1[16], one[16];
static pt base;
static int ready;

static const uint8_t pbytes[32] = {     /* 2^255 - 19, big-endian */
    0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xed
};
static const uint8_t lbytes[32] = {     /* L = 2^252 + 27742317777372353535851937790883648493 */
    0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x14, 0xde, 0xf9, 0xde, 0xa2, 0xf7, 0x9c, 0xd6, 0x58, 0x12, 0x63, 0x1a, 0x5c, 0xf5, 0xd3, 0xed
};

#define MUL(r, a, b) mont_mul(&fp, r, a, b)
#define SQR(r, a) mont_sqr(&fp, r, a)
#define ADD(r, a, b) mod_add(&fp, r, a, b)
#define SUB(r, a, b) mod_sub(&fp, r, a, b)

/* a^(p - k), k small: p's bytes with k taken from the last */
static void powp(limb *r, const limb *a, unsigned k)
{
    uint8_t e[32];
    memcpy(e, pbytes, 32);
    e[31] = (uint8_t)(e[31] - k);
    mont_exp(&fp, r, a, e, 32);
}

static void inv(limb *r, const limb *a)
{
    powp(r, a, 2);
}

static void small(limb *r, uint32_t v)  /* v, in Montgomery's form */
{
    limb t[16];
    memset(t, 0, sizeof t);
    t[0] = (limb)v;
    t[1] = (limb)(v >> 16);
    mont_to(&fp, r, t);
}

static void le(limb *r, const uint8_t *b, unsigned n)  /* little-endian bytes */
{
    uint8_t be[64];
    unsigned i;
    for (i = 0; i < n; i++)
        be[i] = b[n - 1 - i];
    bn_from_bytes(r, 16, be, n);
}

static void tole(uint8_t *b, const limb *a)
{
    uint8_t be[32];
    unsigned i;
    bn_to_bytes(be, 32, a, 16);
    for (i = 0; i < 32; i++)
        b[i] = be[31 - i];
}

static void add(pt *r, const pt *p, const pt *q)
{
    limb a[16], b[16], c[16], d[16], e[16], f[16], g[16], h[16];
    SUB(a, p->y, p->x);
    SUB(h, q->y, q->x);
    MUL(a, a, h);
    ADD(b, p->y, p->x);
    ADD(h, q->y, q->x);
    MUL(b, b, h);
    MUL(c, p->t, q->t);
    MUL(c, c, d2);
    MUL(d, p->z, q->z);
    ADD(d, d, d);
    SUB(e, b, a);
    SUB(f, d, c);
    ADD(g, d, c);
    ADD(h, b, a);
    MUL(r->x, e, f);
    MUL(r->y, g, h);
    MUL(r->t, e, h);
    MUL(r->z, f, g);
}

static void dbl(pt *r, const pt *p)
{
    limb a[16], b[16], c[16], e[16], f[16], g[16], h[16];
    SQR(a, p->x);
    SQR(b, p->y);
    SQR(c, p->z);
    ADD(c, c, c);
    ADD(h, a, b);
    ADD(e, p->x, p->y);
    SQR(e, e);
    SUB(e, h, e);
    SUB(g, a, b);
    ADD(f, c, g);
    MUL(r->x, e, f);
    MUL(r->y, g, h);
    MUL(r->t, e, h);
    MUL(r->z, f, g);
}

static void neutral(pt *r)
{
    memset(r, 0, sizeof *r);
    memcpy(r->y, one, sizeof one);
    memcpy(r->z, one, sizeof one);
}

/* 32 bytes to a point; nonzero if they are none (5.1.3) */
static int decode(pt *r, const uint8_t b[32])
{
    static const uint8_t e58[32] = {    /* (p - 5) / 8 = 2^252 - 3 */
        0x0f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
        0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
        0xff, 0xfd };
    uint8_t yb[32];
    limb y[16], u[16], v[16], t[16], x[16], w[16];
    int sign = b[31] >> 7;
    memcpy(yb, b, 32);
    yb[31] &= 0x7f;
    le(y, yb, 32);
    if (bn_cmp(y, fp.m, 16) >= 0)
        return -1;
    mont_to(&fp, r->y, y);
    SQR(u, r->y);                       /* u = y^2 - 1, v = d y^2 + 1 */
    MUL(v, u, d1);
    SUB(u, u, one);
    ADD(v, v, one);
    SQR(t, v);                          /* x = u v^3 (u v^7)^((p-5)/8) */
    MUL(t, t, v);                       /* v^3 */
    SQR(w, t);
    MUL(w, w, v);                       /* v^7 */
    MUL(w, w, u);
    mont_exp(&fp, w, w, e58, 32);
    MUL(x, u, t);
    MUL(x, x, w);
    SQR(t, x);                          /* v x^2 = u, or -u: times sqrt(-1) */
    MUL(t, t, v);
    if (bn_cmp(t, u, 16)) {
        ADD(t, t, u);
        if (!bn_zero(t, 16))
            return -1;
        MUL(x, x, sqrtm1);
    }
    mont_from(&fp, t, x);
    if (bn_zero(t, 16) && sign)
        return -1;
    if ((t[0] & 1) != sign) {
        memset(w, 0, sizeof w);
        SUB(x, w, x);
    }
    memcpy(r->x, x, sizeof x);
    memcpy(r->z, one, sizeof one);
    MUL(r->t, r->x, r->y);
    return 0;
}

static void encode(uint8_t b[32], const pt *p)
{
    limb zi[16], x[16], y[16];
    inv(zi, p->z);
    MUL(x, p->x, zi);
    MUL(y, p->y, zi);
    mont_from(&fp, x, x);
    mont_from(&fp, y, y);
    tole(b, y);
    b[31] |= (uint8_t)((x[0] & 1) << 7);
}

static void setup(void)
{
    static const mont_term terms[] = { { 15, 0, 0x8000 }, { 0, 1, 19 } };
    static const uint8_t e14[32] = {    /* (p - 1) / 4 = 2^253 - 5 */
        0x1f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
        0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
        0xff, 0xfb };
    limb m[16], d[16], t[16];
    uint8_t yb[32];
    if (ready)
        return;
    bn_from_bytes(m, 16, pbytes, 32);
    mont_init(&fp, m, 16);
    mont_sparse(&fp, terms, 2);
    bn_from_bytes(m, 16, lbytes, 32);
    mont_init(&fl, m, 16);
    small(one, 1);
    small(d, 121666);                   /* d = -121665 / 121666 */
    inv(d, d);
    small(t, 121665);
    MUL(d, d, t);
    memset(t, 0, sizeof t);
    SUB(d1, t, d);
    ADD(d2, d1, d1);
    small(t, 2);                        /* sqrt(-1) = 2^((p - 1) / 4) */
    mont_exp(&fp, sqrtm1, t, e14, 32);
    small(t, 5);                        /* the base point: y = 4/5, x even */
    inv(t, t);
    small(d, 4);
    MUL(t, t, d);
    mont_from(&fp, d, t);
    tole(yb, d);                        /* (x even: the sign bit 0) */
    ready = 1;
    decode(&base, yb);
}

/* [k] P, k 32 little-endian bytes */
static void mul(pt *r, const uint8_t k[32], const pt *p)
{
    pt acc;
    int i;
    neutral(&acc);
    for (i = 255; i >= 0; i--) {
        dbl(&acc, &acc);
        if (k[i >> 3] >> (i & 7) & 1)
            add(&acc, &acc, p);
    }
    *r = acc;
}

/* 64 little-endian bytes mod L, to 32 (hi R + lo: R^2 / R and R / R) */
static void reduce(uint8_t out[32], const uint8_t in[64])
{
    limb lo[16], hi[16];
    le(lo, in, 32);
    le(hi, in + 32, 32);
    mont_to(&fl, lo, lo);
    mont_from(&fl, lo, lo);
    mont_mul(&fl, hi, hi, fl.r2);
    mod_add(&fl, lo, lo, hi);
    tole(out, lo);
}

static void expand(const uint8_t seed[32], uint8_t a[32], uint8_t prefix[32])
{
    uint8_t h[64];
    hash_once(&sha512, seed, 32, h);
    h[0] &= 248;
    h[31] &= 127;
    h[31] |= 64;
    memcpy(a, h, 32);
    memcpy(prefix, h + 32, 32);
    crypto_wipe(h, sizeof h);
}

void ed25519_public(uint8_t pub[32], const uint8_t seed[32])
{
    uint8_t a[32], prefix[32];
    pt p;
    setup();
    expand(seed, a, prefix);
    mul(&p, a, &base);
    encode(pub, &p);
    crypto_wipe(a, sizeof a);
    crypto_wipe(prefix, sizeof prefix);
}

void ed25519_sign(uint8_t sig[64], const uint8_t seed[32], const uint8_t pub[32],
                  const uint8_t *m, unsigned len)
{
    uint8_t a[32], prefix[32], h[64], r[32], k[32];
    limb lr[16], lk[16], la[16];
    sha512_ctx c;
    pt p;
    setup();
    expand(seed, a, prefix);
    sha512_init(&c);                    /* r = H(prefix, m) mod L */
    sha512_update(&c, prefix, 32);
    sha512_update(&c, m, len);
    sha512_final(&c, h);
    reduce(r, h);
    mul(&p, r, &base);                  /* R = [r] B */
    encode(sig, &p);
    sha512_init(&c);                    /* k = H(R, A, m) mod L */
    sha512_update(&c, sig, 32);
    sha512_update(&c, pub, 32);
    sha512_update(&c, m, len);
    sha512_final(&c, h);
    reduce(k, h);
    memset(h, 0, sizeof h);             /* S = r + k a mod L */
    memcpy(h, a, 32);
    reduce(a, h);
    le(lr, r, 32);
    le(lk, k, 32);
    le(la, a, 32);
    mont_mul(&fl, lk, lk, la);          /* k a / R, then R^2 / R: k a */
    mont_mul(&fl, lk, lk, fl.r2);
    mod_add(&fl, lr, lr, lk);
    tole(sig + 32, lr);
    crypto_wipe(a, sizeof a);
    crypto_wipe(prefix, sizeof prefix);
    crypto_wipe(r, sizeof r);
    crypto_wipe(la, sizeof la);
}

int ed25519_verify(const uint8_t pub[32], const uint8_t *m, unsigned len,
                   const uint8_t sig[64])
{
    uint8_t h[64], k[32], check[32];
    limb s[16];
    sha512_ctx c;
    pt a, sb, ka;
    setup();
    le(s, sig + 32, 32);
    if (bn_cmp(s, fl.m, 16) >= 0 || decode(&a, pub))
        return -1;
    sha512_init(&c);
    sha512_update(&c, sig, 32);
    sha512_update(&c, pub, 32);
    sha512_update(&c, m, len);
    sha512_final(&c, h);
    reduce(k, h);
    mul(&sb, sig + 32, &base);          /* [S] B - [k] A = R ? */
    mul(&ka, k, &a);
    memset(s, 0, sizeof s);
    SUB(ka.x, s, ka.x);
    SUB(ka.t, s, ka.t);
    add(&sb, &sb, &ka);
    encode(check, &sb);
    return memcmp(check, sig, 32) ? -1 : 0;
}
