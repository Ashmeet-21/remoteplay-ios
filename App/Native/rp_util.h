// Small libchiaki helpers used by the app and its tests.
#ifndef RP_UTIL_H
#define RP_UTIL_H

#include <stddef.h>
#include <stdint.h>

int rp_random_bytes(uint8_t *buf, size_t size);  // crypto random (OpenSSL)
int rp_base64_encode(const uint8_t *in, size_t in_size, char *out, size_t out_size);
const char *rp_quit_reason_string(int reason);

#endif
