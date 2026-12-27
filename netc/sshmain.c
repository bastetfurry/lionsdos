/* SPDX-License-Identifier: GPL-3.0-only */
/* SSH.EXE: SSH, SCP (SCP.COM starts us with /SCP first) and -keygen.
   The keys in %SSHKEYDIR%, C:\DOS\SSHKEYS if it is not set: ID25519 (as
   OpenSSH writes it, not encrypted), ID25519.PUB, KNOWN (the hosts' keys,
   as known_hosts) */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "crypto.h"
#include "net.h"
#include "rand.h"
#include "ssh.h"
#ifdef __WATCOMC__
#include <bios.h>
#include <direct.h>
#include <dos.h>
#include <fcntl.h>
#include <io.h>
extern void __cdecl vt_init(void);      /* (netc/vtc.asm) */
extern void __cdecl vt_done(void);
extern void __cdecl vt_sync(void);
extern void __cdecl vt_put(const char *p, unsigned n);
extern unsigned __cdecl vt_reply(char *out);
extern unsigned __cdecl vt_key(unsigned key, char *out);
extern unsigned __cdecl vt_size(void);
#define SLASH '\\'
#else
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>
#define SLASH '/'
#endif

#define FAIL 255                        /* errorlevel: not connected, as ssh's */

static ssh s;
static int verbose, quiet, accept_new;
static char keydir[96], keyfile[128], knownfile[128];
static char user[64], host[96];
static unsigned port = 22;
static uint8_t seed[32], pub[32];
static int haskey;

static void die(const char *what, const char *why)
{
    fprintf(stderr, "%s: %s\n", what, why);
    exit(FAIL);
}

/* ---- the keyboard ---- */

#ifdef __WATCOMC__
static unsigned getkey(void)
{
    unsigned k = _bios_keybrd(_KEYBRD_READ);
    rand_add(&k, sizeof k);
    {
        uint32_t t = net_stamp();       /* (when: the pool) */
        rand_add(&t, sizeof t);
    }
    return k;
}
#endif

/* A line from the keyboard, shown or not: 0, or -1 for Esc */
static int ask(const char *prompt, int echo, char *out, unsigned size)
{
    unsigned n = 0;
    fputs(prompt, stderr);
    fflush(stderr);
#ifdef __WATCOMC__
    for (;;) {
        unsigned k = getkey() & 0xff;
        if (k == 13)
            break;
        if (k == 27) {
            fputc('\n', stderr);
            return -1;
        }
        if (k == 8) {
            if (n) {
                n--;
                if (echo)
                    fputs("\b \b", stderr);
            }
        } else if (k >= 32 && n < size - 1) {
            out[n++] = (char)k;
            if (echo)
                fputc((int)k, stderr);
        }
    }
    fputc('\n', stderr);
#else
    {
        FILE *tty = fopen("/dev/tty", "r");
        struct termios t, old;
        if (!tty)
            return -1;
        tcgetattr(fileno(tty), &old);
        t = old;
        if (!echo)
            t.c_lflag &= ~(tcflag_t)ECHO;
        tcsetattr(fileno(tty), TCSANOW, &t);
        if (!fgets(out, (int)size, tty))
            out[0] = 0;
        tcsetattr(fileno(tty), TCSANOW, &old);
        fclose(tty);
        if (!echo)
            fputc('\n', stderr);
        n = (unsigned)strcspn(out, "\r\n");
    }
#endif
    out[n] = 0;
    return 0;
}

/* ---- files of keys ---- */

static void paths(const char *key)
{
    const char *d = getenv("SSHKEYDIR");
#ifdef __WATCOMC__
    strncpy(keydir, d && *d ? d : "C:\\DOS\\SSHKEYS", sizeof keydir - 14);
#else
    strncpy(keydir, d && *d ? d : ".", sizeof keydir - 14);
#endif
    keydir[sizeof keydir - 14] = 0;
    if (*keydir && keydir[strlen(keydir) - 1] != SLASH)
        sprintf(keydir + strlen(keydir), "%c", SLASH);
    if (key)
        strncpy(keyfile, key, sizeof keyfile - 1);
    else
        sprintf(keyfile, "%sID25519", keydir);
    sprintf(knownfile, "%sKNOWN", keydir);
}

static unsigned get32(const uint8_t *p)
{
    return (unsigned)((uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (unsigned)p[2] << 8 | p[3]);
}

/* OpenSSH's private key file (PROTOCOL.key): 0, or what is wrong */
static const char *loadkey(const char *name)
{
    static char text[2048];
    static uint8_t raw[1536];
    FILE *f = fopen(name, "r");
    char *b, *e;
    const uint8_t *p, *end;
    int n;
    unsigned i, len;
    if (!f)
        return "";
    n = (int)fread(text, 1, sizeof text - 1, f);
    fclose(f);
    text[n < 0 ? 0 : n] = 0;
    if (!(b = strstr(text, "-----BEGIN OPENSSH PRIVATE KEY-----"))
        || !(e = strstr(b, "-----END OPENSSH PRIVATE KEY-----")))
        return "not an OpenSSH key";
    b = strchr(b, '\n');
    *e = 0;
    if (!b || (n = b64_decode(raw, sizeof raw, b + 1)) < 15 || memcmp(raw, "openssh-key-v1", 15))
        return "not an OpenSSH key";
    p = raw + 15;
    end = raw + n;
    for (i = 0; i < 3; i++) {           /* cipher, kdf, its options */
        if (end - p < 4 || (len = get32(p)) > (unsigned)(end - p - 4))
            return "broken";
        if (i == 0 && (len != 4 || memcmp(p + 4, "none", 4)))
            return "encrypted (ssh-keygen -p -N \"\" -f file, on Unix, takes that off)";
        p += 4 + len;
    }
    if (end - p < 8 || get32(p) != 1)
        return "not one key";
    p += 4;
    len = get32(p);                     /* the public blob */
    p += 4 + len;
    if (end - p < 12 || get32(p + 4) != get32(p + 8))
        return "broken";
    p += 12;
    if (end - p < 4 + 11 || get32(p) != 11 || memcmp(p + 4, "ssh-ed25519", 11))
        return "not Ed25519 (the only kind SSH has)";
    p += 15;
    if (end - p < 4 + 32 + 4 + 64 || get32(p) != 32 || get32(p + 36) != 64)
        return "broken";
    memcpy(pub, p + 4, 32);
    memcpy(seed, p + 40, 32);
    crypto_wipe(raw, sizeof raw);
    crypto_wipe(text, sizeof text);
    haskey = 1;
    return 0;
}

static void put32b(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static unsigned putstr(uint8_t *p, const void *d, unsigned n)
{
    put32b(p, n);
    memcpy(p + 4, d, n);
    return 4 + n;
}

static unsigned pubblob(uint8_t *o)
{
    unsigned n = putstr(o, "ssh-ed25519", 11);
    return n + putstr(o + n, pub, 32);
}

static void mkdirs(const char *dir)
{
    char path[96], *p;
    strcpy(path, dir);
    for (p = path + 1; *p; p++)
        if (*p == SLASH && p[-1] != ':') {
            *p = 0;
#ifdef __WATCOMC__
            mkdir(path);
#else
            mkdir(path, 0700);
#endif
            *p = SLASH;
        }
}

static int keygen(const char *comment)
{
    static uint8_t raw[400];
    static char text[700];
    uint8_t priv[64];
    unsigned n = 0, start, i;
    uint32_t check;
    FILE *f;
    char name[140];
    if (!comment)
        comment = "lionsdos";
    if ((f = fopen(keyfile, "r")) != 0) {
        fclose(f);
        die(keyfile, "is there already");
    }
#ifdef __WATCOMC__
    fputs("Type at random until the line is full, for the randomness:\n", stderr);
    for (i = 0; i < 64; i++) {          /* the times between keys */
        getkey();
        fputc('.', stderr);
    }
    fputc('\n', stderr);
#endif
    rand_stir();
    rand_bytes(seed, 32);
    ed25519_public(pub, seed);
    memcpy(raw, "openssh-key-v1", 15);
    n = 15;
    n += putstr(raw + n, "none", 4);
    n += putstr(raw + n, "none", 4);
    n += putstr(raw + n, "", 0);
    put32b(raw + n, 1);
    n += 4;
    put32b(raw + n, 51);
    n += 4;
    n += pubblob(raw + n);
    start = n;                          /* the private part, padded to 8 */
    n += 4;
    rand_bytes((uint8_t *)&check, 4);
    put32b(raw + n, check);
    put32b(raw + n + 4, check);
    n += 8;
    n += pubblob(raw + n);
    memcpy(priv, seed, 32);
    memcpy(priv + 32, pub, 32);
    n += putstr(raw + n, priv, 64);
    n += putstr(raw + n, comment, (unsigned)strlen(comment));
    for (i = 1; (n - start - 4) % 8; i++)
        raw[n++] = (uint8_t)i;
    put32b(raw + start, n - start - 4);
    mkdirs(keyfile);
    if (!(f = fopen(keyfile, "w")))
        die(keyfile, "cannot be written");
    fputs("-----BEGIN OPENSSH PRIVATE KEY-----\n", f);
    b64_encode(text, raw, n);
    for (i = 0; text[i]; i += 70)
        fprintf(f, "%.70s\n", text + i);
    fputs("-----END OPENSSH PRIVATE KEY-----\n", f);
    fclose(f);
    sprintf(name, "%s.PUB", keyfile);
    if (!(f = fopen(name, "w")))
        die(name, "cannot be written");
    n = pubblob(raw);
    b64_encode(text, raw, n);
    fprintf(f, "ssh-ed25519 %s %s\n", text, comment);
    fclose(f);
    ssh_fingerprint(raw, n, text);
    printf("%s and %s written; the key is %s\n", keyfile, name, text);
    printf("For a server: its line goes into ~/.ssh/authorized_keys there.\n");
    crypto_wipe(priv, sizeof priv);
    crypto_wipe(raw, sizeof raw);
    return 0;
}

/* The host key against KNOWN: there, 0; another, no; new: asked, kept */
static int known(ssh *c)
{
    static char line[1024], text[800], name[110], fp[52];
    FILE *f;
    int found = 0;
    if (port == 22)
        strcpy(name, host);
    else
        sprintf(name, "[%s]:%u", host, port);
    b64_encode(text, c->hostkey, c->hklen);
    if ((f = fopen(knownfile, "r")) != 0) {
        while (fgets(line, sizeof line, f)) {
            char *h = strtok(line, " \t\r\n"), *type = strtok(0, " \t\r\n"),
                 *key = strtok(0, " \t\r\n");
            if (!h || !type || !key || *h == '#')
                continue;
            {
                char *n = strtok(h, ",");    /* (names, comma-separated) */
                for (; n; n = strtok(0, ","))
                    if (!strcmp(n, name))
                        break;
                if (!n)
                    continue;
            }
            if (!strcmp(key, text)) {
                fclose(f);
                return 0;
            }
            found = 1;
        }
        fclose(f);
    }
    ssh_fingerprint(c->hostkey, c->hklen, fp);
    if (found) {
        fprintf(stderr, "WARNING: %s has another host key than %s knows:\n"
                "%s %s\nSomeone may be in between. If the server got a new key, "
                "take its line out of %s.\n", name, knownfile, c->hostalg, fp, knownfile);
        return -SE_HOSTKEY;
    }
    if (!accept_new) {
        char yes[8];
        fprintf(stderr, "%s is not known. Its key: %s %s\n", name, c->hostalg, fp);
        if (ask("Go on and keep it (yes/no)? ", 1, yes, sizeof yes) || strcmp(yes, "yes"))
            return -SE_DENIED;
    }
    mkdirs(knownfile);
    if ((f = fopen(knownfile, "a")) != 0) {
        const char *type = c->hostalg;
        if (!strncmp(type, "rsa-sha2", 8))
            type = "ssh-rsa";
        fprintf(f, "%s %s %s\n", name, type, text);
        fclose(f);
        if (!quiet)
            fprintf(stderr, "%s kept in %s\n", name, knownfile);
    }
    return 0;
}

/* ---- connecting ---- */

static void target(const char *arg, const char *luser)
{
    const char *at = strrchr(arg, '@');
    const char *name = at ? at + 1 : arg;
    if (at) {
        unsigned n = (unsigned)(at - arg);
        if (n >= sizeof user)
            n = sizeof user - 1;
        memcpy(user, arg, n);
        user[n] = 0;
    } else if (luser)
        strncpy(user, luser, sizeof user - 1);
    else {
        const char *u = getenv("USER");
        if (!u)
            die("ssh", "who? user@host, or -l user, or SET USER=...");
        strncpy(user, u, sizeof user - 1);
    }
    strncpy(host, name, sizeof host - 1);
}

static void connect_(void)
{
    uint8_t ip[4];
    int h, e;
    const char *why;
    if ((why = loadkey(keyfile)) != 0 && *why)
        fprintf(stderr, "%s: %s; no key then\n", keyfile, why);
    if ((e = net_init()) != 0)
        die("ssh", net_error(e));
    if ((e = net_resolve(host, ip)) != 0)
        die(host, net_error(e));
    if ((h = net_connect(ip, port)) < 0)
        die(host, net_error(h));
    s.verbose = verbose;
    s.ask = ask;
    s.known = known;
    if ((e = ssh_start(&s, h)) != 0) {
        net_abort(h);
        die(host, s.why[0] ? s.why : ssh_error(e));
    }
    if ((e = ssh_login(&s, user, haskey ? seed : 0, haskey ? pub : 0)) != 0) {
        net_abort(h);
        die(host, e == -SE_AUTH ? "not let in (no key or password it takes)" : ssh_error(e));
    }
    crypto_wipe(seed, sizeof seed);
    if (verbose)
        fprintf(stderr, "* logged in as %s\n", user);
}

static void lost(int e)
{
    die(host, s.why[0] ? s.why : ssh_error(e));
}

/* ---- the session ---- */

static void tostd(void *ctx, int err, const uint8_t *p, unsigned n)
{
    (void)ctx;
    fwrite(p, 1, n, err ? stderr : stdout);
}

#ifdef __WATCOMC__
static void toscreen(void *ctx, int err, const uint8_t *p, unsigned n)
{
    (void)ctx;
    (void)err;
    vt_put((const char *)p, n);
}

/* The terminal: keys to the server, what comes to the screen; ~. after
   Enter ends it */
static int terminal(const char *command)
{
    static char buf[32];
    unsigned size, n;
    int e, line = 1, tilde = 0;
    vt_init();
    size = vt_size();
    s.data = toscreen;
    if ((e = ssh_session(&s, "ansi", size & 0xff, size >> 8, command)) != 0) {
        vt_done();
        lost(e);
    }
    while (!s.closed) {
        int busy = 0;
        while ((e = ssh_poll(&s, 0)) > 0)
            busy = 1;
        if (e < 0)
            break;
        if ((n = vt_reply(buf)) != 0)
            ssh_write(&s, buf, n);
        if (busy)
            vt_sync();
        if (_bios_keybrd(_KEYBRD_READY)) {
            unsigned k = getkey();
            if (tilde) {
                tilde = 0;
                if ((k & 0xff) == '.')
                    break;
                if ((k & 0xff) != '~')
                    ssh_write(&s, "~", 1);
            } else if (line && (k & 0xff) == '~') {
                tilde = 1;
                continue;
            }
            line = (k & 0xff) == 13;
            if ((n = vt_key(k, buf)) != 0 && (e = ssh_write(&s, buf, n)) < 0)
                break;
        }
    }
    vt_done();
    ssh_bye(&s);
    net_close(s.h);
    if (e < 0 && !s.closed)
        lost(e);
    if (!quiet)
        fprintf(stderr, "\r\nConnection to %s closed.\r\n", host);
    return s.status < 0 ? 0 : s.status & 0xff;
}
#endif

/* A command, its output to stdout and stderr; stdin to it when it is not
   the keyboard */
static int run(const char *command)
{
    int e;
    s.data = tostd;
#ifdef __WATCOMC__
    setmode(fileno(stdout), O_BINARY);
#endif
    if ((e = ssh_session(&s, 0, 0, 0, command)) != 0)
        lost(e);
    if (!isatty(fileno(stdin))) {
        static char buf[2048];
        unsigned n;
#ifdef __WATCOMC__
        setmode(fileno(stdin), O_BINARY);
#endif
        while ((n = (unsigned)fread(buf, 1, sizeof buf, stdin)) != 0)
            if ((e = ssh_write(&s, buf, n)) < 0)
                lost(e);
    }
    ssh_send_eof(&s);
    while (!s.closed)
        if ((e = ssh_poll(&s, 1)) < 0) {
            if (s.status >= 0)
                break;
            lost(e);
        }
    fflush(stdout);
    ssh_bye(&s);
    net_close(s.h);
    return s.status < 0 ? FAIL : s.status & 0xff;
}

/* ---- SCP: the old protocol, rcp's, with scp -t and scp -f there ---- */

static struct {
    uint8_t q[512];                     /* what came, but files' bytes */
    unsigned n;
    FILE *f;                            /* a file coming in */
    uint32_t left;
    int writing, failed;
} sc;

static void toscp(void *ctx, int err, const uint8_t *p, unsigned n)
{
    (void)ctx;
    if (err) {
        fwrite(p, 1, n, stderr);
        return;
    }
    while (n) {
        if (sc.writing && sc.left) {
            unsigned k = n;
            if (k > sc.left)
                k = (unsigned)sc.left;
            if (fwrite(p, 1, k, sc.f) != k)
                sc.failed = 1;
            sc.left -= k;
            p += k;
            n -= k;
            continue;
        }
        sc.writing = 0;
        if (sc.n < sizeof sc.q)
            sc.q[sc.n++] = *p;
        p++;
        n--;
    }
}

/* A byte or a line from the other scp: waits */
static int scpbyte(void)
{
    while (!sc.n) {
        int e = ssh_poll(&s, 1);
        if (e < 0)
            lost(e);
        if (s.closed && !sc.n)
            return -1;
    }
    {
        int c = sc.q[0];
        memmove(sc.q, sc.q + 1, --sc.n);
        return c;
    }
}

static int scpline(char *out, unsigned size)
{
    unsigned n = 0;
    int c;
    while ((c = scpbyte()) >= 0 && c != '\n')
        if (n < size - 1)
            out[n++] = (char)c;
    out[n] = 0;
    return c < 0 ? -1 : 0;
}

/* The other side's ack: 0, or its complaint shown, 1 */
static int scpack(void)
{
    static char msg[256];
    int c = scpbyte();
    if (!c)
        return 0;
    if (c < 0) {
        fprintf(stderr, "scp: the other side ended\n");
        return 1;
    }
    scpline(msg, sizeof msg);
    fprintf(stderr, "scp: %s\n", msg);
    return 1;
}

static const char *basename_(const char *p)
{
    const char *b = p, *q;
    for (q = p; *q; q++)
        if (*q == '\\' || *q == '/' || *q == ':')
            b = q + 1;
    return b;
}

static int sendfile(const char *path)
{
    static char buf[4096], head[160];
    FILE *f = fopen(path, "rb");
    long size;
    uint32_t done = 0;
    unsigned n;
    int e;
    if (!f) {
        fprintf(stderr, "scp: %s: cannot be read\n", path);
        return 1;
    }
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    fseek(f, 0, SEEK_SET);
    sprintf(head, "C0644 %ld %s\n", size, basename_(path));
    for (n = 6; head[n]; n++)           /* DOS's names have no case: Unix's small */
        head[n] = (char)tolower((unsigned char)head[n]);
    if ((e = ssh_write(&s, head, (unsigned)strlen(head))) < 0)
        lost(e);
    if (scpack()) {
        fclose(f);
        return 1;
    }
    while ((n = (unsigned)fread(buf, 1, sizeof buf, f)) != 0) {
        if ((e = ssh_write(&s, buf, n)) < 0)
            lost(e);
        done += n;
        if (!quiet)
            fprintf(stderr, "\r%s: %lu of %ld bytes", basename_(path), (unsigned long)done, size);
    }
    fclose(f);
    if (!quiet)
        fputc('\n', stderr);
    if ((e = ssh_write(&s, "", 1)) < 0)
        lost(e);
    return scpack();
}

/* The files that a name with * or ? means, one after another (DOS) */
static int sendall(const char *pattern)
{
#ifdef __WATCOMC__
    struct find_t ft;
    char path[128];
    const char *b = basename_(pattern);
    int bad = 0, any = 0;
    if (!strpbrk(pattern, "*?"))
        return sendfile(pattern);
    if (_dos_findfirst(pattern, _A_NORMAL | _A_RDONLY | _A_ARCH, &ft)) {
        fprintf(stderr, "scp: %s: no such files\n", pattern);
        return 1;
    }
    do {
        sprintf(path, "%.*s%s", (int)(b - pattern), pattern, ft.name);
        bad |= sendfile(path);
        any = 1;
    } while (!_dos_findnext(&ft));
    return bad || !any;
#else
    return sendfile(pattern);
#endif
}

static int isdir(const char *p)
{
#ifdef __WATCOMC__
    unsigned attr;
    if (!*p || !strcmp(p, ".") || p[strlen(p) - 1] == '\\' || p[strlen(p) - 1] == ':')
        return 1;
    return !_dos_getfileattr(p, &attr) && attr & _A_SUBDIR;
#else
    struct stat st;
    return !stat(p, &st) && S_ISDIR(st.st_mode);
#endif
}

static int getfiles(const char *dest)
{
    static char head[300], path[160];
    int bad = 0, e, dir = isdir(dest);
    if ((e = ssh_write(&s, "", 1)) < 0)
        lost(e);
    for (;;) {
        int c = scpbyte();
        char *size, *name;
        if (c < 0)
            break;
        if (c == 1 || c == 2) {         /* a complaint */
            scpline(head, sizeof head);
            fprintf(stderr, "scp: %s\n", head);
            bad = 1;
            if (c == 2)
                break;
            continue;
        }
        head[0] = (char)c;
        scpline(head + 1, sizeof head - 1);
        if (head[0] == 'T') {           /* (times: not asked for, passed over) */
            ssh_write(&s, "", 1);
            continue;
        }
        if (head[0] != 'C' || !(size = strchr(head, ' ')) || !(name = strchr(size + 1, ' '))) {
            fprintf(stderr, "scp: what came is not a file (-r is not there yet)\n");
            bad = 1;
            break;
        }
        name++;
        if (dir)
            sprintf(path, "%s%s%s", dest, *dest && !strchr("\\/:", dest[strlen(dest) - 1])
                    ? (SLASH == '\\' ? "\\" : "/") : "", name);
        else
            strcpy(path, dest);
        sc.left = strtoul(size + 1, 0, 10);
        if (!(sc.f = fopen(path, "wb"))) {
            static char no[200];
            sprintf(no, "%c%s: cannot be written\n", 2, path);
            ssh_write(&s, no, (unsigned)strlen(no));
            fprintf(stderr, "scp: %s: cannot be written\n", path);
            return 1;
        }
        sc.writing = 1;
        sc.failed = 0;
        {
            uint32_t size0 = sc.left;
            if ((e = ssh_write(&s, "", 1)) < 0)
                lost(e);
            while (sc.left) {
                if ((e = ssh_poll(&s, 1)) < 0)
                    lost(e);
                if (!quiet)
                    fprintf(stderr, "\r%s: %lu of %lu bytes", name,
                            (unsigned long)(size0 - sc.left), (unsigned long)size0);
                if (s.closed && sc.left)
                    break;
            }
            if (!quiet)
                fprintf(stderr, "\r%s: %lu of %lu bytes\n", name,
                        (unsigned long)(size0 - sc.left), (unsigned long)size0);
        }
        fclose(sc.f);
        sc.f = 0;
        sc.writing = 0;
        if (sc.left || sc.failed) {
            remove(path);
            fprintf(stderr, "scp: %s: not all of it came\n", path);
            return 1;
        }
        if (scpack())
            bad = 1;
        ssh_write(&s, "", 1);
    }
    return bad;
}

static int remote(const char *a)        /* [user@]host:path, not C:\... */
{
    const char *c = strchr(a, ':');
    return c && c - a > 1;
}

static int scp(int argc, char **argv, int i, const char *luser)
{
    static char command[300];
    char *dest = argv[argc - 1];
    char *colon;
    int e, bad = 0, j;
    if (argc - i < 2)
        die("scp", "from what to what?");
    if (remote(dest)) {                 /* upload */
        for (j = i; j < argc - 1; j++)
            if (remote(argv[j]))
                die("scp", "from one server to another: not here");
        colon = strchr(dest, ':');
        *colon = 0;
        target(dest, luser);
        sprintf(command, "scp -t %s-- %s", argc - i > 2 ? "-d " : "", colon[1] ? colon + 1 : ".");
        connect_();
        s.data = toscp;
        if ((e = ssh_session(&s, 0, 0, 0, command)) != 0)
            lost(e);
        if (scpack())
            bad = 1;
        for (j = i; !bad && j < argc - 1; j++)
            bad |= sendall(argv[j]);
    } else {                            /* download */
        if (argc - i != 2 || !remote(argv[i]))
            die("scp", "one of the two must be host:path");
        colon = strchr(argv[i], ':');
        *colon = 0;
        target(argv[i], luser);
        sprintf(command, "scp -f -- %s", colon + 1);
        connect_();
        s.data = toscp;
        if ((e = ssh_session(&s, 0, 0, 0, command)) != 0)
            lost(e);
        bad = getfiles(dest);
    }
    ssh_send_eof(&s);
    while (!s.closed && ssh_poll(&s, 1) >= 0)
        ;
    ssh_bye(&s);
    net_close(s.h);
    return bad || s.status > 0;
}

/* ---- the command line ---- */

/* asked: /?, to stdout and errorlevel 0 */
static void usage(int scpmode, int asked)
{
    FILE *o = asked ? stdout : stderr;
    if (scpmode)
        fputs("Usage: SCP [-qvy] [-P port] [-i key] from... to\n"
              "       a remote file is [user@]host:path\n", o);
    else
        fputs("Usage: SSH [-tqvy] [-p port] [-l user] [-i key] [user@]host [command]\n"
              "       SSH -keygen [-f file] [-C comment]\n", o);
    exit(asked ? 0 : FAIL);
}

int main(int argc, char **argv)
{
    static char command[300];
    const char *luser = 0, *key = 0, *comment = 0;
    int i = 1, scpmode = 0, tty = 0, gen = 0;
    if (argc > 1 && !strcmp(argv[argc - 1], "/?")) {
        usage(argc > 2 && !strcmp(argv[1], "/SCP"), 1);
    }
    if (argc > 1 && !strcmp(argv[1], "/SCP")) {
        scpmode = 1;
        i = 2;
    }
    for (; i < argc && argv[i][0] == '-'; i++) {
        const char *a = argv[i] + 1;
        if (!strcmp(a, "keygen") && !scpmode) {
            gen = 1;
            continue;
        }
        for (; *a; a++)
            switch (*a) {
            case 'q': quiet = 1; break;
            case 'v': verbose = 1; break;
            case 'y': accept_new = 1; break;
            case 't': tty = 1; break;
            case 'T': tty = 0; break;
            case 'p': case 'P': case 'l': case 'i': case 'f': case 'C': {
                const char *v = a[1] ? a + 1 : (++i < argc ? argv[i] : 0);
                if (!v || (*a == 'p' && scpmode) || (*a == 'P' && !scpmode))
                    usage(scpmode, 0);
                if (*a == 'p' || *a == 'P')
                    port = (unsigned)atoi(v);
                else if (*a == 'l')
                    luser = v;
                else if (*a == 'i' || *a == 'f')
                    key = v;
                else
                    comment = v;
                a = v + strlen(v) - 1;
                break;
            }
            default:
                usage(scpmode, 0);
            }
    }
    paths(key);
    if (gen)
        return keygen(comment);
    if (scpmode)
        return scp(argc, argv, i, luser);
    if (i >= argc)
        usage(0, 0);
    target(argv[i++], luser);
    for (; i < argc; i++) {
        if (strlen(command) + strlen(argv[i]) + 2 >= sizeof command)
            die("ssh", "the command is too long");
        if (*command)
            strcat(command, " ");
        strcat(command, argv[i]);
    }
    connect_();
#ifdef __WATCOMC__
    if (!*command || tty)
        return terminal(*command ? command : 0);
#else
    (void)tty;
#endif
    return run(*command ? command : 0);
}
