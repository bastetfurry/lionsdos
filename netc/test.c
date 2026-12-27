/* SPDX-License-Identifier: GPL-3.0-only */
/* CRYPTEST: the cryptography against tools/mktestvec.py's vectors, each
   with how long it took. On the host (make cryptest-host) and on DOS
   (CRYPTEST.EXE). Errorlevel: how many failed */
#include <stdio.h>
#include <string.h>
#include <time.h>
#include "crypto.h"
#include "testvec.h"

static int failed;
static clock_t t0;

static void start(void)
{
    t0 = clock();
}

static void check(const char *name, int ok)
{
    unsigned long ms = (unsigned long)(clock() - t0) * 1000 / CLOCKS_PER_SEC;
    printf("%-22s %s %8lu ms\n", name, ok ? "ok  " : "FAIL", ms);
    if (!ok)
        failed++;
}

static uint8_t buf[512];

static void hashes(void)
{
    static const uint8_t *msg[] = { msg0, msg1, msg2, msg3 };
    static const unsigned len[] = { msg0_len, msg1_len, msg2_len, msg3_len };
    static const uint8_t *want[3][4] = {
        { sha256_0, sha256_1, sha256_2, sha256_3 },
        { sha384_0, sha384_1, sha384_2, sha384_3 },
        { sha512_0, sha512_1, sha512_2, sha512_3 } };
    const hash *h[3] = { &sha256, &sha384, &sha512 };
    static const char *name[3] = { "sha256", "sha384", "sha512" };
    unsigned i, j;
    for (j = 0; j < 3; j++) {
        int ok = 1;
        start();
        for (i = 0; i < 4; i++) {
            hash_ctx c;
            unsigned k;
            h[j]->init(&c);             /* (in pieces of 7: buffering) */
            for (k = 0; k < len[i]; k += 7)
                h[j]->update(&c, msg[i] + k, len[i] - k < 7 ? len[i] - k : 7);
            h[j]->final(&c, buf);
            ok &= !memcmp(buf, want[j][i], h[j]->size);
        }
        check(name[j], ok);
    }
    start();
    hmac(&sha256, (const uint8_t *)"Jefe", 4, "what do ya want for nothing?", 28, buf);
    check("hmac-sha256", !memcmp(buf, hmac_sha256_short, 32));
    start();
    hmac(&sha384, (const uint8_t *)"Jefe", 4, "what do ya want for nothing?", 28, buf);
    check("hmac-sha384", !memcmp(buf, hmac_sha384_short, 48));
    {
        uint8_t key[200];
        for (i = 0; i < 200; i++)
            key[i] = (uint8_t)i;
        start();
        hmac(&sha256, key, 200, msg3, msg3_len, buf);
        check("hmac-sha256 long key", !memcmp(buf, hmac_sha256_long, 32));
        start();
        hmac(&sha384, key, 200, msg3, msg3_len, buf);
        check("hmac-sha384 long key", !memcmp(buf, hmac_sha384_long, 48));
    }
    start();
    hkdf_extract(&sha256, hkdf_salt, hkdf_salt_len, hkdf_ikm, hkdf_ikm_len, buf);
    i = !memcmp(buf, hkdf_prk, 32);
    hkdf_expand(&sha256, buf, hkdf_info, hkdf_info_len, buf + 32, 42);
    check("hkdf", i && !memcmp(buf + 32, hkdf_okm, 42));
}

static void aead(void)
{
    uint8_t tag[16];
    int ok;
    start();
    memcpy(buf, aead_pt, aead_pt_len);
    aead_seal(aead_key, aead_nonce, aead_aad, aead_aad_len, buf, aead_pt_len, tag);
    ok = !memcmp(buf, aead_ct, aead_pt_len) && !memcmp(tag, aead_ct + aead_pt_len, 16);
    check("chacha20-poly1305", ok);
    start();
    ok = !aead_open(aead_key, aead_nonce, aead_aad, aead_aad_len, buf, aead_pt_len, tag)
         && !memcmp(buf, aead_pt, aead_pt_len);
    buf[7] ^= 1;
    ok &= aead_open(aead_key, aead_nonce, aead_aad, aead_aad_len, buf, aead_pt_len, tag) != 0;
    check("chacha20-poly1305 open", ok);
}

static void curves(void)
{
    uint8_t pub[32], shared[32];
    int ok;
    start();
    x25519_base(pub, x_a);
    check("x25519 public", !memcmp(pub, x_apub, 32));
    start();
    x25519(shared, x_b, x_apub);
    check("x25519 shared", !memcmp(shared, x_shared, 32));

    start();
    ok = !ecdsa_verify(P256, ec_p256_key, ec_p256_key_len, ec_p256_hash, ec_p256_hash_len,
                       ec_p256_r, ec_p256_s);
    check("ecdsa p256", ok);
    start();
    ok = !ecdsa_verify_der(P384, ec_p384_key, ec_p384_key_len, ec_p384_hash, ec_p384_hash_len,
                           ec_p384_der, ec_p384_der_len);
    check("ecdsa p384 (der)", ok);
    start();
    ok = !ecdsa_verify(P384, ec_p384s_key, ec_p384s_key_len, ec_p384s_hash, ec_p384s_hash_len,
                       ec_p384s_r, ec_p384s_s);
    check("ecdsa p384 sha256", ok);
    memcpy(buf, ec_p256_hash, 32);
    buf[0] ^= 0x80;
    start();
    ok = ecdsa_verify(P256, ec_p256_key, ec_p256_key_len, buf, 32, ec_p256_r, ec_p256_s) != 0;
    check("ecdsa p256 bad", ok);
}

static void rsa(void)
{
    start();
    check("rsa 2048 pkcs1", !rsa_verify_pkcs1(rsa2048_n, rsa2048_n_len, rsa2048_e,
          rsa2048_e_len, &sha256, rsa2048_hash, rsa2048_sig, rsa2048_sig_len));
    start();
    check("rsa 2048 pss", !rsa_verify_pss(pss2048_n, pss2048_n_len, pss2048_e,
          pss2048_e_len, &sha256, pss2048_hash, pss2048_sig, pss2048_sig_len));
    start();
    check("rsa 4096 pkcs1 sha384", !rsa_verify_pkcs1(rsa4096_n, rsa4096_n_len, rsa4096_e,
          rsa4096_e_len, &sha384, rsa4096_hash, rsa4096_sig, rsa4096_sig_len));
    memcpy(buf, rsa2048_hash, 32);
    buf[31] ^= 1;
    start();
    check("rsa 2048 bad", rsa_verify_pkcs1(rsa2048_n, rsa2048_n_len, rsa2048_e,
          rsa2048_e_len, &sha256, buf, rsa2048_sig, rsa2048_sig_len) != 0);
}

int main(void)
{
    hashes();
    aead();
    curves();
    rsa();
    printf(failed ? "%d FAILED\n" : "all ok\n", failed);
    return failed;
}
