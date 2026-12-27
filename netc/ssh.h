/* SPDX-License-Identifier: GPL-3.0-only */
/* An SSH 2 client (RFC 4253, 4252, 4254): curve25519-sha256 with strict
   kex, chacha20-poly1305@openssh.com; host keys Ed25519, ECDSA P-256 and
   P-384, RSA (rsa-sha2-256/512); logins with an Ed25519 key, a password or
   keyboard-interactive; one session channel */
#ifndef SSH_H
#define SSH_H
#include <stdint.h>

typedef struct ssh ssh;
struct ssh {
    int h;                                  /* net.h's connection */
    int verbose;
    uint32_t seqin, seqout;
    int cryptin, cryptout, strict;
    uint8_t kin[64], kout[64], sid[32];
    int havesid;
    char vs[256];                           /* the server's version line */
    const char *hostalg;                    /* the host key's, agreed */
    uint8_t *hostkey; unsigned hklen;       /* its blob, for the known hosts */
    unsigned need, have;                    /* the packet coming in */
    uint32_t plen;
    /* the channel */
    uint32_t rchan, rwindow, rmax, lwindow;
    int open, eof, closed, status;
    char why[128];                          /* what the server said when it left */
    void (*data)(void *ctx, int err, const uint8_t *p, unsigned n);    /* err: stderr */
    void *ctx;
    /* the user's answers: a password (echo 0) or keyboard-interactive's */
    int (*ask)(const char *prompt, int echo, char *out, unsigned size);
    /* the host key, known? 0 to go on */
    int (*known)(ssh *s);
};

enum {
    SE_PROTO = 100, SE_KEX, SE_HOSTSIG, SE_HOSTKEY, SE_MAC, SE_AUTH, SE_GONE, SE_CHANNEL,
    SE_MEMORY, SE_DENIED
};

/* Version, key exchange, host key checked (s->known): 0, or minus an error */
int ssh_start(ssh *s, int h);
/* seed and pub: an Ed25519 key, or 0; then the password */
int ssh_login(ssh *s, const char *user, const uint8_t *seed, const uint8_t *pub);
/* A session: a terminal (term not 0) and the shell, or the command */
int ssh_session(ssh *s, const char *term, int cols, int rows, const char *command);
/* What came: 1 a packet, 0 nothing (wait 0), or minus an error; s->closed
   when the channel is */
int ssh_poll(ssh *s, int wait);
int ssh_write(ssh *s, const void *data, unsigned len);
int ssh_send_eof(ssh *s);
void ssh_bye(ssh *s);
const char *ssh_error(int err);
/* SHA256:..., as OpenSSH shows a key */
void ssh_fingerprint(const uint8_t *blob, unsigned len, char out[52]);
/* base64 (RFC 4648), both ways; decode: the length, or -1 */
unsigned b64_encode(char *out, const uint8_t *in, unsigned len);
int b64_decode(uint8_t *out, unsigned size, const char *in);
#endif
