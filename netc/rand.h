/* SPDX-License-Identifier: GPL-3.0-only */
#ifndef RAND_H
#define RAND_H
#include <stdint.h>
void rand_stir(void);                       /* at the start, and now and then */
void rand_add(const void *data, unsigned len);
void rand_bytes(uint8_t *out, unsigned len);
#endif
