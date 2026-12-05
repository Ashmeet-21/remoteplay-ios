// Steam / Sunshine streaming glue around Moonlight's core (moonlight-common-c, GPL-3.0).
// Kept separate from rp_session (libchiaki) on purpose.
#ifndef ML_STREAM_H
#define ML_STREAM_H

#include <stdint.h>

// Links Moonlight, Opus multistream and OpenSSL together; returns 0 when all three answer.
int ml_probe(void);

#endif
