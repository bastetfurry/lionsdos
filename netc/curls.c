/* SPDX-License-Identifier: GPL-3.0-only */
/* CURLS: CURL for https:// (and http://), in C for TLS; CURL.COM hands
   https URLs to it, with the same options and errorlevels (curl's), and:
   -k  no check of the server's certificates
   -v  the handshake's steps and their times
   The roots are CERTS.DAT, beside the program */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __WATCOMC__
#include <fcntl.h>
#include <io.h>
#else
#include <unistd.h>
#endif
#include "net.h"
#include "tls.h"
#include "x509.h"

#define MAXHDR 4
#define MAXREDIR 20

static int silent, failhttp, inclhdr, headonly, follow, insecure, verbose, remote;
static const char *outname, *hdrs[MAXHDR];
static int nhdr;
static char host[64], path[256], loc[256], fname[64];
static unsigned port;
static int secure;
static FILE *out;
static int created, metered, haslen;
static unsigned long length, count;
static int conn = -1;
static uint32_t began;
static tls t;
static uint8_t *store;
static unsigned storelen;
static char buf[2048];
static unsigned bpos, blen;
static char lrnname[128];               /* CERTS.LRN, beside us */
static void save_learned(void);

static void quit(int code)
{
    if (metered)
        fputc('\n', stderr);
    if (conn >= 0)
        net_abort(conn);
    if (out && out != stdout)
        fclose(out);
    if (created && code)
        remove(outname);
    exit(code);
}

static void fail(int code, const char *fmt, const char *arg)
{
    if (metered) {
        fputc('\n', stderr);
        metered = 0;
    }
    fprintf(stderr, "curl: (%d) ", code);
    fprintf(stderr, fmt, arg);
    fputc('\n', stderr);
    quit(code);
}

static void usage(void)
{
    fputs("Usage: CURLS [-sfiILkv] [-o file | -O] [-H header] URL\n", stderr);
    exit(2);
}

/* ---- the connection, plain or TLS ---- */

static int get_more(void)
{
    int n = secure ? tls_read(&t, buf, sizeof buf) : net_recv(conn, buf, sizeof buf);
    if (n < 0)
        return n;
    bpos = 0;
    blen = (unsigned)n;
    return n;
}

static int put(const char *s, unsigned len)
{
    return secure ? tls_write(&t, s, len) : net_send(conn, s, len);
}

static void broken(int e)
{
    fail(e == -NE_TIMEOUT ? 28 : 56, "Failure when receiving data from the peer: %s",
         tls_error(e));
}

/* A line of the head, without CR LF; 0 at the end of the data */
static int line(char *l, unsigned size)
{
    unsigned n = 0;
    for (;;) {
        char ch;
        if (bpos >= blen) {
            int e = get_more();
            if (e < 0)
                broken(e);
            if (!e)
                return n ? 1 : 0;
        }
        ch = buf[bpos++];
        if (ch == '\n')
            break;
        if (n < size - 1)
            l[n++] = ch;
    }
    if (n && l[n - 1] == '\r')
        n--;
    l[n] = 0;
    return 1;
}

/* ---- the URL ---- */

static void parse(const char *url)
{
    const char *p = strstr(url, "://"), *h;
    unsigned n = 0;
    if (p) {
        if ((p - url == 5 && !strncmp(url, "https", 5)) || (p - url == 5 && !strncmp(url, "HTTPS", 5)))
            secure = 1;
        else if (p - url == 4 && (!strncmp(url, "http", 4) || !strncmp(url, "HTTP", 4)))
            secure = 0;
        else {
            static char scheme[16];
            sprintf(scheme, "%.*s", (int)(p - url < 15 ? p - url : 15), url);
            fail(1, "Protocol \"%s\" not supported", scheme);
        }
        url = p + 3;
    }
    port = secure ? 443 : 80;
    for (h = url; *h && !strchr(":/?#", *h); h++)
        if (n < sizeof host - 1)
            host[n++] = *h;
        else
            fail(3, "URL rejected: %s", "Malformed input");
    host[n] = 0;
    if (!n)
        fail(3, "URL rejected: %s", "Malformed input");
    if (*h == ':') {
        port = (unsigned)strtoul(h + 1, (char **)&h, 10);
        if (!port || (*h && !strchr("/?#", *h)))
            fail(3, "URL rejected: %s", "Malformed input");
    }
    n = 0;
    if (*h != '/')
        path[n++] = '/';
    for (; *h && *h != '#' && *h != ' '; h++)
        if (n < sizeof path - 1)
            path[n++] = *h;
        else
            fail(3, "URL rejected: %s", "Malformed input");
    path[n] = 0;
}

static void lastpart(void)
{
    const char *p = strrchr(path, '/') + 1;
    unsigned n = 0;
    while (*p && *p != '?' && n < sizeof fname - 1)
        fname[n++] = *p++;
    fname[n] = 0;
    if (!n)
        fail(23, "Remote file name has no length%s", "");
    outname = fname;
}

/* ---- the output ---- */

static void open_out(void)
{
    if (out)
        return;
    if (outname) {
        if (!(out = fopen(outname, "wb")))
            fail(23, "Failed to open the output file %s", outname);
        created = 1;
    } else {
        out = stdout;
#ifdef __WATCOMC__
        setmode(fileno(stdout), O_BINARY);
#endif
    }
    metered = !silent && !isatty(fileno(out));
}

static void meter(void)
{
    if (!metered)
        return;
    if (haslen)
        fprintf(stderr, "\r%lu of %lu bytes", count, length);
    else
        fprintf(stderr, "\r%lu bytes", count);
}

static void write_out(const char *p, unsigned len, int body)
{
    if (body && haslen && length - count < len)
        len = (unsigned)(length - count);
    if (len && fwrite(p, 1, len, out) != len)
        fail(23, "Failure writing output to destination%s", "");
    if (body) {
        count += len;
        meter();
    }
}

/* ---- one request ---- */

static int redirecting(int code)
{
    return follow && (code == 301 || code == 302 || code == 303 || code == 307 || code == 308);
}

static void relocate(void)
{
    if (loc[0] == '/')
        strcpy(path, loc);
    else if (strstr(loc, "://"))
        parse(loc);
    else {
        char *slash = strrchr(path, '/');
        if (strlen(path) + strlen(loc) >= sizeof path)
            fail(3, "URL rejected: %s", "Malformed input");
        strcpy(slash + 1, loc);
    }
}

static void fetch(void)
{
    static char l[512];
    uint8_t ip[4];
    int e, code, redirs = 0;
    char *p;
again:
    if (secure && !t.ready) {
        t.verbose = verbose;
        tls_begin(&t);
    }
    began = net_ms();
    if ((e = net_resolve(host, ip)) != 0)
        fail(6, "Could not resolve host: %s", host);
    if ((conn = net_connect(ip, port)) < 0) {
        static char why[128];
        sprintf(why, "%s port %u: %s", host, port, net_error(conn));
        conn = -1;
        fail(7, "Failed to connect to %s", why);
    }
    bpos = blen = 0;
    if (verbose)
        fprintf(stderr, "* connected after %lu ms\n", (unsigned long)(net_ms() - began));
    if (secure) {
        e = tls_connect(&t, conn, host, insecure, store, storelen);
        save_learned();                 /* (a chain found good, even if the server
                                           gave up on us meanwhile) */
        if (e) {
            if (-e >= TLS_CERT)
                fail(-e == TLS_CERT + XE_STORE ? 77 : 60,
                     "SSL certificate problem: %s", tls_error(e));
            fail(35, "SSL connect error: %s", tls_error(e));
        }
    }
    sprintf(l, "%s %s HTTP/1.0\r\nHost: %s", headonly ? "HEAD" : "GET", path, host);
    if (port != (secure ? 443u : 80u))
        sprintf(l + strlen(l), ":%u", port);
    strcat(l, "\r\nUser-Agent: curl/LionsDOS\r\nAccept: */*\r\n");
    for (e = 0; e < nhdr; e++)
        if (strlen(l) + strlen(hdrs[e]) + 4 < sizeof l) {
            strcat(l, hdrs[e]);
            strcat(l, "\r\n");
        }
    strcat(l, "\r\n");
    if ((e = put(l, (unsigned)strlen(l))) != 0)
        fail(55, "Failed sending data to the peer: %s", tls_error(e));

    if (!line(l, sizeof l))
        fail(52, "Empty reply from server%s", "");
    if (strncmp(l, "HTTP/", 5) || !(p = strchr(l, ' ')) || !isdigit((unsigned char)p[1]))
        fail(8, "Weird server reply%s", "");
    code = atoi(p + 1);
    if (failhttp && code >= 400) {
        static char num[12];
        sprintf(num, "%d", code);
        fail(22, "The requested URL returned error: %s", num);
    }
    if (!redirecting(code))
        open_out();
    haslen = 0;
    loc[0] = 0;
    do {
        if ((inclhdr || headonly) && out) {
            write_out(l, (unsigned)strlen(l), 0);
            write_out("\r\n", 2, 0);
        }
        if (!line(l, sizeof l))
            broken(-NE_CLOSED);
        if (!strncmp(l, "Content-Length:", 15) || !strncmp(l, "content-length:", 15)) {
            length = strtoul(l + 15, 0, 10);
            haslen = 1;
        } else if (!strncmp(l, "Location:", 9) || !strncmp(l, "location:", 9)) {
            for (p = l + 9; *p == ' '; p++)
                ;
            strncpy(loc, p, sizeof loc - 1);
        }
    } while (l[0]);
    if ((inclhdr || headonly) && out)
        write_out("\r\n", 2, 0);
    if (redirecting(code) && loc[0]) {
        net_abort(conn);
        conn = -1;
        if (++redirs > MAXREDIR)
            fail(47, "Maximum (20) redirects followed%s", "");
        relocate();
        goto again;
    }
    open_out();
    if (!headonly) {
        count = 0;
        write_out(buf + bpos, blen - bpos, 1);
        while (!haslen || count < length) {
            int n = get_more();
            if (n < 0)
                broken(n);
            if (!n)
                break;
            write_out(buf, (unsigned)n, 1);
        }
        if (haslen && count < length)
            fail(18, "transfer closed with outstanding read data remaining%s", "");
    }
    if (secure)
        tls_close(&t);
    net_close(conn);
    conn = -1;
    if (metered) {
        fputc('\n', stderr);
        metered = 0;
    }
    if (verbose) {
        uint32_t ms = net_ms() - began;
        fflush(out);
        fprintf(stderr, "* %lu bytes in %lu ms", count, (unsigned long)ms);
        if (ms)
            fprintf(stderr, ", %lu bytes/s", (unsigned long)(count * 1000 / ms));
        fputc('\n', stderr);
    }
}


/* name, beside the program (CURLS.EXE's directory) */
static FILE *beside(const char *argv0, const char *name, char *path, const char *mode)
{
    char *slash;
    FILE *f;
    strncpy(path, argv0, 128 - 13);
    path[128 - 13] = 0;
    slash = strrchr(path, '\\');
    if (!slash)
        slash = strrchr(path, '/');
    strcpy(slash ? slash + 1 : path, name);
    if (!(f = fopen(path, mode)) && *mode == 'r' && (f = fopen(name, mode)) != 0)
        strcpy(path, name);
    return f;
}

static void load_store(const char *argv0)
{
    static char name[128];
    FILE *f;
    long len;
    if (!(f = beside(argv0, "CERTS.DAT", name, "rb")))
        return;
    fseek(f, 0, SEEK_END);
    len = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (len > 0 && len < 65000L && (store = malloc((unsigned)len)) != 0
        && fread(store, 1, (unsigned)len, f) == (size_t)len)
        storelen = (unsigned)len;
    fclose(f);
    if (verbose)
        fprintf(stderr, "* %s: %u bytes\n", name, storelen);
    /* CERTS.LRN: "LRN1", then 16 bytes of hash and 4 of the day it ends */
    if ((f = beside(argv0, "CERTS.LRN", lrnname, "rb")) != 0) {
        uint8_t e[20];
        if (fread(e, 1, 4, f) == 4 && !memcmp(e, "LRN1", 4))
            while (x509_nlrn < LRN_MAX && fread(e, 1, 20, f) == 20) {
                memcpy(x509_lrn[x509_nlrn].hash, e, 16);
                x509_lrn[x509_nlrn++].until = (long)e[16] | (long)e[17] << 8
                                              | (long)e[18] << 16 | (long)e[19] << 24;
            }
        fclose(f);
    }
}

static void save_learned(void)
{
    FILE *f;
    int i;
    if (!x509_lrn_new || !(f = fopen(lrnname, "wb")))
        return;                         /* (a disk that is write-protected) */
    fwrite("LRN1", 1, 4, f);
    for (i = 0; i < x509_nlrn; i++) {
        long u = x509_lrn[i].until;
        uint8_t d[4];
        d[0] = (uint8_t)u;
        d[1] = (uint8_t)(u >> 8);
        d[2] = (uint8_t)(u >> 16);
        d[3] = (uint8_t)(u >> 24);
        fwrite(x509_lrn[i].hash, 1, 16, f);
        fwrite(d, 1, 4, f);
    }
    fclose(f);
    x509_lrn_new = 0;
}

int main(int argc, char **argv)
{
    const char *url = 0;
    int i, e;
    for (i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (a[0] != '-' || !a[1]) {
            if (url)
                usage();
            url = a;
            continue;
        }
        for (a++; *a; a++)
            switch (*a) {
            case 's': silent = 1; break;
            case 'f': failhttp = 1; break;
            case 'i': inclhdr = 1; break;
            case 'I': headonly = 1; break;
            case 'L': follow = 1; break;
            case 'k': insecure = 1; break;
            case 'v': verbose = 1; break;
            case 'O': remote = 1; break;
            case 'o': case 'H':
                {
                    const char *v = a[1] ? a + 1 : (++i < argc ? argv[i] : 0);
                    if (!v)
                        usage();
                    if (*a == 'o')
                        outname = v;
                    else if (nhdr < MAXHDR)
                        hdrs[nhdr++] = v;
                    else
                        usage();
                    a = v + strlen(v) - 1;
                }
                break;
            default:
                usage();
            }
    }
    if (!url)
        usage();
    if ((e = net_init()) != 0) {
        fprintf(stderr, "%s\n", net_error(e));
        return 2;
    }
    parse(url);
    if (remote && !outname)
        lastpart();
    if (!insecure)                      /* (http may send us on to https) */
        load_store(argv[0]);
    fetch();
    quit(0);
    return 0;
}
