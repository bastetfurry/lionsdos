/* SPDX-License-Identifier: GPL-3.0-only */
/* SSH 2, the client (ssh.h). RFC 4253's sections in the comments; the
   cipher as OpenSSH's PROTOCOL.chacha20poly1305 has it, strict kex as its
   PROTOCOL (against the Terrapin attack) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "crypto.h"
#include "net.h"
#include "rand.h"
#include "ssh.h"

#define MAXPACKET 35000u                /* (6.1) */
#define WINDOW 32768u                   /* ours, for the channel */
#define CHUNK 16384u                    /* the most data a packet of ours carries */

enum {
    M_DISCONNECT = 1, M_IGNORE, M_UNIMPLEMENTED, M_DEBUG, M_SERVICE_REQUEST,
    M_SERVICE_ACCEPT, M_EXT_INFO, M_KEXINIT = 20, M_NEWKEYS, M_ECDH_INIT = 30,
    M_ECDH_REPLY, M_USERAUTH_REQUEST = 50, M_USERAUTH_FAILURE, M_USERAUTH_SUCCESS,
    M_USERAUTH_BANNER, M_USERAUTH_INFO_REQUEST = 60, M_USERAUTH_INFO_RESPONSE,
    M_GLOBAL_REQUEST = 80, M_REQUEST_SUCCESS, M_REQUEST_FAILURE, M_CHANNEL_OPEN = 90,
    M_CHANNEL_OPEN_CONFIRMATION, M_CHANNEL_OPEN_FAILURE, M_CHANNEL_WINDOW_ADJUST,
    M_CHANNEL_DATA, M_CHANNEL_EXTENDED_DATA, M_CHANNEL_EOF, M_CHANNEL_CLOSE,
    M_CHANNEL_REQUEST, M_CHANNEL_SUCCESS, M_CHANNEL_FAILURE
};

static const char version[] = "SSH-2.0-LionsDOS_0.6";
static const char kexalgs[] = "curve25519-sha256,curve25519-sha256@libssh.org,"
                              "kex-strict-c-v00@openssh.com";
static const char hostalgs[] = "ssh-ed25519,ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,"
                               "rsa-sha2-512,rsa-sha2-256";
static const char cipher[] = "chacha20-poly1305@openssh.com";
static const char macs[] = "hmac-sha2-256,hmac-sha2-512";       /* (the cipher has its own) */

static uint8_t *in, *out;               /* packets: MAXPACKET + 4 + 16 */
static uint8_t *body;                   /* the message being made, MAXPACKET */
static uint8_t *pkt;                    /* the payload that came */
static unsigned pktlen;

/* ---- the bytes of messages (5 of RFC 4251) ---- */

typedef struct { uint8_t *p; unsigned len, size; } wbuf;
typedef struct { const uint8_t *p, *end; int bad; } rbuf;

static void put(wbuf *b, const void *d, unsigned n)
{
    if (b->len + n > b->size) {
        b->len = b->size + 1;           /* (too long: noticed when sent) */
        return;
    }
    memcpy(b->p + b->len, d, n);
    b->len += n;
}

static void put8(wbuf *b, unsigned v)
{
    uint8_t c = (uint8_t)v;
    put(b, &c, 1);
}

static void put32(wbuf *b, uint32_t v)
{
    uint8_t c[4];
    c[0] = (uint8_t)(v >> 24);
    c[1] = (uint8_t)(v >> 16);
    c[2] = (uint8_t)(v >> 8);
    c[3] = (uint8_t)v;
    put(b, c, 4);
}

static void putstr(wbuf *b, const void *d, unsigned n)
{
    put32(b, n);
    put(b, d, n);
}

static void putcstr(wbuf *b, const char *s)
{
    putstr(b, s, (unsigned)strlen(s));
}

/* an mpint of big-endian bytes, not negative */
static void putmp(wbuf *b, const uint8_t *d, unsigned n)
{
    while (n && !*d) {
        d++;
        n--;
    }
    if (n && *d & 0x80) {
        put32(b, n + 1);
        put8(b, 0);
        put(b, d, n);
    } else
        putstr(b, d, n);
}

static unsigned get8(rbuf *r)
{
    if (r->p >= r->end) {
        r->bad = 1;
        return 0;
    }
    return *r->p++;
}

static uint32_t get32(rbuf *r)
{
    uint32_t v;
    if (r->end - r->p < 4) {
        r->bad = 1;
        r->p = r->end;
        return 0;
    }
    v = (uint32_t)r->p[0] << 24 | (uint32_t)r->p[1] << 16 | (uint32_t)r->p[2] << 8 | r->p[3];
    r->p += 4;
    return v;
}

static const uint8_t *getstr(rbuf *r, unsigned *n)
{
    uint32_t len = get32(r);
    const uint8_t *p = r->p;
    if (r->bad || len > (uint32_t)(r->end - r->p)) {
        r->bad = 1;
        r->p = r->end;
        *n = 0;
        return (const uint8_t *)"";
    }
    r->p += (unsigned)len;
    *n = (unsigned)len;
    return p;
}

static int streq(const uint8_t *p, unsigned n, const char *s)
{
    return strlen(s) == n && !memcmp(p, s, n);
}

/* name in the comma-separated list */
static int listed(const uint8_t *list, unsigned n, const char *name)
{
    unsigned len = (unsigned)strlen(name), i = 0;
    while (i <= n) {
        unsigned j = i;
        while (j < n && list[j] != ',')
            j++;
        if (j - i == len && !memcmp(list + i, name, len))
            return 1;
        i = j + 1;
    }
    return 0;
}

/* ---- packets (6), and the cipher ---- */

static void nonce(uint8_t n[12], uint32_t seq)
{
    memset(n, 0, 8);
    n[8] = (uint8_t)(seq >> 24);
    n[9] = (uint8_t)(seq >> 16);
    n[10] = (uint8_t)(seq >> 8);
    n[11] = (uint8_t)seq;
}

/* the Poly1305 key: the first 32 bytes of K_2's block 0 */
static void tag(const uint8_t *key, const uint8_t iv[12], const uint8_t *data, unsigned len,
                uint8_t t[16])
{
    uint8_t block[64];
    poly1305_ctx p;
    chacha20_block(key, 0, iv, block);
    poly1305_init(&p, block);
    poly1305_update(&p, data, len);
    poly1305_final(&p, t);
    crypto_wipe(block, sizeof block);
}

static int send(ssh *s, const wbuf *b)
{
    unsigned len = b->len, pad, total;
    uint8_t iv[12];
    if (len > MAXPACKET - 64)
        return -SE_PROTO;
    pad = 8 - (len + 1 + (s->cryptout ? 0 : 4)) % 8;   /* (the length is not
                                                           counted with the cipher) */
    if (pad < 4)
        pad += 8;
    total = 1 + len + pad;
    out[0] = 0;
    out[1] = 0;
    out[2] = (uint8_t)(total >> 8);
    out[3] = (uint8_t)total;
    out[4] = (uint8_t)pad;
    memmove(out + 5, b->p, len);
    rand_bytes(out + 5 + len, pad);
    total += 4;
    if (s->cryptout) {
        nonce(iv, s->seqout);
        chacha20_xor(s->kout + 32, 0, iv, out, 4);
        chacha20_xor(s->kout, 1, iv, out + 4, total - 4);
        tag(s->kout, iv, out, total, out + total);
        total += 16;
    }
    s->seqout++;
    return net_send(s->h, out, total);
}

/* A message's start: a wbuf on out + 5 (send moves it into place) */
static wbuf msg(unsigned type)
{
    wbuf b;
    b.p = body;
    b.len = 0;
    b.size = MAXPACKET - 64;
    put8(&b, type);
    return b;
}

/* What is there of the packet coming: all, 1; not yet, 0 (wait 0) */
static int fill(ssh *s, int wait)
{
    while (s->have < s->need) {
        int n = wait ? net_recv(s->h, in + s->have, s->need - s->have)
                     : net_poll(s->h, in + s->have, s->need - s->have);
        if (n < 0)
            return n == -NE_CLOSED ? -SE_GONE : n;
        if (!n) {
            if (wait)
                return -SE_GONE;
            return 0;
        }
        s->have += (unsigned)n;
    }
    return 1;
}

/* The next packet into pkt, pktlen: 1, or 0 (wait 0), or an error */
static int receive(ssh *s, int wait)
{
    int e;
    uint8_t iv[12];
    if (!s->need) {
        s->need = 4;
        s->have = 0;
        s->plen = 0;
    }
    if ((e = fill(s, wait)) <= 0)
        return e;
    if (!s->plen) {
        uint8_t len[4];
        memcpy(len, in, 4);
        if (s->cryptin) {
            nonce(iv, s->seqin);
            chacha20_xor(s->kin + 32, 0, iv, len, 4);
        }
        s->plen = (uint32_t)len[0] << 24 | (uint32_t)len[1] << 16 | (uint32_t)len[2] << 8 | len[3];
        if (s->plen < 5 || s->plen > MAXPACKET)
            return -SE_PROTO;
        s->need = 4 + (unsigned)s->plen + (s->cryptin ? 16 : 0);
        if ((e = fill(s, wait)) <= 0)
            return e;
    }
    if (s->cryptin) {
        uint8_t t[16];
        nonce(iv, s->seqin);
        tag(s->kin, iv, in, 4 + (unsigned)s->plen, t);
        if (memcmp(t, in + 4 + (unsigned)s->plen, 16))
            return -SE_MAC;
        chacha20_xor(s->kin, 1, iv, in + 4, (unsigned)s->plen);
    }
    s->seqin++;
    s->need = 0;
    if (in[4] + 1u >= s->plen)
        return -SE_PROTO;
    pkt = in + 5;
    pktlen = (unsigned)s->plen - 1 - in[4];
    return 1;
}

static int handle(ssh *s);

/* The next message that is not the transport's own (ignore, debug, ...) */
static int next(ssh *s)
{
    for (;;) {
        int e = receive(s, 1);
        if (e < 0)
            return e;
        if ((e = handle(s)) != 0)
            return e < 0 ? e : 0;
    }
}

/* ---- the key exchange (7, 8; RFC 8731) ---- */

static void hashstr(sha256_ctx *c, const void *d, unsigned n)
{
    uint8_t len[4];
    len[0] = (uint8_t)((uint32_t)n >> 24);
    len[1] = (uint8_t)((uint32_t)n >> 16);
    len[2] = (uint8_t)(n >> 8);
    len[3] = (uint8_t)n;
    sha256_update(c, len, 4);
    sha256_update(c, d, n);
}

/* mpint K's bytes (its length first) */
static unsigned mpbytes(uint8_t *o, const uint8_t k[32])
{
    wbuf b;
    b.p = o;
    b.len = 0;
    b.size = 40;
    putmp(&b, k, 32);
    return b.len;
}

static void derive(uint8_t out[64], const uint8_t *kmp, unsigned klen, const uint8_t h[32],
                   int letter, const uint8_t sid[32])
{
    sha256_ctx c;
    uint8_t x = (uint8_t)letter;
    sha256_init(&c);
    sha256_update(&c, kmp, klen);
    sha256_update(&c, h, 32);
    sha256_update(&c, &x, 1);
    sha256_update(&c, sid, 32);
    sha256_final(&c, out);
    sha256_init(&c);
    sha256_update(&c, kmp, klen);
    sha256_update(&c, h, 32);
    sha256_update(&c, out, 32);
    sha256_final(&c, out + 32);
}

/* an mpint to n bytes, big-endian */
static int fixed(uint8_t *o, unsigned n, const uint8_t *p, unsigned len)
{
    while (len > n && !*p) {
        p++;
        len--;
    }
    if (len > n)
        return -1;
    memset(o, 0, n - len);
    memcpy(o + n - len, p, len);
    return 0;
}

/* The host key's signature on the exchange's hash */
static int hostsig(ssh *s, const uint8_t *key, unsigned klen, const uint8_t *sig, unsigned slen,
                   const uint8_t h[32])
{
    rbuf k, g;
    const uint8_t *type, *stype, *sdata;
    unsigned tlen, stlen, sdlen;
    uint8_t digest[HASH_MAX];
    k.p = key; k.end = key + klen; k.bad = 0;
    g.p = sig; g.end = sig + slen; g.bad = 0;
    type = getstr(&k, &tlen);
    stype = getstr(&g, &stlen);
    sdata = getstr(&g, &sdlen);
    if (k.bad || g.bad || !streq(stype, stlen, s->hostalg))
        return -SE_HOSTSIG;
    if (streq(type, tlen, "ssh-ed25519")) {
        unsigned plen;
        const uint8_t *pub = getstr(&k, &plen);
        return plen == 32 && sdlen == 64 && !ed25519_verify(pub, h, 32, sdata) ? 0 : -SE_HOSTSIG;
    }
    if (tlen > 11 && !memcmp(type, "ecdsa-sha2-", 11)) {
        unsigned clen, qlen, rlen, sl, bytes;
        const uint8_t *q, *r, *sv;
        int curve;
        rbuf b;
        uint8_t rb[48], sb[48];
        getstr(&k, &clen);
        q = getstr(&k, &qlen);
        if (streq(type, tlen, "ecdsa-sha2-nistp256"))
            curve = P256, bytes = 32, hash_once(&sha256, h, 32, digest);
        else if (streq(type, tlen, "ecdsa-sha2-nistp384"))
            curve = P384, bytes = 48, hash_once(&sha384, h, 32, digest);
        else
            return -SE_HOSTSIG;
        b.p = sdata; b.end = sdata + sdlen; b.bad = 0;
        r = getstr(&b, &rlen);
        sv = getstr(&b, &sl);
        if (k.bad || b.bad || fixed(rb, bytes, r, rlen) || fixed(sb, bytes, sv, sl))
            return -SE_HOSTSIG;
        return ecdsa_verify(curve, q, qlen, digest, bytes, rb, sb) ? -SE_HOSTSIG : 0;
    }
    if (streq(type, tlen, "ssh-rsa")) {
        unsigned elen, nlen;
        const uint8_t *e = getstr(&k, &elen), *n = getstr(&k, &nlen);
        const hash *hf = streq(stype, stlen, "rsa-sha2-512") ? &sha512 : &sha256;
        while (nlen && !*n) {
            n++;
            nlen--;
        }
        if (k.bad || nlen < 128)        /* (1024 bits at least) */
            return -SE_HOSTSIG;
        hash_once(hf, h, 32, digest);
        return rsa_verify_pkcs1(n, nlen, e, elen, hf, digest, sdata, sdlen) ? -SE_HOSTSIG : 0;
    }
    return -SE_HOSTSIG;
}

static int kex(ssh *s, const uint8_t *theirs, unsigned tlen)
{
    static uint8_t ours[512];
    static const char *const hostnames[] = { "ssh-ed25519", "ecdsa-sha2-nistp256",
        "ecdsa-sha2-nistp384", "rsa-sha2-512", "rsa-sha2-256" };
    uint8_t *skex = 0;
    unsigned olen, i, n, klen, qlen, siglen;
    uint8_t priv[32], pub[32], shared[32], h[32], kmp[40];
    const uint8_t *list, *key, *q, *sig;
    sha256_ctx c;
    rbuf r;
    wbuf b;
    int e, first = !s->havesid;
    b = msg(M_KEXINIT);                 /* (7.1) */
    rand_bytes(ours, 16);
    put(&b, ours, 16);
    putcstr(&b, kexalgs);
    putcstr(&b, hostalgs);
    putcstr(&b, cipher);
    putcstr(&b, cipher);
    putcstr(&b, macs);
    putcstr(&b, macs);
    putcstr(&b, "none");
    putcstr(&b, "none");
    putcstr(&b, "");
    putcstr(&b, "");
    put8(&b, 0);
    put32(&b, 0);
    olen = b.len;
    memcpy(ours, b.p, olen);
    if ((e = send(s, &b)) != 0)
        return e;
    if (!theirs) {
        if ((e = receive(s, 1)) < 0)
            return e;
        if (pkt[0] != M_KEXINIT)
            return -SE_PROTO;
        theirs = pkt;
        tlen = pktlen;
    }
    if (!(skex = malloc(tlen)))
        return -SE_MEMORY;
    memcpy(skex, theirs, tlen);
    r.p = skex + 17; r.end = skex + tlen; r.bad = 0;
    list = getstr(&r, &n);              /* kex */
    if (!listed(list, n, "curve25519-sha256") && !listed(list, n, "curve25519-sha256@libssh.org"))
        goto nokex;
    if (first && listed(list, n, "kex-strict-s-v00@openssh.com"))
        s->strict = 1;
    list = getstr(&r, &n);              /* host keys: the first of ours they have */
    for (i = 0; i < sizeof hostnames / sizeof *hostnames; i++)
        if (listed(list, n, hostnames[i]))
            break;
    if (i == sizeof hostnames / sizeof *hostnames)
        goto nokex;
    s->hostalg = hostnames[i];
    for (i = 0; i < 2; i++) {
        list = getstr(&r, &n);
        if (!listed(list, n, cipher))
            goto nokex;
    }
    getstr(&r, &n);
    getstr(&r, &n);
    for (i = 0; i < 2; i++) {
        list = getstr(&r, &n);
        if (!listed(list, n, "none"))
            goto nokex;
    }
    getstr(&r, &n);
    getstr(&r, &n);
    if (get8(&r) || r.bad)              /* (a guessed packet follows: not ours) */
        goto nokex;
    if (s->verbose)
        fprintf(stderr, "* kex curve25519-sha256, host key %s, %s%s\n", s->hostalg, cipher,
                s->strict ? ", strict" : "");

    rand_bytes(priv, 32);               /* (RFC 8731) */
    x25519_base(pub, priv);
    b = msg(M_ECDH_INIT);
    putstr(&b, pub, 32);
    if ((e = send(s, &b)) != 0)
        goto fail;
    if ((e = receive(s, 1)) < 0)
        goto fail;
    if (pkt[0] != M_ECDH_REPLY) {
        e = -SE_PROTO;
        goto fail;
    }
    r.p = pkt + 1; r.end = pkt + pktlen; r.bad = 0;
    key = getstr(&r, &klen);
    q = getstr(&r, &qlen);
    sig = getstr(&r, &siglen);
    if (r.bad || qlen != 32) {
        e = -SE_PROTO;
        goto fail;
    }
    x25519(shared, priv, q);
    crypto_wipe(priv, sizeof priv);
    for (i = 0, n = 0; i < 32; i++)
        n |= shared[i];
    if (!n) {
        e = -SE_KEX;
        goto fail;
    }
    n = mpbytes(kmp, shared);
    crypto_wipe(shared, sizeof shared);
    sha256_init(&c);
    hashstr(&c, version, sizeof version - 1);
    hashstr(&c, s->vs, (unsigned)strlen(s->vs));
    hashstr(&c, ours, olen);
    hashstr(&c, skex, tlen);
    hashstr(&c, key, klen);
    hashstr(&c, pub, 32);
    hashstr(&c, q, 32);
    sha256_update(&c, kmp, n);
    sha256_final(&c, h);
    if ((e = hostsig(s, key, klen, sig, siglen, h)) != 0)
        goto fail;
    if (s->verbose)
        fprintf(stderr, "* host key signature good\n");
    if (first) {
        memcpy(s->sid, h, 32);
        s->havesid = 1;
        if (!(s->hostkey = malloc(klen))) {
            e = -SE_MEMORY;
            goto fail;
        }
        memcpy(s->hostkey, key, klen);
        s->hklen = klen;
        if (s->known && (e = s->known(s)) != 0)
            goto fail;
    } else if (klen != s->hklen || memcmp(key, s->hostkey, klen)) {
        e = -SE_HOSTKEY;                /* (another key when keys are renewed) */
        goto fail;
    }
    b = msg(M_NEWKEYS);
    if ((e = send(s, &b)) != 0)
        goto fail;
    derive(s->kout, kmp, n, h, 'C', s->sid);
    s->cryptout = 1;
    if (s->strict)
        s->seqout = 0;
    if ((e = receive(s, 1)) < 0)
        goto fail;
    if (pkt[0] != M_NEWKEYS) {
        e = -SE_PROTO;
        goto fail;
    }
    derive(s->kin, kmp, n, h, 'D', s->sid);
    s->cryptin = 1;
    if (s->strict)
        s->seqin = 0;
    crypto_wipe(kmp, sizeof kmp);
    free(skex);
    return 0;
nokex:
    e = -SE_KEX;
fail:
    free(skex);
    return e;
}

/* The transport's messages, and the channel's: 0 when done with, 1 when
   the caller wants it, or an error */
static int handle(ssh *s)
{
    rbuf r;
    unsigned n;
    const uint8_t *p;
    wbuf b;
    r.p = pkt + 1; r.end = pkt + pktlen; r.bad = 0;
    switch (pkt[0]) {
    case M_IGNORE: case M_DEBUG: case M_UNIMPLEMENTED: case M_EXT_INFO:
        return 0;
    case M_DISCONNECT:
        get32(&r);
        p = getstr(&r, &n);
        if (n >= sizeof s->why)
            n = sizeof s->why - 1;
        memcpy(s->why, p, n);
        s->why[n] = 0;
        return -SE_GONE;
    case M_KEXINIT:                     /* (9: the server renews the keys) */
        return kex(s, pkt, pktlen);
    case M_GLOBAL_REQUEST:
        getstr(&r, &n);
        if (get8(&r)) {
            b = msg(M_REQUEST_FAILURE);
            return send(s, &b);
        }
        return 0;
    }
    if (!s->open || pkt[0] < M_CHANNEL_WINDOW_ADJUST || pkt[0] > M_CHANNEL_FAILURE)
        return 1;
    get32(&r);                          /* (our channel: there is one) */
    switch (pkt[0]) {
    case M_CHANNEL_WINDOW_ADJUST:
        s->rwindow += get32(&r);
        return 0;
    case M_CHANNEL_DATA: case M_CHANNEL_EXTENDED_DATA: {
        int err = pkt[0] == M_CHANNEL_EXTENDED_DATA;
        if (err)
            get32(&r);
        p = getstr(&r, &n);
        if (r.bad || n > s->lwindow)
            return -SE_PROTO;
        s->lwindow -= n;
        if (s->data && n)
            s->data(s->ctx, err, p, n);
        if (s->lwindow < WINDOW / 2 && !s->closed) {
            b = msg(M_CHANNEL_WINDOW_ADJUST);
            put32(&b, s->rchan);
            put32(&b, WINDOW - s->lwindow);
            s->lwindow = WINDOW;
            return send(s, &b);
        }
        return 0;
    }
    case M_CHANNEL_EOF:
        s->eof = 1;
        return 0;
    case M_CHANNEL_CLOSE:
        if (!s->closed) {
            s->closed = 1;
            b = msg(M_CHANNEL_CLOSE);
            put32(&b, s->rchan);
            return send(s, &b);
        }
        return 0;
    case M_CHANNEL_REQUEST: {
        int want;
        p = getstr(&r, &n);
        want = (int)get8(&r);
        if (streq(p, n, "exit-status"))
            s->status = (int)get32(&r);
        else if (streq(p, n, "exit-signal"))
            s->status = 255;
        if (want) {
            b = msg(M_CHANNEL_FAILURE);
            put32(&b, s->rchan);
            return send(s, &b);
        }
        return 0;
    }
    }
    return 1;                           /* (success, failure: the caller's) */
}

/* ---- the start (4.2) ---- */

int ssh_start(ssh *s, int h)
{
    unsigned n = 0;
    int e;
    s->h = h;
    s->seqin = s->seqout = 0;
    s->cryptin = s->cryptout = s->strict = s->havesid = 0;
    s->need = 0;
    s->open = s->eof = s->closed = 0;
    s->status = -1;
    s->why[0] = 0;
    if (!in && (!(in = malloc(MAXPACKET + 4 + 16)) || !(out = malloc(MAXPACKET + 4 + 16))
                || !(body = malloc(MAXPACKET))))
        return -SE_MEMORY;
    rand_stir();
    {
        static char line[sizeof version + 2];
        sprintf(line, "%s\r\n", version);
        if ((e = net_send(h, line, (unsigned)strlen(line))) != 0)
            return e;
    }
    for (;;) {                          /* lines before the version may come */
        char ch;
        int got = net_recv(h, &ch, 1);
        if (got <= 0)
            return got ? got : -SE_GONE;
        if (ch == '\n') {
            if (n && s->vs[n - 1] == '\r')
                n--;
            s->vs[n] = 0;
            if (!strncmp(s->vs, "SSH-", 4))
                break;
            n = 0;
        } else if (n < sizeof s->vs - 1)
            s->vs[n++] = ch;
    }
    if (strncmp(s->vs, "SSH-2.0-", 8) && strncmp(s->vs, "SSH-1.99-", 9))
        return -SE_PROTO;
    if (s->verbose)
        fprintf(stderr, "* server %s\n", s->vs);
    return kex(s, 0, 0);
}

/* ---- logging in (RFC 4252, 4256) ---- */

static int service(ssh *s)
{
    wbuf b = msg(M_SERVICE_REQUEST);
    int e;
    putcstr(&b, "ssh-userauth");
    if ((e = send(s, &b)) != 0 || (e = next(s)) != 0)
        return e;
    return pkt[0] == M_SERVICE_ACCEPT ? 0 : -SE_PROTO;
}

static void request(wbuf *b, const char *user, const char *method)
{
    *b = msg(M_USERAUTH_REQUEST);
    putcstr(b, user);
    putcstr(b, "ssh-connection");
    putcstr(b, method);
}

/* the answer: 1 in, 0 not (the methods left in *can), or an error */
static int answer(ssh *s, char *can, unsigned size)
{
    for (;;) {
        int e = next(s);
        rbuf r;
        const uint8_t *p;
        unsigned n;
        if (e)
            return e;
        r.p = pkt + 1; r.end = pkt + pktlen; r.bad = 0;
        switch (pkt[0]) {
        case M_USERAUTH_SUCCESS:
            return 1;
        case M_USERAUTH_FAILURE:
            p = getstr(&r, &n);
            if (n >= size)
                n = size - 1;
            memcpy(can, p, n);
            can[n] = 0;
            return 0;
        case M_USERAUTH_BANNER:
            p = getstr(&r, &n);
            fwrite(p, 1, n, stderr);
            continue;
        }
        return 2;                       /* (keyboard-interactive's questions) */
    }
}

static int has(const char *can, const char *method)
{
    return listed((const uint8_t *)can, (unsigned)strlen(can), method);
}

static int bykey(ssh *s, const char *user, const uint8_t *seed, const uint8_t *pub)
{
    static uint8_t blob[100], data[600];   /* (the key's blob, then the signature's) */
    wbuf b, k, d;
    uint8_t sig[64];
    k.p = blob; k.len = 0; k.size = sizeof blob;
    putcstr(&k, "ssh-ed25519");
    putstr(&k, pub, 32);
    request(&b, user, "publickey");
    put8(&b, 1);
    putcstr(&b, "ssh-ed25519");
    putstr(&b, blob, k.len);
    d.p = data; d.len = 0; d.size = sizeof data;   /* what is signed (7) */
    putstr(&d, s->sid, 32);
    put(&d, b.p, b.len);
    ed25519_sign(sig, seed, pub, data, d.len);
    k.len = 0;
    putcstr(&k, "ssh-ed25519");
    putstr(&k, sig, 64);
    putstr(&b, blob, k.len);
    return send(s, &b);
}

int ssh_login(ssh *s, const char *user, const uint8_t *seed, const uint8_t *pub)
{
    static char can[256], word[128];
    wbuf b;
    int e, tries;
    if ((e = service(s)) != 0)
        return e;
    request(&b, user, "none");
    if ((e = send(s, &b)) != 0 || (e = answer(s, can, sizeof can)) < 0)
        return e;
    if (e == 1)
        return 0;
    if (seed && has(can, "publickey")) {
        if (s->verbose)
            fprintf(stderr, "* trying the key\n");
        if ((e = bykey(s, user, seed, pub)) != 0 || (e = answer(s, can, sizeof can)) < 0)
            return e;
        if (e == 1)
            return 0;
    }
    for (tries = 0; tries < 3; tries++) {
        if (has(can, "password") && s->ask) {
            static char prompt[160];
            sprintf(prompt, "%.60s's password: ", user);
            if (s->ask(prompt, 0, word, sizeof word))
                return -SE_DENIED;
            request(&b, user, "password");
            put8(&b, 0);
            putcstr(&b, word);
            crypto_wipe(word, sizeof word);
            if ((e = send(s, &b)) != 0 || (e = answer(s, can, sizeof can)) < 0)
                return e;
            if (e == 1)
                return 0;
        } else if (has(can, "keyboard-interactive") && s->ask) {
            request(&b, user, "keyboard-interactive");
            putcstr(&b, "");
            putcstr(&b, "");
            if ((e = send(s, &b)) != 0)
                return e;
            while ((e = answer(s, can, sizeof can)) == 2) {
                rbuf r;
                const uint8_t *p;
                unsigned n, i, count;
                static char text[160];
                if (pkt[0] != M_USERAUTH_INFO_REQUEST)
                    return -SE_PROTO;
                r.p = pkt + 1; r.end = pkt + pktlen; r.bad = 0;
                for (i = 0; i < 2; i++) {       /* the name, what to do */
                    p = getstr(&r, &n);
                    if (n) {
                        fwrite(p, 1, n, stderr);
                        fputc('\n', stderr);
                    }
                }
                getstr(&r, &n);
                count = (unsigned)get32(&r);
                if (count > 8)
                    return -SE_PROTO;
                b = msg(M_USERAUTH_INFO_RESPONSE);
                put32(&b, count);
                for (i = 0; i < count; i++) {
                    int echo;
                    p = getstr(&r, &n);
                    echo = (int)get8(&r);
                    if (n >= sizeof text)
                        n = sizeof text - 1;
                    memcpy(text, p, n);
                    text[n] = 0;
                    if (r.bad || s->ask(text, echo, word, sizeof word))
                        return -SE_DENIED;
                    putcstr(&b, word);
                    crypto_wipe(word, sizeof word);
                }
                if ((e = send(s, &b)) != 0)
                    return e;
            }
            if (e < 0)
                return e;
            if (e == 1)
                return 0;
        } else
            break;
    }
    return -SE_AUTH;
}

/* ---- the channel (RFC 4254) ---- */

/* the answer to a request: 0 yes, -SE_CHANNEL no */
static int reply(ssh *s)
{
    for (;;) {
        int e = next(s);
        if (e)
            return e;
        if (pkt[0] == M_CHANNEL_SUCCESS)
            return 0;
        if (pkt[0] == M_CHANNEL_FAILURE)
            return -SE_CHANNEL;
        if (s->closed)
            return -SE_CHANNEL;
    }
}

int ssh_session(ssh *s, const char *term, int cols, int rows, const char *command)
{
    wbuf b = msg(M_CHANNEL_OPEN);
    rbuf r;
    int e;
    putcstr(&b, "session");
    put32(&b, 0);
    put32(&b, WINDOW);
    put32(&b, CHUNK);
    if ((e = send(s, &b)) != 0 || (e = next(s)) != 0)
        return e;
    if (pkt[0] != M_CHANNEL_OPEN_CONFIRMATION)
        return -SE_CHANNEL;
    r.p = pkt + 1; r.end = pkt + pktlen; r.bad = 0;
    get32(&r);
    s->rchan = get32(&r);
    s->rwindow = get32(&r);
    s->rmax = get32(&r);
    if (s->rmax > CHUNK)
        s->rmax = CHUNK;
    s->lwindow = WINDOW;
    s->open = 1;
    if (term) {
        static const uint8_t modes[] = { 3, 0, 0, 0, 0x7f, 0 };    /* VERASE: DEL */
        b = msg(M_CHANNEL_REQUEST);
        put32(&b, s->rchan);
        putcstr(&b, "pty-req");
        put8(&b, 1);
        putcstr(&b, term);
        put32(&b, (uint32_t)cols);
        put32(&b, (uint32_t)rows);
        put32(&b, 0);
        put32(&b, 0);
        putstr(&b, modes, sizeof modes);
        if ((e = send(s, &b)) != 0 || (e = reply(s)) != 0)
            return e;
    }
    b = msg(M_CHANNEL_REQUEST);
    put32(&b, s->rchan);
    putcstr(&b, command ? "exec" : "shell");
    put8(&b, 1);
    if (command)
        putcstr(&b, command);
    if ((e = send(s, &b)) != 0)
        return e;
    return reply(s);
}

int ssh_poll(ssh *s, int wait)
{
    int e = receive(s, wait);
    if (e <= 0)
        return e;
    e = handle(s);
    return e < 0 ? e : 1;
}

int ssh_write(ssh *s, const void *data, unsigned len)
{
    const uint8_t *p = data;
    while (len) {
        unsigned n = len;
        wbuf b;
        int e;
        if (s->closed)
            return -SE_CHANNEL;
        if (!s->rwindow) {              /* the server's window: wait for room */
            if ((e = ssh_poll(s, 1)) < 0)
                return e;
            continue;
        }
        if (n > s->rmax)
            n = (unsigned)s->rmax;
        if (n > s->rwindow)
            n = (unsigned)s->rwindow;
        b = msg(M_CHANNEL_DATA);
        put32(&b, s->rchan);
        putstr(&b, p, n);
        if ((e = send(s, &b)) != 0)
            return e;
        s->rwindow -= n;
        p += n;
        len -= n;
    }
    return 0;
}

int ssh_send_eof(ssh *s)
{
    wbuf b = msg(M_CHANNEL_EOF);
    put32(&b, s->rchan);
    return send(s, &b);
}

void ssh_bye(ssh *s)
{
    wbuf b = msg(M_DISCONNECT);
    put32(&b, 11);                      /* by application */
    putcstr(&b, "bye");
    putcstr(&b, "");
    send(s, &b);
}

const char *ssh_error(int err)
{
    static const char *const names[] = {
        "the server does not speak SSH 2 as it should",
        "no key exchange, host key or cipher we both have",
        "the host key's signature is wrong",
        "the host key is not the one known",
        "a packet does not decrypt",
        "not let in",
        "the server closed the connection",
        "the server refused the session",
        "not enough memory",
        "not asked to" };
    if (err < 0)
        err = -err;
    if (err >= SE_PROTO && err <= SE_DENIED)
        return names[err - SE_PROTO];
    return net_error(err);
}

/* ---- base64 and fingerprints ---- */

static const char b64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

unsigned b64_encode(char *o, const uint8_t *in, unsigned len)
{
    unsigned i, n = 0;
    for (i = 0; i < len; i += 3) {
        uint32_t v = (uint32_t)in[i] << 16;
        if (i + 1 < len)
            v |= (uint32_t)in[i + 1] << 8;
        if (i + 2 < len)
            v |= in[i + 2];
        o[n++] = b64[v >> 18 & 63];
        o[n++] = b64[v >> 12 & 63];
        o[n++] = i + 1 < len ? b64[v >> 6 & 63] : '=';
        o[n++] = i + 2 < len ? b64[v & 63] : '=';
    }
    o[n] = 0;
    return n;
}

int b64_decode(uint8_t *o, unsigned size, const char *s)
{
    uint32_t v = 0;
    unsigned bits = 0, n = 0;
    for (; *s && *s != '='; s++) {
        const char *at = strchr(b64, *s);
        if (*s == '\r' || *s == '\n' || *s == ' ')
            continue;
        if (!at)
            return -1;
        v = v << 6 | (uint32_t)(at - b64);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (n >= size)
                return -1;
            o[n++] = (uint8_t)(v >> bits);
        }
    }
    return (int)n;
}

void ssh_fingerprint(const uint8_t *blob, unsigned len, char out[52])
{
    uint8_t h[32];
    hash_once(&sha256, blob, len, h);
    strcpy(out, "SHA256:");
    b64_encode(out + 7, h, 32);
    out[7 + 43] = 0;                    /* (no padding, as OpenSSH) */
}
