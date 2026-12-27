/* SPDX-License-Identifier: GPL-3.0-only */
/* TLS 1.3, the client (tls.h). One cipher suite, one group: what nearly
   every server takes, and what an 8086 can do. RFC 8446's sections in the
   comments */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __WATCOMC__
#include <dos.h>
#endif
#include "crypto.h"
#include "net.h"
#include "rand.h"
#include "tls.h"
#include "x509.h"

#define MAXREC (16384 + 256)
#define MAXHS 24576
#define MAXCERTS 8

int tls_alert;
static uint8_t *rec;                    /* the record read, 5 + MAXREC */
static uint8_t *hs;                     /* handshake messages not yet taken, MAXHS */
static unsigned hslen;
static uint8_t *certmsg;                /* the Certificate message, kept, MAXHS */
static cert certs[MAXCERTS];
static sha256_ctx transcript;
static uint32_t t0;

static void step(tls *t, const char *what)
{
    if (t->verbose)
        fprintf(stderr, "* %-32s %7lu ms\n", what, (unsigned long)(net_ms() - t0));
}

/* HKDF-Expand-Label (7.1) */
static void label(const uint8_t *secret, const char *lab, const uint8_t *ctx, unsigned clen,
                  uint8_t *out, unsigned len)
{
    uint8_t info[4 + 6 + 16 + 32];
    unsigned n = (unsigned)strlen(lab), i = 0;
    info[i++] = (uint8_t)(len >> 8);
    info[i++] = (uint8_t)len;
    info[i++] = (uint8_t)(6 + n);
    memcpy(info + i, "tls13 ", 6);
    i += 6;
    memcpy(info + i, lab, n);
    i += n;
    info[i++] = (uint8_t)clen;
    memcpy(info + i, ctx, clen);
    i += clen;
    hkdf_expand(&sha256, secret, info, i, out, len);
}

static void now_hash(uint8_t out[32])
{
    sha256_ctx c = transcript;
    sha256_final(&c, out);
}

static void keys(const uint8_t *secret, uint8_t *key, uint8_t *iv)
{
    label(secret, "key", 0, 0, key, 32);
    label(secret, "iv", 0, 0, iv, 12);
}

static void nonce(uint8_t out[12], const uint8_t *iv, uint32_t seq)
{
    memcpy(out, iv, 12);
    out[8] ^= (uint8_t)(seq >> 24);
    out[9] ^= (uint8_t)(seq >> 16);
    out[10] ^= (uint8_t)(seq >> 8);
    out[11] ^= (uint8_t)seq;
}

/* ---- records (5) ---- */

static int readn(tls *t, uint8_t *p, unsigned len)
{
    while (len) {
        int n = net_recv(t->h, p, len);
        if (n <= 0)
            return n ? n : -NE_CLOSED;
        rand_add(&n, sizeof n);                 /* (when it came: the pool) */
        p += n;
        len -= (unsigned)n;
    }
    return 0;
}

/* The next record: its type, its plaintext at *data; decrypted once the keys
   are there. Change cipher spec is passed over (D.4) */
static int record(tls *t, int crypt, int *type, uint8_t **data, unsigned *len)
{
    for (;;) {
        unsigned n;
        int e;
        if ((e = readn(t, rec, 5)) != 0)
            return e;
        n = (unsigned)rec[3] << 8 | rec[4];
        if (n > MAXREC)
            return -TLS_PROTO;
        if ((e = readn(t, rec + 5, n)) != 0)
            return e;
        if (rec[0] == 20)
            continue;
        if (crypt && rec[0] == 23) {
            uint8_t iv[12];
            if (n < 17)
                return -TLS_MAC;
            nonce(iv, t->siv, t->sseq++);
            if (aead_open(t->skey, iv, rec, 5, rec + 5, n - 16, rec + 5 + n - 16))
                return -TLS_MAC;
            n -= 16;
            while (n && !rec[5 + n - 1])        /* the padding, then the type */
                n--;
            if (!n)
                return -TLS_PROTO;
            *type = rec[5 + --n];
        } else if (crypt && rec[0] != 21)
            return -TLS_PROTO;
        else
            *type = rec[0];
        *data = rec + 5;
        *len = n;
        if (*type == 21) {                      /* an alert (6) */
            if (n < 2)
                return -TLS_PROTO;
            tls_alert = rec[6];
            if (rec[6] == 0) {                  /* close_notify */
                t->ended = 1;
                return -NE_CLOSED;
            }
            return -TLS_ALERT;
        }
        return 0;
    }
}

static int send_record(tls *t, int type, const uint8_t *data, unsigned len)
{
    static uint8_t out[5 + 2048 + 1 + 16];
    while (len || type != 23) {
        unsigned take = len < 2048 ? len : 2048;
        uint8_t iv[12];
        int e;
        out[0] = 23;
        out[1] = 3;
        out[2] = 3;
        out[3] = (uint8_t)((take + 17) >> 8);
        out[4] = (uint8_t)(take + 17);
        memcpy(out + 5, data, take);
        out[5 + take] = (uint8_t)type;
        nonce(iv, t->civ, t->cseq++);
        aead_seal(t->ckey, iv, out, 5, out + 5, take + 1, out + 5 + take + 1);
        if ((e = net_send(t->h, out, 5 + take + 1 + 16)) != 0)
            return e;
        data += take;
        len -= take;
        if (type != 23)
            break;
    }
    return 0;
}

/* The next handshake message, whole: at hs, *len bytes with its 4-byte
   head; taken with take() */
static int message(tls *t, int crypt, unsigned *len)
{
    for (;;) {
        int type, e;
        uint8_t *data;
        unsigned n;
        if (hslen >= 4) {
            unsigned long need = 4 + ((unsigned long)hs[1] << 16 | (unsigned)hs[2] << 8 | hs[3]);
            if (need > MAXHS)
                return -TLS_PROTO;
            if (hslen >= need) {
                *len = (unsigned)need;
                return 0;
            }
        }
        if ((e = record(t, crypt, &type, &data, &n)) != 0)
            return e;
        if (type != 22 || hslen + n > MAXHS)
            return -TLS_PROTO;
        memcpy(hs + hslen, data, n);
        hslen += n;
    }
}

static void take(unsigned len, int hashit)
{
    if (hashit)
        sha256_update(&transcript, hs, len);
    memmove(hs, hs + len, hslen - len);
    hslen -= len;
}

/* ---- the handshake (4) ---- */

static unsigned put16(uint8_t *p, unsigned v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
    return 2;
}

static unsigned get16(const uint8_t *p)
{
    return (unsigned)p[0] << 8 | p[1];
}

static unsigned client_hello(uint8_t *m, const char *host, const uint8_t pub[32])
{
    /* RSA first: with e = 65537 its signatures are checked in a sixth of
       the time of P-384's (a server with both may take the hint) */
    static const uint8_t sigalgs[] = { 0x08, 0x04, 0x08, 0x05, 0x08, 0x06, 0x04, 0x01,
        0x05, 0x01, 0x06, 0x01, 0x04, 0x03, 0x05, 0x03 };
    unsigned hl = (unsigned)strlen(host), i = 4, ext;
    m[i++] = 3;                                 /* legacy_version */
    m[i++] = 3;
    rand_bytes(m + i, 32);                      /* random */
    i += 32;
    m[i++] = 32;                                /* legacy_session_id (D.4) */
    rand_bytes(m + i, 32);
    i += 32;
    i += put16(m + i, 2);                       /* cipher_suites */
    i += put16(m + i, 0x1303);
    m[i++] = 1;                                 /* compression: none */
    m[i++] = 0;
    ext = i;
    i += 2;
    i += put16(m + i, 0);                       /* server_name */
    i += put16(m + i, hl + 5);
    i += put16(m + i, hl + 3);
    m[i++] = 0;
    i += put16(m + i, hl);
    memcpy(m + i, host, hl);
    i += hl;
    i += put16(m + i, 10);                      /* supported_groups: x25519 */
    i += put16(m + i, 4);
    i += put16(m + i, 2);
    i += put16(m + i, 0x001d);
    i += put16(m + i, 13);                      /* signature_algorithms */
    i += put16(m + i, sizeof sigalgs + 2);
    i += put16(m + i, sizeof sigalgs);
    memcpy(m + i, sigalgs, sizeof sigalgs);
    i += sizeof sigalgs;
    i += put16(m + i, 43);                      /* supported_versions: 1.3 */
    i += put16(m + i, 3);
    m[i++] = 2;
    i += put16(m + i, 0x0304);
    i += put16(m + i, 51);                      /* key_share */
    i += put16(m + i, 38);
    i += put16(m + i, 36);
    i += put16(m + i, 0x001d);
    i += put16(m + i, 32);
    memcpy(m + i, pub, 32);
    i += 32;
    put16(m + ext, i - ext - 2);
    m[0] = 1;                                   /* ClientHello */
    m[1] = 0;
    put16(m + 2, i - 4);
    return i;
}

/* ServerHello (4.1.3): its key share; nonzero if it is not what we asked */
static int server_hello(const uint8_t *m, unsigned len, uint8_t key[32])
{
    static const uint8_t hrr[32] = { 0xcf, 0x21, 0xad, 0x74, 0xe5, 0x9a, 0x61, 0x11, 0xbe,
        0x1d, 0x8c, 0x02, 0x1e, 0x65, 0xb8, 0x91, 0xc2, 0xa2, 0x11, 0x16, 0x7a, 0xbb, 0x8c,
        0x5e, 0x07, 0x9e, 0x09, 0xe2, 0xc8, 0xa8, 0x33, 0x9c };
    const uint8_t *p = m + 4, *end = m + len;
    unsigned sid, elen;
    int version = 0, share = 0;
    if (m[0] != 2 || len < 4 + 2 + 32 + 1)
        return -TLS_PROTO;
    if (!memcmp(p + 2, hrr, 32))                /* HelloRetryRequest: x25519 not */
        return -TLS_VERSION;
    p += 2 + 32;
    sid = *p++;
    p += sid;
    if (end - p < 5 || get16(p) != 0x1303)
        return -TLS_VERSION;
    p += 3;
    elen = get16(p);
    p += 2;
    if ((unsigned)(end - p) < elen)
        return -TLS_PROTO;
    end = p + elen;
    while (end - p >= 4) {
        unsigned type = get16(p), n = get16(p + 2);
        p += 4;
        if ((unsigned)(end - p) < n)
            return -TLS_PROTO;
        if (type == 43 && n == 2 && get16(p) == 0x0304)
            version = 1;
        if (type == 51 && n == 36 && get16(p) == 0x001d && get16(p + 2) == 32) {
            memcpy(key, p + 4, 32);
            share = 1;
        }
        p += n;
    }
    return version && share ? 0 : -TLS_VERSION;
}

/* Certificate (4.4.2): the list, parsed into certs */
static int certificate(const uint8_t *m, unsigned len, int *count)
{
    const uint8_t *p, *end = m + len;
    unsigned long total;
    memcpy(certmsg, m, len);
    p = certmsg + 4;
    end = certmsg + len;
    p += 1 + *p;                                /* request context */
    if (end - p < 3)
        return -TLS_PROTO;
    total = (unsigned long)p[0] << 16 | (unsigned)p[1] << 8 | p[2];
    p += 3;
    if ((unsigned long)(end - p) < total)
        return -TLS_PROTO;
    *count = 0;
    while (end - p >= 5 && *count < MAXCERTS) {
        unsigned clen = (unsigned)p[1] << 8 | p[2];
        if (p[0] || (unsigned)(end - p) < 3 + clen + 2)
            return -TLS_PROTO;
        if (x509_parse(&certs[*count], p + 3, clen))
            return -(TLS_CERT + XE_BAD);
        ++*count;
        p += 3 + clen;
        p += 2 + get16(p);                      /* its extensions */
    }
    return *count ? 0 : -TLS_PROTO;
}

/* CertificateVerify (4.4.3) with the first certificate's key */
static int verify(const uint8_t *m, unsigned len, const uint8_t th[32])
{
    static const char what[] = "TLS 1.3, server CertificateVerify";
    uint8_t content[64 + sizeof what + 32], digest[HASH_MAX];
    unsigned alg, slen;
    const cert *c = &certs[0];
    const hash *h;
    if (len < 8)
        return -TLS_PROTO;
    alg = get16(m + 4);
    slen = get16(m + 6);
    if (8 + slen > len)
        return -TLS_PROTO;
    memset(content, ' ', 64);
    memcpy(content + 64, what, sizeof what);    /* (with its 0) */
    memcpy(content + 64 + sizeof what, th, 32);
    h = (alg & 0xff) == 0x03 && alg >> 8 == 5 ? &sha384 :
        alg == 0x0805 ? &sha384 : alg == 0x0806 ? &sha512 : &sha256;
    hash_once(h, content, sizeof content, digest);
    switch (alg) {
    case 0x0403:
        return c->keytype == K_P256 && !ecdsa_verify_der(P256, c->key, c->keylen, digest,
               32, m + 8, slen) ? 0 : -TLS_SIG;
    case 0x0503:
        return c->keytype == K_P384 && !ecdsa_verify_der(P384, c->key, c->keylen, digest,
               48, m + 8, slen) ? 0 : -TLS_SIG;
    case 0x0804: case 0x0805: case 0x0806:
        return c->keytype == K_RSA && !rsa_verify_pss(c->key, c->keylen, c->e, c->elen, h,
               digest, m + 8, slen) ? 0 : -TLS_SIG;
    }
    return -TLS_SIG;
}

static long today(void)
{
#ifdef __WATCOMC__
    struct dosdate_t d;
    _dos_getdate(&d);
    return x509_days(d.year, d.month, d.day);
#else
    return (long)(time(0) / 86400);
#endif
}

void tls_begin(tls *t)
{
    int verbose = t->verbose;
    uint32_t start = net_ms();
    memset(t, 0, sizeof *t);
    t->verbose = verbose;
    rand_stir();
    rand_bytes(t->priv, 32);
    x25519_base(t->pub, t->priv);
    t->ready = 1;
    if (verbose)
        fprintf(stderr, "* key made (X25519)               %7lu ms\n",
                (unsigned long)(net_ms() - start));
}

int tls_connect(tls *t, int h, const char *host, int insecure, const uint8_t *store,
                unsigned storelen)
{
    static const uint8_t zeros[32];
    uint8_t pub[32], shared[32], th[32], hsec[32], early[32], derived[32];
    uint8_t fkey[32], mac[32], *m;
    unsigned len;
    int e, ncerts = 0, got_cert = 0, got_verify = 0;
    int verbose = t->verbose;
    if (!t->ready)
        tls_begin(t);
    if (!rec && (!(rec = malloc(5 + MAXREC)) || !(hs = malloc(MAXHS))
                 || !(certmsg = malloc(MAXHS))))
        return -TLS_MEMORY;
    t->h = h;
    t->verbose = verbose;
    t->ready = 0;
    t0 = net_ms();
    hslen = 0;
    memcpy(pub, t->pub, 32);

    m = rec + 5;                                /* ClientHello (4.1.2) */
    len = client_hello(m, host, pub);
    sha256_init(&transcript);
    sha256_update(&transcript, m, len);
    rec[0] = 22; rec[1] = 3; rec[2] = 1;
    put16(rec + 3, len);
    if ((e = net_send(h, rec, 5 + len)) != 0)
        return e;
    step(t, "ClientHello sent");

    if ((e = message(t, 0, &len)) != 0)        /* (handshake_failure, protocol_version:
                                                   TLS 1.2 only, most likely) */
        return e == -TLS_ALERT && (tls_alert == 40 || tls_alert == 70) ? -TLS_VERSION : e;
    if ((e = server_hello(hs, len, pub)) != 0)
        return e;
    take(len, 1);
    step(t, "ServerHello");
    x25519(shared, t->priv, pub);
    crypto_wipe(t->priv, sizeof t->priv);
    step(t, "shared secret (X25519)");

    hkdf_extract(&sha256, 0, 0, zeros, 32, early);          /* (7.1) */
    hash_once(&sha256, "", 0, th);
    label(early, "derived", th, 32, derived, 32);
    hkdf_extract(&sha256, derived, 32, shared, 32, hsec);
    crypto_wipe(shared, sizeof shared);
    now_hash(th);
    label(hsec, "c hs traffic", th, 32, t->csecret, 32);
    label(hsec, "s hs traffic", th, 32, t->ssecret, 32);
    keys(t->csecret, t->ckey, t->civ);
    keys(t->ssecret, t->skey, t->siv);

    for (;;) {                                  /* the server's, encrypted */
        if ((e = message(t, 1, &len)) != 0)
            return e;
        switch (hs[0]) {
        case 8:                                 /* EncryptedExtensions */
            take(len, 1);
            break;
        case 13:                                /* CertificateRequest */
            return -TLS_CLIENTCERT;
        case 11:
            if ((e = certificate(hs, len, &ncerts)) != 0)
                return e;
            take(len, 1);
            got_cert = 1;
            step(t, "Certificate");
            if (!insecure) {
                e = x509_chain(certs, ncerts, host, today(), store, storelen);
                if (e)
                    return -(TLS_CERT + e);
                step(t, "certificates checked");
            }
            break;
        case 15:
            if (!got_cert)
                return -TLS_PROTO;
            now_hash(th);
            if (!insecure && (e = verify(hs, len, th)) != 0)
                return e;
            take(len, 1);
            got_verify = 1;
            step(t, "CertificateVerify");
            break;
        case 20:                                /* Finished (4.4.4) */
            if (!got_verify)
                return -TLS_PROTO;
            now_hash(th);
            label(t->ssecret, "finished", 0, 0, fkey, 32);
            hmac(&sha256, fkey, 32, th, 32, mac);
            if (len != 4 + 32 || memcmp(mac, hs + 4, 32))
                return -TLS_FINISHED;
            take(len, 1);
            goto done;
        default:
            return -TLS_PROTO;
        }
    }
done:
    now_hash(th);                               /* to the server's Finished */
    {
        static const uint8_t ccs[6] = { 20, 3, 3, 0, 1, 1 };
        uint8_t fin[4 + 32], master[32];
        if ((e = net_send(h, ccs, 6)) != 0)
            return e;
        label(t->csecret, "finished", 0, 0, fkey, 32);
        fin[0] = 20;
        fin[1] = 0;
        put16(fin + 2, 32);
        hmac(&sha256, fkey, 32, th, 32, fin + 4);
        if ((e = send_record(t, 22, fin, sizeof fin)) != 0)
            return e;
        hash_once(&sha256, "", 0, early);
        label(hsec, "derived", early, 32, derived, 32);
        hkdf_extract(&sha256, derived, 32, zeros, 32, master);
        label(master, "c ap traffic", th, 32, t->csecret, 32);
        label(master, "s ap traffic", th, 32, t->ssecret, 32);
        keys(t->csecret, t->ckey, t->civ);
        keys(t->ssecret, t->skey, t->siv);
        t->cseq = t->sseq = 0;
        crypto_wipe(master, sizeof master);
    }
    crypto_wipe(hsec, sizeof hsec);
    step(t, "handshake done");
    return 0;
}

int tls_write(tls *t, const void *data, unsigned len)
{
    return send_record(t, 23, data, len);
}

/* After the handshake: NewSessionTicket passed over, KeyUpdate (4.6.3) */
static int post_handshake(tls *t)
{
    unsigned len;
    int e;
    while (hslen >= 4) {
        unsigned long need = 4 + ((unsigned long)hs[1] << 16 | (unsigned)hs[2] << 8 | hs[3]);
        if (hslen < need)
            return 0;
        len = (unsigned)need;
        if (hs[0] == 24 && len == 5) {
            int asked = hs[4];
            label(t->ssecret, "traffic upd", 0, 0, t->ssecret, 32);
            keys(t->ssecret, t->skey, t->siv);
            t->sseq = 0;
            if (asked) {
                static const uint8_t ku[5] = { 24, 0, 0, 1, 0 };
                if ((e = send_record(t, 22, ku, 5)) != 0)
                    return e;
                label(t->csecret, "traffic upd", 0, 0, t->csecret, 32);
                keys(t->csecret, t->ckey, t->civ);
                t->cseq = 0;
            }
        }
        take(len, 0);
    }
    return 0;
}

int tls_read(tls *t, void *data, unsigned len)
{
    while (t->rpos >= t->rlen) {
        int type, e;
        uint8_t *p;
        unsigned n;
        if (t->ended)
            return 0;
        e = record(t, 1, &type, &p, &n);
        if (e == -NE_CLOSED)
            return 0;
        if (e)
            return e;
        if (type == 23) {
            t->rpos = (unsigned)(p - rec);
            t->rlen = t->rpos + n;
        } else if (type == 22) {
            if (hslen + n > MAXHS)
                return -TLS_PROTO;
            memcpy(hs + hslen, p, n);
            hslen += n;
            if ((e = post_handshake(t)) != 0)
                return e;
        } else
            return -TLS_PROTO;
    }
    if (len > t->rlen - t->rpos)
        len = t->rlen - t->rpos;
    memcpy(data, rec + t->rpos, len);
    t->rpos += len;
    return (int)len;
}

void tls_close(tls *t)
{
    static const uint8_t notify[2] = { 1, 0 };
    send_record(t, 21, notify, 2);
}

const char *tls_error(int err)
{
    static char text[64];
    static const char *const names[] = {
        "the server does not speak TLS 1.3 as it should",
        "the server does not do TLS 1.3 with ChaCha20 and X25519",
        "the server sent alert", "a record does not decrypt",
        "the server's signature is wrong", "the server's Finished is wrong",
        "the server wants a client certificate", "not enough memory" };
    if (err < 0)
        err = -err;
    if (err >= TLS_CERT)
        return x509_errors[err - TLS_CERT];
    if (err >= TLS_PROTO && err <= TLS_MEMORY) {
        if (err == TLS_ALERT) {
            sprintf(text, "the server sent alert %d", tls_alert);
            return text;
        }
        return names[err - TLS_PROTO];
    }
    return net_error(err);
}
