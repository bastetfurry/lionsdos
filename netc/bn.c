/* SPDX-License-Identifier: GPL-3.0-only */
/* Numbers modulo an odd m, in Montgomery's form (a R mod m, R = 2^(16n)),
   16-bit limbs. All of TLS's arithmetic on numbers goes through mont_mul,
   and its inner loops, muladd, redc and sqrfix, are in assembly on DOS
   (bnasm.asm) */
#include <string.h>
#include "crypto.h"

/* t[0..n-1] += a[0..n-1] * b; the carry out */
#ifdef BN_ASM
extern limb __cdecl muladd(limb *t, const limb *a, limb b, unsigned n);
#else
static limb muladd(limb *t, const limb *a, limb b, unsigned n)
{
    uint32_t c = 0;
    unsigned j;
    for (j = 0; j < n; j++) {
        c += (uint32_t)a[j] * b + t[j];
        t[j] = (limb)c;
        c >>= 16;
    }
    return (limb)c;
}
#endif

/* Montgomery's reduction by a prime of few terms: n rounds of
   t += t[i] minv p 2^(16 i) (mont_term: crypto.h) */
#ifdef BN_ASM
extern void __cdecl redc(limb *t, unsigned n, limb minv, const mont_term *term, unsigned nterms);
#else
static void redc(limb *t, unsigned n, limb minv, const mont_term *term, unsigned nterms)
{
    unsigned i, k;
    for (i = 0; i < n; i++) {
        limb *ti = t + i, m = (limb)((uint32_t)ti[0] * minv);
        for (k = 0; m && k < nterms; k++) {
            uint32_t v = (uint32_t)m * term[k].mult;
            limb *p = ti + term[k].limb;
            if (!term[k].neg)
                for (; v; v >>= 16) {
                    v += *p;
                    *p++ = (limb)v;
                }
            else
                for (; v; p++) {
                    limb x = *p;
                    *p = (limb)(x - (limb)v);
                    v = (v >> 16) + (x < (limb)v);
                }
        }
    }
}
#endif

/* The end of a square: t (the products a[i] a[j], i < j) doubled, the
   squares a[i]^2 added; 2n limbs, the carry in t[2n] */
#ifdef BN_ASM
extern void __cdecl sqrfix(limb *t, const limb *a, unsigned n);
#else
static void sqrfix(limb *t, const limb *a, unsigned n)
{
    uint32_t carry = 0;
    unsigned i;
    for (i = 0; i < 2 * n; i++) {
        uint32_t sq = (uint32_t)a[i / 2] * a[i / 2];
        uint32_t v = ((uint32_t)t[i] << 1) + carry + (i & 1 ? sq >> 16 : sq & 0xffff);
        carry = v >> 16;
        t[i] = (limb)v;
    }
    t[2 * n] = (limb)carry;
}
#endif

void bn_from_bytes(limb *r, unsigned n, const uint8_t *b, unsigned len)
{
    unsigned i;
    memset(r, 0, n * sizeof(limb));
    for (i = 0; i < len && i < 2 * n; i++)
        r[i / 2] |= (limb)((unsigned)b[len - 1 - i] << (8 * (i & 1)));
}

void bn_to_bytes(uint8_t *b, unsigned len, const limb *a, unsigned n)
{
    unsigned i;
    for (i = 0; i < len; i++)
        b[len - 1 - i] = i < 2 * n ? (uint8_t)(a[i / 2] >> (8 * (i & 1))) : 0;
}

int bn_cmp(const limb *a, const limb *b, unsigned n)
{
    while (n--)
        if (a[n] != b[n])
            return a[n] < b[n] ? -1 : 1;
    return 0;
}

int bn_zero(const limb *a, unsigned n)
{
    while (n--)
        if (a[n])
            return 0;
    return 1;
}

/* r = a - b, the borrow */
static limb sub(limb *r, const limb *a, const limb *b, unsigned n)
{
    uint32_t c = 0;
    unsigned i;
    for (i = 0; i < n; i++) {
        c = (uint32_t)a[i] - b[i] - c;
        r[i] = (limb)c;
        c = (c >> 16) & 1;
    }
    return (limb)c;
}

static limb add(limb *r, const limb *a, const limb *b, unsigned n)
{
    uint32_t c = 0;
    unsigned i;
    for (i = 0; i < n; i++) {
        c += (uint32_t)a[i] + b[i];
        r[i] = (limb)c;
        c >>= 16;
    }
    return (limb)c;
}

void mod_add(const mont_ctx *c, limb *r, const limb *a, const limb *b)
{
    if (add(r, a, b, c->n) || bn_cmp(r, c->m, c->n) >= 0)
        sub(r, r, c->m, c->n);
}

void mod_sub(const mont_ctx *c, limb *r, const limb *a, const limb *b)
{
    if (sub(r, a, b, c->n))
        add(r, r, c->m, c->n);
}

/* t (2n + 2 limbs) / R mod m, into r */
static void reduce(const mont_ctx *c, limb *t, limb *r)
{
    unsigned n = c->n, i, k;
    if (c->nterms)
        redc(t, n, c->minv, c->term, c->nterms);
    else
        for (i = 0; i < n; i++) {
            limb carry = muladd(t + i, c->m, (limb)((uint32_t)t[i] * c->minv), n);
            for (k = i + n; carry; k++) {       /* (it ends within t) */
                uint32_t s = (uint32_t)t[k] + carry;
                t[k] = (limb)s;
                carry = (limb)(s >> 16);
            }
        }
    if (t[2 * n] || bn_cmp(t + n, c->m, n) >= 0)
        sub(t + n, t + n, c->m, n);
    memcpy(r, t + n, n * sizeof(limb));
}

void mont_mul(const mont_ctx *c, limb *r, const limb *a, const limb *b)
{
    limb t[2 * BN_MAX + 2];
    unsigned n = c->n, i;
    memset(t, 0, (2 * n + 2) * sizeof(limb));
    for (i = 0; i < n; i++)
        t[i + n] = muladd(t + i, a, b[i], n);
    reduce(c, t, r);
}

/* a^2: the products a[i] a[j], i < j, twice, and the squares */
void mont_sqr(const mont_ctx *c, limb *r, const limb *a)
{
    limb t[2 * BN_MAX + 2];
    unsigned n = c->n, i;
    memset(t, 0, (2 * n + 2) * sizeof(limb));
    for (i = 0; i + 1 < n; i++)
        t[i + n] = muladd(t + 2 * i + 1, a + i + 1, a[i], n - 1 - i);
    sqrfix(t, a, n);
    reduce(c, t, r);
}

void mont_init(mont_ctx *c, const limb *m, unsigned n)
{
    limb x = m[0];
    unsigned i, s, j;
    c->n = n;
    c->nterms = 0;
    memcpy(c->m, m, n * sizeof(limb));
    for (i = 0; i < 4; i++)                     /* m^-1 mod 2^16, Newton's way */
        x = (limb)((uint32_t)x * (limb)(2u - (limb)((uint32_t)m[0] * x)));
    c->minv = (limb)-x;
    /* R^2 mod m: R 2^j (R mod m, doubled j times), squared s times, as
       16n = j 2^s, j odd */
    memset(c->r2, 0, sizeof c->r2);
    if (m[n - 1] & 0x8000) {                    /* R mod m = R - m */
        sub(c->r2, c->r2, m, n);
        j = 0;
    } else {
        c->r2[0] = 1;
        j = 16 * n;
    }
    for (s = 0, i = 16 * n; !(i & 1); i >>= 1)
        s++;
    for (j += i; j; j--)
        mod_add(c, c->r2, c->r2, c->r2);
    while (s--)
        mont_sqr(c, c->r2, c->r2);
}

void mont_to(const mont_ctx *c, limb *r, const limb *a)
{
    mont_mul(c, r, a, c->r2);
}

void mont_from(const mont_ctx *c, limb *r, const limb *a)
{
    limb one[BN_MAX];
    memset(one, 0, c->n * sizeof(limb));
    one[0] = 1;
    mont_mul(c, r, a, one);
}

void mont_one(const mont_ctx *c, limb *r)
{
    limb one[BN_MAX];
    memset(one, 0, c->n * sizeof(limb));
    one[0] = 1;
    mont_to(c, r, one);
}

void mont_sparse(mont_ctx *c, const mont_term *t, unsigned n)
{
    memcpy(c->term, t, n * sizeof *t);
    c->nterms = n;
}

/* r = a^e, a and r in Montgomery's form, e big-endian bytes */
void mont_exp(const mont_ctx *c, limb *r, const limb *a, const uint8_t *e, unsigned elen)
{
    limb x[BN_MAX], base[BN_MAX];
    unsigned i;
    int bit;
    memcpy(base, a, c->n * sizeof(limb));
    mont_one(c, x);
    for (i = 0; i < elen; i++)
        for (bit = 7; bit >= 0; bit--) {
            mont_sqr(c, x, x);
            if (e[i] >> bit & 1)
                mont_mul(c, x, x, base);
        }
    memcpy(r, x, c->n * sizeof(limb));
}
