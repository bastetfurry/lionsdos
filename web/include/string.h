// SPDX-License-Identifier: GPL-3.0-only
// The little that Nuked-OPL3 needs of a C library; WebAssembly comes without.
#pragma once
#include <stddef.h>
void *memset(void *, int, size_t);
void *memcpy(void *, const void *, size_t);
