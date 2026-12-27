/* SPDX-License-Identifier: GPL-3.0-only */
/* The cryptography for TLS and SSH: hashes, MACs, the cipher, the curves,
   RSA. Portable C (int may be 16 bits); the hosts's compiler runs the test
   vectors too (netc/test.c). Not constant-time: it checks and talks, it
   keeps no long-lived secrets on a shared machine. */
#ifndef CRYPTO_H
#define CRYPTO_H
#include <stdint.h>
#include <stddef.h>

/* ---- hashes (FIPS 180-4) ---- */
typedef struct { uint32_t h[8], lo, hi; uint8_t buf[64]; unsigned n; } sha256_ctx;
typedef struct { uint64_t h[8]; uint32_t lo, hi; uint8_t buf[128]; unsigned n, out; } sha512_ctx;

typedef struct hash {
    unsigned size, block;
    void (*init)(void *ctx);
    void (*update)(void *ctx, const void *data, unsigned len);
    void (*final)(void *ctx, uint8_t *out);
} hash;
extern const hash sha256, sha384, sha512;
typedef union { sha256_ctx s256; sha512_ctx s512; } hash_ctx;
#define HASH_MAX 64

void sha256_init(void *c);
void sha256_update(void *c, const void *data, unsigned len);
void sha256_final(void *c, uint8_t *out);
void sha384_init(void *c);
void sha512_init(void *c);
void sha512_update(void *c, const void *data, unsigned len);
void sha512_final(void *c, uint8_t *out);
void hash_once(const hash *h, const void *data, unsigned len, uint8_t *out);

/* ---- HMAC (RFC 2104), HKDF (RFC 5869) ---- */
typedef struct { const hash *h; hash_ctx inner, outer; } hmac_ctx;
void hmac_init(hmac_ctx *c, const hash *h, const uint8_t *key, unsigned klen);
void hmac_update(hmac_ctx *c, const void *data, unsigned len);
void hmac_final(hmac_ctx *c, uint8_t *out);
void hmac(const hash *h, const uint8_t *key, unsigned klen, const void *data, unsigned len,
          uint8_t *out);
void hkdf_extract(const hash *h, const uint8_t *salt, unsigned slen, const uint8_t *ikm,
                  unsigned ilen, uint8_t *prk);
void hkdf_expand(const hash *h, const uint8_t *prk, const uint8_t *info, unsigned ilen,
                 uint8_t *out, unsigned len);

/* ---- ChaCha20, Poly1305 (RFC 8439) ---- */
void chacha20_block(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12],
                    uint8_t out[64]);
void chacha20_xor(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12],
                  uint8_t *buf, unsigned len);
typedef struct { uint16_t r[8], s[8], h[9]; uint8_t buf[16]; unsigned n; } poly1305_ctx;
void poly1305_init(poly1305_ctx *p, const uint8_t key[32]);
void poly1305_update(poly1305_ctx *p, const uint8_t *m, unsigned len);
void poly1305_final(poly1305_ctx *p, uint8_t tag[16]);
/* The AEAD: encrypts buf in place and writes the tag; or checks the tag and
   decrypts, nonzero if it does not match (buf untouched then) */
void aead_seal(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad,
               unsigned alen, uint8_t *buf, unsigned len, uint8_t tag[16]);
int aead_open(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad,
              unsigned alen, uint8_t *buf, unsigned len, const uint8_t tag[16]);

/* ---- numbers, in 16-bit limbs, the lowest first ---- */
typedef uint16_t limb;
#define BN_MAX 256                      /* 4096 bits */
/* a prime's term: + or - mult 2^(16 limb); those that add first */
typedef struct { uint8_t limb, neg; uint16_t mult; } mont_term;
typedef struct {
    unsigned n;                         /* limbs */
    limb minv;                          /* -m^-1 mod 2^16 */
    limb m[BN_MAX], r2[BN_MAX];         /* m, R^2 mod m (R = 2^(16n)) */
    unsigned nterms;                    /* m as a few powers of 2, for the curves' */
    mont_term term[6];                  /* primes: no multiplying to reduce */
} mont_ctx;
void bn_from_bytes(limb *r, unsigned n, const uint8_t *b, unsigned len);
void bn_to_bytes(uint8_t *b, unsigned len, const limb *a, unsigned n);
int bn_cmp(const limb *a, const limb *b, unsigned n);
int bn_zero(const limb *a, unsigned n);
void mont_init(mont_ctx *c, const limb *m, unsigned n);
void mont_sparse(mont_ctx *c, const mont_term *t, unsigned n);
void mont_mul(const mont_ctx *c, limb *r, const limb *a, const limb *b);
void mont_sqr(const mont_ctx *c, limb *r, const limb *a);
void mont_to(const mont_ctx *c, limb *r, const limb *a);
void mont_from(const mont_ctx *c, limb *r, const limb *a);
void mont_one(const mont_ctx *c, limb *r);
void mod_add(const mont_ctx *c, limb *r, const limb *a, const limb *b);
void mod_sub(const mont_ctx *c, limb *r, const limb *a, const limb *b);
void mont_exp(const mont_ctx *c, limb *r, const limb *a, const uint8_t *e, unsigned elen);

/* ---- X25519 (RFC 7748) ---- */
void x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]);
void x25519_base(uint8_t out[32], const uint8_t scalar[32]);

/* ---- Ed25519 (RFC 8032): the key is the 32-byte seed ---- */
void ed25519_public(uint8_t pub[32], const uint8_t seed[32]);
void ed25519_sign(uint8_t sig[64], const uint8_t seed[32], const uint8_t pub[32],
                  const uint8_t *m, unsigned len);
int ed25519_verify(const uint8_t pub[32], const uint8_t *m, unsigned len,
                   const uint8_t sig[64]);              /* 0 if good */
/* ---- ECDSA on P-256 and P-384 (FIPS 186-4), RSA (RFC 8017) ---- */
enum { P256, P384 };
/* key: the point, 04 x y; r and s as many bytes as the curve has; hash: the
   message's hash. 0 if the signature is good */
int ecdsa_verify(int curve, const uint8_t *key, unsigned klen, const uint8_t *hash,
                 unsigned hlen, const uint8_t *r, const uint8_t *s);
/* The DER form, SEQUENCE { INTEGER r, INTEGER s } */
int ecdsa_verify_der(int curve, const uint8_t *key, unsigned klen, const uint8_t *hash,
                     unsigned hlen, const uint8_t *sig, unsigned slen);
/* PKCS #1 v1.5 and PSS (salt as long as the hash); n, e big-endian */
int rsa_verify_pkcs1(const uint8_t *n, unsigned nlen, const uint8_t *e, unsigned elen,
                     const hash *h, const uint8_t *digest, const uint8_t *sig, unsigned slen);
int rsa_verify_pss(const uint8_t *n, unsigned nlen, const uint8_t *e, unsigned elen,
                   const hash *h, const uint8_t *digest, const uint8_t *sig, unsigned slen);

/* ---- what the tools need to be told ---- */
void crypto_wipe(void *p, unsigned len);
#endif
