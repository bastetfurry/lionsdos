/* SPDX-License-Identifier: GPL-3.0-only */
/* ChaCha20, Poly1305 and their AEAD (RFC 8439). Poly1305 counts in 16-bit
   limbs: products of two fit 32 bits, as the 8086 makes them */
#include <string.h>
#include "crypto.h"

#define ROL(x, n) (((x) << (n)) | ((x) >> (32 - (n))))

static uint32_t le32(const uint8_t *p)
{
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

#define QR(a, b, c, d) \
    x[a] += x[b]; x[d] ^= x[a]; x[d] = ROL(x[d], 16); \
    x[c] += x[d]; x[b] ^= x[c]; x[b] = ROL(x[b], 12); \
    x[a] += x[b]; x[d] ^= x[a]; x[d] = ROL(x[d], 8);  \
    x[c] += x[d]; x[b] ^= x[c]; x[b] = ROL(x[b], 7)

void chacha20_block(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12],
                    uint8_t out[64])
{
    uint32_t in[16], x[16];
    unsigned i;
    in[0] = 0x61707865UL; in[1] = 0x3320646eUL; in[2] = 0x79622d32UL; in[3] = 0x6b206574UL;
    for (i = 0; i < 8; i++)
        in[4 + i] = le32(key + 4 * i);
    in[12] = counter;
    for (i = 0; i < 3; i++)
        in[13 + i] = le32(nonce + 4 * i);
    memcpy(x, in, sizeof x);
    for (i = 0; i < 10; i++) {
        QR(0, 4, 8, 12); QR(1, 5, 9, 13); QR(2, 6, 10, 14); QR(3, 7, 11, 15);
        QR(0, 5, 10, 15); QR(1, 6, 11, 12); QR(2, 7, 8, 13); QR(3, 4, 9, 14);
    }
    for (i = 0; i < 16; i++) {
        uint32_t v = x[i] + in[i];
        out[4 * i] = (uint8_t)v;
        out[4 * i + 1] = (uint8_t)(v >> 8);
        out[4 * i + 2] = (uint8_t)(v >> 16);
        out[4 * i + 3] = (uint8_t)(v >> 24);
    }
}

void chacha20_xor(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12],
                  uint8_t *buf, unsigned len)
{
    uint8_t ks[64];
    while (len) {
        unsigned i, take = len < 64 ? len : 64;
        chacha20_block(key, counter++, nonce, ks);
        for (i = 0; i < take; i++)
            buf[i] ^= ks[i];
        buf += take;
        len -= take;
    }
    crypto_wipe(ks, sizeof ks);
}

/* ---- Poly1305: h = (h + m) * r mod 2^130 - 5 ---- */

static void pblock(poly1305_ctx *p, const uint8_t *m, uint16_t hibit)
{
    uint16_t t[18];
    uint32_t c = 0;
    unsigned i, j;
    for (i = 0; i < 8; i++) {
        c += (uint32_t)p->h[i] + (m[2 * i] | (unsigned)m[2 * i + 1] << 8);
        p->h[i] = (uint16_t)c;
        c >>= 16;
    }
    p->h[8] += (uint16_t)c + hibit;
    memset(t, 0, sizeof t);
    for (i = 0; i < 9; i++) {
        c = 0;
        for (j = 0; j < 8; j++) {
            c += (uint32_t)p->h[i] * p->r[j] + t[i + j];
            t[i + j] = (uint16_t)c;
            c >>= 16;
        }
        t[i + 8] = (uint16_t)c;
    }
    /* the bits from 130 up, times 5, onto the rest */
    c = 0;
    for (i = 0; i < 9; i++) {
        uint32_t high = (t[8 + i] >> 2) | (uint16_t)((uint32_t)t[9 + i] << 14);
        uint32_t low = i < 8 ? t[i] : (t[8] & 3);
        c += low + 5 * high;
        p->h[i] = (uint16_t)c;
        c >>= 16;
    }
}

void poly1305_init(poly1305_ctx *p, const uint8_t key[32])
{
    uint8_t r[16];
    unsigned i;
    memcpy(r, key, 16);
    r[3] &= 15; r[7] &= 15; r[11] &= 15; r[15] &= 15;
    r[4] &= 252; r[8] &= 252; r[12] &= 252;
    for (i = 0; i < 8; i++) {
        p->r[i] = r[2 * i] | (unsigned)r[2 * i + 1] << 8;
        p->s[i] = key[16 + 2 * i] | (unsigned)key[17 + 2 * i] << 8;
    }
    memset(p->h, 0, sizeof p->h);
    p->n = 0;
}

void poly1305_update(poly1305_ctx *p, const uint8_t *m, unsigned len)
{
    while (len) {
        unsigned take = 16 - p->n;
        if (take > len)
            take = len;
        memcpy(p->buf + p->n, m, take);
        p->n += take;
        m += take;
        len -= take;
        if (p->n == 16) {
            pblock(p, p->buf, 1);
            p->n = 0;
        }
    }
}

void poly1305_final(poly1305_ctx *p, uint8_t tag[16])
{
    uint16_t g[9];
    uint32_t c;
    unsigned i;
    if (p->n) {                         /* the last, shorter: a 1 behind it */
        memset(p->buf + p->n, 0, 16 - p->n);
        p->buf[p->n] = 1;
        pblock(p, p->buf, 0);
    }
    c = (uint32_t)(p->h[8] >> 2) * 5;   /* below 2^130 + a little */
    p->h[8] &= 3;
    for (i = 0; i < 9; i++) {
        c += p->h[i];
        p->h[i] = (uint16_t)c;
        c >>= 16;
    }
    c = 5;                              /* h - p, if that is not below 0 */
    for (i = 0; i < 9; i++) {
        c += p->h[i];
        g[i] = (uint16_t)c;
        c >>= 16;
    }
    if (g[8] >> 2)
        memcpy(p->h, g, sizeof g);
    c = 0;
    for (i = 0; i < 8; i++) {
        c += (uint32_t)p->h[i] + p->s[i];
        tag[2 * i] = (uint8_t)c;
        tag[2 * i + 1] = (uint8_t)(c >> 8);
        c >>= 16;
    }
}

/* ---- the AEAD ---- */

static void mac(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad,
                unsigned alen, const uint8_t *ct, unsigned len, uint8_t tag[16])
{
    static const uint8_t zeros[16];
    uint8_t block[64], lens[16];
    poly1305_ctx p;
    chacha20_block(key, 0, nonce, block);
    poly1305_init(&p, block);
    poly1305_update(&p, aad, alen);
    poly1305_update(&p, zeros, (16 - alen % 16) % 16);
    poly1305_update(&p, ct, len);
    poly1305_update(&p, zeros, (16 - len % 16) % 16);
    memset(lens, 0, sizeof lens);
    lens[0] = (uint8_t)alen; lens[1] = (uint8_t)(alen >> 8);
    lens[8] = (uint8_t)len; lens[9] = (uint8_t)(len >> 8);
    poly1305_update(&p, lens, 16);
    poly1305_final(&p, tag);
    crypto_wipe(block, sizeof block);
}

void aead_seal(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad,
               unsigned alen, uint8_t *buf, unsigned len, uint8_t tag[16])
{
    chacha20_xor(key, 1, nonce, buf, len);
    mac(key, nonce, aad, alen, buf, len, tag);
}

int aead_open(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad,
              unsigned alen, uint8_t *buf, unsigned len, const uint8_t tag[16])
{
    uint8_t want[16], diff = 0;
    unsigned i;
    mac(key, nonce, aad, alen, buf, len, want);
    for (i = 0; i < 16; i++)
        diff |= want[i] ^ tag[i];
    if (diff)
        return -1;
    chacha20_xor(key, 1, nonce, buf, len);
    return 0;
}
