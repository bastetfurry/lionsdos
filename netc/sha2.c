/* SPDX-License-Identifier: GPL-3.0-only */
/* SHA-256, SHA-384, SHA-512 (FIPS 180-4); HMAC, HKDF */
#include <string.h>
#include "crypto.h"
#include "sha2tab.h"

#define ROR32(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
#define ROR64(x, n) (((x) >> (n)) | ((x) << (64 - (n))))

static uint32_t be32(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

/* ---- SHA-256 ---- */

static void block256(sha256_ctx *c, const uint8_t *p)
{
    uint32_t w[16], s[8], t1, t2;
    unsigned i;
    for (i = 0; i < 16; i++)
        w[i] = be32(p + 4 * i);
    memcpy(s, c->h, sizeof s);
    for (i = 0; i < 64; i++) {
        if (i >= 16) {
            uint32_t a = w[(i + 1) & 15], b = w[(i + 14) & 15];
            w[i & 15] += (ROR32(a, 7) ^ ROR32(a, 18) ^ (a >> 3)) + w[(i + 9) & 15]
                       + (ROR32(b, 17) ^ ROR32(b, 19) ^ (b >> 10));
        }
        t1 = s[7] + (ROR32(s[4], 6) ^ ROR32(s[4], 11) ^ ROR32(s[4], 25))
           + ((s[4] & s[5]) ^ (~s[4] & s[6])) + K256[i] + w[i & 15];
        t2 = (ROR32(s[0], 2) ^ ROR32(s[0], 13) ^ ROR32(s[0], 22))
           + ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
        memmove(s + 1, s, 7 * sizeof s[0]);
        s[4] += t1;
        s[0] = t1 + t2;
    }
    for (i = 0; i < 8; i++)
        c->h[i] += s[i];
}

void sha256_init(void *ctx)
{
    sha256_ctx *c = ctx;
    memcpy(c->h, H256, sizeof c->h);
    c->lo = c->hi = 0;
    c->n = 0;
}

void sha256_update(void *ctx, const void *data, unsigned len)
{
    sha256_ctx *c = ctx;
    const uint8_t *p = data;
    uint32_t bits = (uint32_t)len << 3;
    c->hi += (uint32_t)len >> 29;
    c->lo += bits;
    if (c->lo < bits)
        c->hi++;
    while (len) {
        unsigned take = 64 - c->n;
        if (take > len)
            take = len;
        memcpy(c->buf + c->n, p, take);
        c->n += take;
        p += take;
        len -= take;
        if (c->n == 64) {
            block256(c, c->buf);
            c->n = 0;
        }
    }
}

void sha256_final(void *ctx, uint8_t *out)
{
    sha256_ctx *c = ctx;
    uint32_t lo = c->lo, hi = c->hi;
    unsigned i;
    static const uint8_t pad = 0x80;
    uint8_t len[8];
    put32(len, hi);
    put32(len + 4, lo);
    sha256_update(c, &pad, 1);
    while (c->n != 56) {
        static const uint8_t zero = 0;
        sha256_update(c, &zero, 1);
    }
    sha256_update(c, len, 8);
    for (i = 0; i < 8; i++)
        put32(out + 4 * i, c->h[i]);
}

/* ---- SHA-512, SHA-384 ---- */

static void block512(sha512_ctx *c, const uint8_t *p)
{
    uint64_t w[16], s[8], t1, t2;
    unsigned i;
    for (i = 0; i < 16; i++)
        w[i] = (uint64_t)be32(p + 8 * i) << 32 | be32(p + 8 * i + 4);
    memcpy(s, c->h, sizeof s);
    for (i = 0; i < 80; i++) {
        if (i >= 16) {
            uint64_t a = w[(i + 1) & 15], b = w[(i + 14) & 15];
            w[i & 15] += (ROR64(a, 1) ^ ROR64(a, 8) ^ (a >> 7)) + w[(i + 9) & 15]
                       + (ROR64(b, 19) ^ ROR64(b, 61) ^ (b >> 6));
        }
        t1 = s[7] + (ROR64(s[4], 14) ^ ROR64(s[4], 18) ^ ROR64(s[4], 41))
           + ((s[4] & s[5]) ^ (~s[4] & s[6])) + K512[i] + w[i & 15];
        t2 = (ROR64(s[0], 28) ^ ROR64(s[0], 34) ^ ROR64(s[0], 39))
           + ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
        memmove(s + 1, s, 7 * sizeof s[0]);
        s[4] += t1;
        s[0] = t1 + t2;
    }
    for (i = 0; i < 8; i++)
        c->h[i] += s[i];
}

void sha512_init(void *ctx)
{
    sha512_ctx *c = ctx;
    memcpy(c->h, H512, sizeof c->h);
    c->lo = c->hi = 0;
    c->n = 0;
    c->out = 64;
}

void sha384_init(void *ctx)
{
    sha512_ctx *c = ctx;
    memcpy(c->h, H384, sizeof c->h);
    c->lo = c->hi = 0;
    c->n = 0;
    c->out = 48;
}

void sha512_update(void *ctx, const void *data, unsigned len)
{
    sha512_ctx *c = ctx;
    const uint8_t *p = data;
    uint32_t bits = (uint32_t)len << 3;
    c->hi += (uint32_t)len >> 29;
    c->lo += bits;
    if (c->lo < bits)
        c->hi++;
    while (len) {
        unsigned take = 128 - c->n;
        if (take > len)
            take = len;
        memcpy(c->buf + c->n, p, take);
        c->n += take;
        p += take;
        len -= take;
        if (c->n == 128) {
            block512(c, c->buf);
            c->n = 0;
        }
    }
}

void sha512_final(void *ctx, uint8_t *out)
{
    sha512_ctx *c = ctx;
    uint8_t len[16];
    unsigned i;
    static const uint8_t pad = 0x80, zero = 0;
    memset(len, 0, 8);
    put32(len + 8, c->hi);
    put32(len + 12, c->lo);
    sha512_update(c, &pad, 1);
    while (c->n != 112)
        sha512_update(c, &zero, 1);
    sha512_update(c, len, 16);
    for (i = 0; i < c->out / 8; i++) {
        put32(out + 8 * i, (uint32_t)(c->h[i] >> 32));
        put32(out + 8 * i + 4, (uint32_t)c->h[i]);
    }
}

const hash sha256 = { 32, 64, sha256_init, sha256_update, sha256_final };
const hash sha384 = { 48, 128, sha384_init, sha512_update, sha512_final };
const hash sha512 = { 64, 128, sha512_init, sha512_update, sha512_final };

void hash_once(const hash *h, const void *data, unsigned len, uint8_t *out)
{
    hash_ctx c;
    h->init(&c);
    h->update(&c, data, len);
    h->final(&c, out);
}

/* ---- HMAC, HKDF ---- */

void hmac_init(hmac_ctx *c, const hash *h, const uint8_t *key, unsigned klen)
{
    uint8_t k[128];
    unsigned i;
    c->h = h;
    memset(k, 0, sizeof k);
    if (klen > h->block)
        hash_once(h, key, klen, k);
    else
        memcpy(k, key, klen);
    for (i = 0; i < h->block; i++)
        k[i] ^= 0x36;
    h->init(&c->inner);
    h->update(&c->inner, k, h->block);
    for (i = 0; i < h->block; i++)
        k[i] ^= 0x36 ^ 0x5c;
    h->init(&c->outer);
    h->update(&c->outer, k, h->block);
    crypto_wipe(k, sizeof k);
}

void hmac_update(hmac_ctx *c, const void *data, unsigned len)
{
    c->h->update(&c->inner, data, len);
}

void hmac_final(hmac_ctx *c, uint8_t *out)
{
    uint8_t in[HASH_MAX];
    c->h->final(&c->inner, in);
    c->h->update(&c->outer, in, c->h->size);
    c->h->final(&c->outer, out);
}

void hmac(const hash *h, const uint8_t *key, unsigned klen, const void *data, unsigned len,
          uint8_t *out)
{
    hmac_ctx c;
    hmac_init(&c, h, key, klen);
    hmac_update(&c, data, len);
    hmac_final(&c, out);
}

void hkdf_extract(const hash *h, const uint8_t *salt, unsigned slen, const uint8_t *ikm,
                  unsigned ilen, uint8_t *prk)
{
    static const uint8_t zeros[HASH_MAX];
    if (!salt) {
        salt = zeros;
        slen = h->size;
    }
    hmac(h, salt, slen, ikm, ilen, prk);
}

void hkdf_expand(const hash *h, const uint8_t *prk, const uint8_t *info, unsigned ilen,
                 uint8_t *out, unsigned len)
{
    uint8_t t[HASH_MAX];
    unsigned tlen = 0;
    uint8_t i = 1;
    while (len) {
        hmac_ctx c;
        unsigned take = len < h->size ? len : h->size;
        hmac_init(&c, h, prk, h->size);
        hmac_update(&c, t, tlen);
        hmac_update(&c, info, ilen);
        hmac_update(&c, &i, 1);
        hmac_final(&c, t);
        tlen = h->size;
        memcpy(out, t, take);
        out += take;
        len -= take;
        i++;
    }
}

void crypto_wipe(void *p, unsigned len)
{
    volatile uint8_t *q = p;
    while (len--)
        *q++ = 0;
}
