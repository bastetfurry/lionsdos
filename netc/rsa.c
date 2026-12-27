/* SPDX-License-Identifier: GPL-3.0-only */
/* RSA's signature check (RFC 8017): PKCS #1 v1.5 (certificates) and PSS
   (TLS 1.3's CertificateVerify), up to 4096 bits */
#include <string.h>
#include "crypto.h"

/* em = sig^e mod n, as many bytes as n; nonzero if it cannot be */
static int public_op(const uint8_t *n, unsigned nlen, const uint8_t *e, unsigned elen,
                     const uint8_t *sig, unsigned slen, uint8_t *em)
{
    static mont_ctx c;
    static limb m[BN_MAX], x[BN_MAX];
    unsigned limbs;
    while (nlen && !*n) {
        n++;
        nlen--;
    }
    while (slen > nlen && !*sig) {
        sig++;
        slen--;
    }
    limbs = (nlen + 1) / 2;
    if (!nlen || limbs > BN_MAX || slen > nlen || !(n[nlen - 1] & 1))
        return -1;
    bn_from_bytes(m, limbs, n, nlen);
    bn_from_bytes(x, limbs, sig, slen);
    if (bn_cmp(x, m, limbs) >= 0)
        return -1;
    mont_init(&c, m, limbs);
    mont_to(&c, x, x);
    mont_exp(&c, x, x, e, elen);
    mont_from(&c, x, x);
    bn_to_bytes(em, nlen, x, limbs);
    return 0;
}

/* DigestInfo's start, before the hash (RFC 8017, 9.2, note 1) */
static const uint8_t di256[] = { 0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
    0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20 };
static const uint8_t di384[] = { 0x30, 0x41, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
    0x65, 0x03, 0x04, 0x02, 0x02, 0x05, 0x00, 0x04, 0x30 };
static const uint8_t di512[] = { 0x30, 0x51, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
    0x65, 0x03, 0x04, 0x02, 0x03, 0x05, 0x00, 0x04, 0x40 };

static uint8_t em[512];

int rsa_verify_pkcs1(const uint8_t *n, unsigned nlen, const uint8_t *e, unsigned elen,
                     const hash *h, const uint8_t *digest, const uint8_t *sig, unsigned slen)
{
    const uint8_t *di = h == &sha256 ? di256 : h == &sha384 ? di384 : di512;
    unsigned dlen = sizeof di256, tlen, i;
    while (nlen && !*n) {
        n++;
        nlen--;
    }
    if (public_op(n, nlen, e, elen, sig, slen, em))
        return -1;
    tlen = dlen + h->size;              /* 00 01 FF.. 00 DigestInfo hash */
    if (nlen < tlen + 11 || em[0] != 0 || em[1] != 1)
        return -1;
    for (i = 2; i < nlen - tlen - 1; i++)
        if (em[i] != 0xff)
            return -1;
    if (em[i++] != 0 || memcmp(em + i, di, dlen) || memcmp(em + i + dlen, digest, h->size))
        return -1;
    return 0;
}

/* PSS with MGF1 of the same hash, the salt as long as it */
int rsa_verify_pss(const uint8_t *n, unsigned nlen, const uint8_t *e, unsigned elen,
                   const hash *h, const uint8_t *digest, const uint8_t *sig, unsigned slen)
{
    static const uint8_t zeros[8];
    uint8_t hh[HASH_MAX], mask[HASH_MAX], ctr[4];
    hash_ctx c;
    unsigned hl = h->size, bits, emlen, dblen, i, j;
    uint8_t *em1;
    while (nlen && !*n) {
        n++;
        nlen--;
    }
    if (!nlen || public_op(n, nlen, e, elen, sig, slen, em))
        return -1;
    for (bits = 8 * nlen, i = 0x80; i && !(n[0] & i); i >>= 1)
        bits--;
    bits--;                             /* emBits = modBits - 1 */
    emlen = (bits + 7) / 8;
    em1 = em + nlen - emlen;            /* (a leading zero byte, if any) */
    if (nlen != emlen && em[0])
        return -1;
    if (emlen < 2 * hl + 2 || em1[emlen - 1] != 0xbc)
        return -1;
    dblen = emlen - hl - 1;
    if (em1[0] & (uint8_t)(0xff00 >> (8 * emlen - bits)))
        return -1;
    for (i = 0; i < dblen; i += hl) {   /* DB = maskedDB ^ MGF1(H) */
        ctr[0] = 0; ctr[1] = 0;
        ctr[2] = (uint8_t)(i / hl >> 8);
        ctr[3] = (uint8_t)(i / hl);
        h->init(&c);
        h->update(&c, em1 + dblen, hl);
        h->update(&c, ctr, 4);
        h->final(&c, mask);
        for (j = 0; j < hl && i + j < dblen; j++)
            em1[i + j] ^= mask[j];
    }
    em1[0] &= (uint8_t)(0xff >> (8 * emlen - bits));
    for (i = 0; i < dblen - hl - 1; i++)     /* PS, then 01, then the salt */
        if (em1[i])
            return -1;
    if (em1[i] != 1)
        return -1;
    h->init(&c);                        /* H' = Hash(0^8 || mHash || salt) */
    h->update(&c, zeros, 8);
    h->update(&c, digest, hl);
    h->update(&c, em1 + dblen - hl, hl);
    h->final(&c, hh);
    return memcmp(hh, em1 + dblen, hl) ? -1 : 0;
}
