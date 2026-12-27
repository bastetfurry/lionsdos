/* SPDX-License-Identifier: GPL-3.0-only */
/* net.h on the host (Linux), with its sockets: to try TLS there first */
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#include "net.h"

int net_init(void)
{
    return 0;
}

int net_resolve(const char *name, uint8_t ip[4])
{
    struct addrinfo hints, *res;
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_INET;
    if (getaddrinfo(name, 0, &hints, &res))
        return -NE_NONAME;
    memcpy(ip, &((struct sockaddr_in *)res->ai_addr)->sin_addr, 4);
    freeaddrinfo(res);
    return 0;
}

int net_connect(const uint8_t ip[4], unsigned port)
{
    struct sockaddr_in a;
    int s = socket(AF_INET, SOCK_STREAM, 0);
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_port = htons((uint16_t)port);
    memcpy(&a.sin_addr, ip, 4);
    if (connect(s, (struct sockaddr *)&a, sizeof a)) {
        close(s);
        return -NE_RESET;
    }
    return s;
}

int net_send(int h, const void *data, unsigned len)
{
    const char *p = data;
    while (len) {
        ssize_t n = send(h, p, len, 0);
        if (n <= 0)
            return -NE_NOTCONN;
        p += n;
        len -= (unsigned)n;
    }
    return 0;
}

int net_recv(int h, void *data, unsigned len)
{
    struct pollfd p = { h, POLLIN, 0 };
    ssize_t n;
    if (poll(&p, 1, 60000) <= 0)
        return -NE_TIMEOUT;
    n = recv(h, data, len, 0);
    return n < 0 ? -NE_RESET : (int)n;
}

int net_poll(int h, void *data, unsigned len)
{
    struct pollfd p = { h, POLLIN, 0 };
    ssize_t n;
    if (poll(&p, 1, 0) <= 0)
        return 0;
    n = recv(h, data, len, 0);
    return n < 0 ? -NE_RESET : n ? (int)n : -NE_CLOSED;
}

void net_close(int h)
{
    shutdown(h, SHUT_WR);
    close(h);
}

void net_abort(int h)
{
    close(h);
}

const char *net_error(int err)
{
    switch (-err) {
    case NE_NONAME: return "name not known";
    case NE_RESET: return "connection refused";
    case NE_TIMEOUT: return "nothing came";
    default: return "error";
    }
}

uint32_t net_stamp(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint32_t)t.tv_nsec ^ (uint32_t)t.tv_sec;
}

uint32_t net_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint32_t)(t.tv_sec * 1000 + t.tv_nsec / 1000000);
}

#include <fcntl.h>
void rand_host(uint8_t *out, unsigned len)
{
    int f = open("/dev/urandom", O_RDONLY);
    if (f >= 0) {
        if (read(f, out, len) < 0)
            memset(out, 0, len);
        close(f);
    }
}
