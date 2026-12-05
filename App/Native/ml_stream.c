#include "ml_stream.h"

#include <Limelight.h>
#include <opus/opus_multistream.h>
#include <openssl/evp.h>

int ml_probe(void) {
    STREAM_CONFIGURATION cfg;
    LiInitializeStreamConfiguration(&cfg);                    // Moonlight
    int opus = opus_multistream_decoder_get_size(1, 1);       // Opus (inside CChiaki)
    const EVP_MD *md = EVP_sha256();                          // OpenSSL (inside CChiaki)
    return (cfg.width == 0 && opus > 0 && md != NULL) ? 0 : -1;
}
