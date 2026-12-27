/* SPDX-License-Identifier: GPL-3.0-only */
/* X25519 (RFC 7748) and ECDSA's check on P-256 and P-384 (FIPS 186-4), on
   bn.c's Montgomery numbers. The NIST curves in Jacobian coordinates,
   a = -3; u1 G + u2 Q in one pass (Shamir's trick) */
#include <string.h>
#include "crypto.h"
#include "curves.h"

#define EC_MAX 24                       /* limbs: 384 bits */

/* ---- X25519 ---- */

static const uint8_t p25519[32] = {
    0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xed
};

static void le_to_bn(limb *r, const uint8_t *b)       /* 32 little-endian bytes */
{
    uint8_t be[32];
    unsigned i;
    for (i = 0; i < 32; i++)
        be[i] = b[31 - i];
    bn_from_bytes(r, 16, be, 32);
}

static void cswap(limb *a, limb *b, int swap)
{
    unsigned i;
    if (swap)
        for (i = 0; i < 16; i++) {
            limb t = a[i];
            a[i] = b[i];
            b[i] = t;
        }
}

void x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32])
{
    static mont_ctx c;                  /* (1 KB: not on the stack) */
    limb m[16], x1[16], x2[16], z2[16], x3[16], z3[16];
    limb a[16], aa[16], b[16], bb[16], e[16], cc[16], d[16], da[16], cb[16], a24[16];
    uint8_t k[32], pm2[32], u[32];
    int t, swap = 0;
    unsigned i;
    static const mont_term terms[] = { { 15, 0, 0x8000 }, { 0, 1, 19 } };
    bn_from_bytes(m, 16, p25519, 32);
    mont_init(&c, m, 16);
    mont_sparse(&c, terms, 2);          /* 2^255 - 19 */
    memcpy(k, scalar, 32);
    k[0] &= 248;
    k[31] &= 127;
    k[31] |= 64;
    memcpy(u, point, 32);
    u[31] &= 127;
    le_to_bn(a, u);
    mont_to(&c, x1, a);
    mont_one(&c, x2);
    memset(z2, 0, sizeof z2);
    memcpy(x3, x1, sizeof x3);
    mont_one(&c, z3);
    memset(a, 0, sizeof a);
    a[0] = (limb)(121665 & 0xffff);
    a[1] = (limb)(121665 >> 16);
    mont_to(&c, a24, a);
    for (t = 254; t >= 0; t--) {
        int bit = k[t >> 3] >> (t & 7) & 1;
        swap ^= bit;
        cswap(x2, x3, swap);
        cswap(z2, z3, swap);
        swap = bit;
        mod_add(&c, a, x2, z2);
        mont_sqr(&c, aa, a);
        mod_sub(&c, b, x2, z2);
        mont_sqr(&c, bb, b);
        mod_sub(&c, e, aa, bb);
        mod_add(&c, cc, x3, z3);
        mod_sub(&c, d, x3, z3);
        mont_mul(&c, da, d, a);
        mont_mul(&c, cb, cc, b);
        mod_add(&c, x3, da, cb);
        mont_sqr(&c, x3, x3);
        mod_sub(&c, z3, da, cb);
        mont_sqr(&c, z3, z3);
        mont_mul(&c, z3, z3, x1);
        mont_mul(&c, x2, aa, bb);
        mont_mul(&c, z2, a24, e);
        mod_add(&c, z2, z2, aa);
        mont_mul(&c, z2, z2, e);
    }
    cswap(x2, x3, swap);
    cswap(z2, z3, swap);
    memcpy(pm2, p25519, 32);            /* 1/z2 = z2^(p-2) */
    pm2[31] -= 2;
    mont_exp(&c, z2, z2, pm2, 32);
    mont_mul(&c, x2, x2, z2);
    mont_from(&c, x2, x2);
    bn_to_bytes(u, 32, x2, 16);
    for (i = 0; i < 32; i++)
        out[i] = u[31 - i];
    crypto_wipe(k, sizeof k);
}

void x25519_base(uint8_t out[32], const uint8_t scalar[32])
{
    static const uint8_t nine[32] = { 9 };
    x25519(out, scalar, nine);
}

/* ---- the NIST curves ---- */

typedef struct {
    unsigned n, bytes;
    mont_ctx f;                         /* mod p */
    limb b[EC_MAX], three[EC_MAX];      /* (Montgomery's form) */
} curve;

typedef struct { limb x[EC_MAX], y[EC_MAX], z[EC_MAX]; } point;   /* z = 0: none */

static void setup(curve *c, int which)
{
    limb t[EC_MAX];
    c->bytes = which == P256 ? 32 : 48;
    c->n = c->bytes / 2;
    if (which == P256)
        bn_from_bytes(t, c->n, P256_params[0], 32);
    else
        bn_from_bytes(t, c->n, P384_params[0], 48);
    mont_init(&c->f, t, c->n);
    if (which == P256) {                /* 2^256 - 2^224 + 2^192 + 2^96 - 1 */
        static const mont_term terms[] = { { 16, 0, 1 }, { 12, 0, 1 }, { 6, 0, 1 },
                                           { 14, 1, 1 }, { 0, 1, 1 } };
        mont_sparse(&c->f, terms, 5);
    } else {                            /* 2^384 - 2^128 - 2^96 + 2^32 - 1 */
        static const mont_term terms[] = { { 24, 0, 1 }, { 2, 0, 1 }, { 8, 1, 1 },
                                           { 6, 1, 1 }, { 0, 1, 1 } };
        mont_sparse(&c->f, terms, 5);
    }
    if (which == P256)
        bn_from_bytes(t, c->n, P256_params[2], 32);
    else
        bn_from_bytes(t, c->n, P384_params[2], 48);
    mont_to(&c->f, c->b, t);
    memset(t, 0, sizeof t);
    t[0] = 3;
    mont_to(&c->f, c->three, t);
}

static const uint8_t *param(int which, int i)
{
    return which == P256 ? P256_params[i] : P384_params[i];
}

#define MUL(r, a, b) mont_mul(&c->f, r, a, b)
#define SQR(r, a) mont_sqr(&c->f, r, a)
#define ADD(r, a, b) mod_add(&c->f, r, a, b)
#define SUB(r, a, b) mod_sub(&c->f, r, a, b)

static void dbl(const curve *c, point *r, const point *p)
{
    limb delta[EC_MAX], gamma[EC_MAX], beta[EC_MAX], alpha[EC_MAX], t[EC_MAX], u[EC_MAX];
    unsigned n = c->n;
    if (bn_zero(p->z, n)) {
        *r = *p;
        return;
    }
    SQR(delta, p->z);
    SQR(gamma, p->y);
    MUL(beta, p->x, gamma);
    SUB(t, p->x, delta);
    ADD(u, p->x, delta);
    MUL(u, t, u);                       /* alpha = 3 (x - delta)(x + delta) */
    ADD(alpha, u, u);
    ADD(alpha, alpha, u);
    ADD(t, p->y, p->z);                 /* z3 = (y + z)^2 - gamma - delta */
    SQR(t, t);
    SUB(t, t, gamma);
    SUB(r->z, t, delta);
    ADD(beta, beta, beta);              /* 4 beta */
    ADD(beta, beta, beta);
    SQR(r->x, alpha);            /* x3 = alpha^2 - 8 beta */
    SUB(r->x, r->x, beta);
    SUB(r->x, r->x, beta);
    SUB(t, beta, r->x);                 /* y3 = alpha (4 beta - x3) - 8 gamma^2 */
    MUL(t, alpha, t);
    SQR(gamma, gamma);
    ADD(gamma, gamma, gamma);
    ADD(gamma, gamma, gamma);
    ADD(gamma, gamma, gamma);
    SUB(r->y, t, gamma);
}

static void addp(const curve *c, point *r, const point *p, const point *q)
{
    limb z1z1[EC_MAX], z2z2[EC_MAX], u1[EC_MAX], u2[EC_MAX], s1[EC_MAX], s2[EC_MAX];
    limb h[EC_MAX], rr[EC_MAX], i[EC_MAX], j[EC_MAX], v[EC_MAX], t[EC_MAX];
    unsigned n = c->n;
    if (bn_zero(p->z, n)) {
        *r = *q;
        return;
    }
    if (bn_zero(q->z, n)) {
        *r = *p;
        return;
    }
    SQR(z1z1, p->z);
    SQR(z2z2, q->z);
    MUL(u1, p->x, z2z2);
    MUL(u2, q->x, z1z1);
    MUL(s1, p->y, q->z);
    MUL(s1, s1, z2z2);
    MUL(s2, q->y, p->z);
    MUL(s2, s2, z1z1);
    SUB(h, u2, u1);
    SUB(rr, s2, s1);
    if (bn_zero(h, n)) {
        if (bn_zero(rr, n))
            dbl(c, r, p);
        else
            memset(r->z, 0, sizeof r->z);
        return;
    }
    ADD(rr, rr, rr);
    ADD(i, h, h);                       /* I = (2H)^2 */
    SQR(i, i);
    MUL(j, h, i);
    MUL(v, u1, i);
    SQR(t, rr);                     /* x3 = r^2 - J - 2V */
    SUB(t, t, j);
    SUB(t, t, v);
    SUB(t, t, v);
    ADD(u2, p->z, q->z);                /* z3 = ((z1 + z2)^2 - z1z1 - z2z2) H */
    SQR(u2, u2);
    SUB(u2, u2, z1z1);
    SUB(u2, u2, z2z2);
    MUL(r->z, u2, h);
    SUB(v, v, t);                       /* y3 = r (V - x3) - 2 s1 J */
    MUL(v, rr, v);
    MUL(s1, s1, j);
    ADD(s1, s1, s1);
    SUB(r->y, v, s1);
    memcpy(r->x, t, sizeof t);
}

/* An affine point from bytes x, y (into Montgomery's form); nonzero if it is
   not on the curve */
static int load(const curve *c, point *p, const uint8_t *x, const uint8_t *y)
{
    limb t[EC_MAX], u[EC_MAX];
    unsigned n = c->n;
    bn_from_bytes(t, n, x, c->bytes);
    if (bn_cmp(t, c->f.m, n) >= 0)
        return -1;
    mont_to(&c->f, p->x, t);
    bn_from_bytes(t, n, y, c->bytes);
    if (bn_cmp(t, c->f.m, n) >= 0)
        return -1;
    mont_to(&c->f, p->y, t);
    mont_one(&c->f, p->z);
    SQR(t, p->x);                 /* y^2 = x^3 - 3x + b */
    SUB(t, t, c->three);
    MUL(t, t, p->x);
    ADD(t, t, c->b);
    SQR(u, p->y);
    return bn_cmp(t, u, n) ? -1 : 0;
}

int ecdsa_verify(int which, const uint8_t *key, unsigned klen, const uint8_t *hash,
                 unsigned hlen, const uint8_t *rb, const uint8_t *sb)
{
    static curve cv;
    static mont_ctx on;                 /* mod the order */
    curve *c = &cv;
    static point table[16];             /* i G + j Q: [4 j + i] */
    point acc;
    limb r[EC_MAX], s[EC_MAX], e[EC_MAX], w[EC_MAX], u1[EC_MAX], u2[EC_MAX], t[EC_MAX];
    uint8_t nm2[48], ub1[48], ub2[48];
    unsigned n, bytes, i, j;
    int bit;
    setup(c, which);
    n = c->n;
    bytes = c->bytes;
    if (klen != 1 + 2 * bytes || key[0] != 4)
        return -1;
    if (load(c, &table[4], key + 1, key + 1 + bytes)
        || load(c, &table[1], param(which, 3), param(which, 4)))
        return -1;
    bn_from_bytes(t, n, param(which, 1), bytes);
    mont_init(&on, t, n);
    bn_from_bytes(r, n, rb, bytes);
    bn_from_bytes(s, n, sb, bytes);
    if (bn_zero(r, n) || bn_zero(s, n) || bn_cmp(r, on.m, n) >= 0 || bn_cmp(s, on.m, n) >= 0)
        return -1;
    bn_from_bytes(e, n, hash, hlen < bytes ? hlen : bytes);    /* the leftmost bits */
    if (bn_cmp(e, on.m, n) >= 0)
        for (i = 0, bit = 0; i < n; i++) {                     /* e - n, once */
            uint32_t d = (uint32_t)e[i] - on.m[i] - bit;
            e[i] = (limb)d;
            bit = (int)(d >> 16) & 1;
        }
    memcpy(nm2, param(which, 1), bytes);                       /* 1/s = s^(n-2) */
    for (i = bytes; i-- > 0;) {
        if (nm2[i] >= 2) {
            nm2[i] -= 2;
            break;
        }
        nm2[i] = (uint8_t)(nm2[i] - 2);         /* (n is odd and large: never) */
    }
    mont_to(&on, s, s);
    mont_exp(&on, w, s, nm2, bytes);
    mont_to(&on, e, e);
    mont_mul(&on, u1, e, w);
    mont_from(&on, u1, u1);
    mont_to(&on, t, r);
    mont_mul(&on, u2, t, w);
    mont_from(&on, u2, u2);
    bn_to_bytes(ub1, bytes, u1, n);
    bn_to_bytes(ub2, bytes, u2, n);
    memset(&table[0], 0, sizeof table[0]);     /* (Z = 0: nothing) */
    dbl(c, &table[2], &table[1]);
    addp(c, &table[3], &table[2], &table[1]);
    dbl(c, &table[8], &table[4]);
    addp(c, &table[12], &table[8], &table[4]);
    for (j = 4; j < 16; j += 4)
        for (i = 1; i < 4; i++)
            addp(c, &table[j + i], &table[j], &table[i]);
    memset(&acc, 0, sizeof acc);
    for (i = 0; i < bytes; i++)                 /* both at once, 2 bits a step */
        for (bit = 6; bit >= 0; bit -= 2) {
            int k = (ub1[i] >> bit & 3) | (ub2[i] >> bit & 3) << 2;
            dbl(c, &acc, &acc);
            dbl(c, &acc, &acc);
            if (k)
                addp(c, &acc, &acc, &table[k]);
        }
    if (bn_zero(acc.z, n))
        return -1;
    /* x = X / Z^2 mod n is r: X = r Z^2, or (r + n) Z^2 where r + n < p */
    SQR(u1, acc.z);
    for (j = 0; j < 2; j++) {
        if (j) {
            for (i = 0, bit = 0; i < n; i++) {  /* r + n */
                uint32_t d = (uint32_t)r[i] + on.m[i] + bit;
                r[i] = (limb)d;
                bit = (int)(d >> 16);
            }
            if (bit || bn_cmp(r, c->f.m, n) >= 0)
                break;
        }
        mont_to(&c->f, t, r);
        MUL(t, t, u1);
        if (!bn_cmp(t, acc.x, n))
            return 0;
    }
    return -1;
}

/* DER: SEQUENCE { INTEGER r, INTEGER s } */
static const uint8_t *der_int(const uint8_t *p, const uint8_t *end, uint8_t *out,
                              unsigned bytes)
{
    unsigned len;
    if (end - p < 2 || p[0] != 0x02)
        return 0;
    len = p[1];
    p += 2;
    if (len > 0x7f || (unsigned)(end - p) < len)
        return 0;
    while (len > bytes && *p == 0) {
        p++;
        len--;
    }
    if (len > bytes)
        return 0;
    memset(out, 0, bytes - len);
    memcpy(out + bytes - len, p, len);
    return p + len;
}

int ecdsa_verify_der(int which, const uint8_t *key, unsigned klen, const uint8_t *hash,
                     unsigned hlen, const uint8_t *sig, unsigned slen)
{
    uint8_t r[48], s[48];
    unsigned bytes = which == P256 ? 32 : 48;
    const uint8_t *p = sig, *end = sig + slen;
    if (slen < 2 || p[0] != 0x30)
        return -1;
    if (p[1] == 0x81)
        p += 3;
    else
        p += 2;
    if (!(p = der_int(p, end, r, bytes)) || !(p = der_int(p, end, s, bytes)))
        return -1;
    return ecdsa_verify(which, key, klen, hash, hlen, r, s);
}
