/* SPDX-License-Identifier: GPL-3.0-only */
/* Random numbers for keys. A PC has no source of its own: the pool takes
   the timer's fast counter (TCPIP.KMD's T_STAMP, 1.19 MHz) at moments the
   program cannot know beforehand, as when a packet came or a key was
   pressed, and the date and time; rand_add mixes more in. Out of it comes
   SHA-256 of the pool and a counter. On the host /dev/urandom too */
#include <string.h>
#include <time.h>
#include "crypto.h"
#include "net.h"
#include "rand.h"

static sha256_ctx pool;
static uint32_t counter;
static int ready;

void rand_add(const void *data, unsigned len)
{
    uint32_t t = net_stamp();
    if (!ready) {
        sha256_init(&pool);
        ready = 1;
    }
    sha256_update(&pool, &t, sizeof t);
    sha256_update(&pool, data, len);
}

void rand_stir(void)
{
    uint32_t t[2];
    unsigned i;
    t[0] = (uint32_t)time(0);
    t[1] = (uint32_t)clock();
    rand_add(t, sizeof t);
    for (i = 0; i < 64; i++) {          /* the counter, as the loop's own time varies */
        t[0] = net_stamp();
        rand_add(t, 4);
    }
#ifndef __WATCOMC__
    {
        extern void rand_host(uint8_t *out, unsigned len);
        uint8_t u[32];
        rand_host(u, sizeof u);
        rand_add(u, sizeof u);
    }
#endif
}

void rand_bytes(uint8_t *out, unsigned len)
{
    uint8_t block[32];
    while (len) {
        sha256_ctx c;
        unsigned take = len < 32 ? len : 32;
        counter++;
        rand_add(&counter, sizeof counter);
        c = pool;
        sha256_final(&c, block);
        memcpy(out, block, take);
        out += take;
        len -= take;
    }
    crypto_wipe(block, sizeof block);
}
