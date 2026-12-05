#include "rp_util.h"

#include <chiaki/base64.h>
#include <chiaki/random.h>
#include <chiaki/session.h>

int rp_random_bytes(uint8_t *buf, size_t size) { return (int)chiaki_random_bytes_crypt(buf, size); }

int rp_base64_encode(const uint8_t *in, size_t in_size, char *out, size_t out_size) {
    return (int)chiaki_base64_encode(in, in_size, out, out_size);
}

const char *rp_quit_reason_string(int reason) { return chiaki_quit_reason_string((ChiakiQuitReason)reason); }
