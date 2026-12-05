// Steam / Sunshine streaming glue around Moonlight's core (moonlight-common-c, GPL-3.0).
// Kept separate from rp_session (libchiaki) on purpose. Moonlight runs one connection at a time,
// so this glue does too.
#ifndef ML_STREAM_H
#define ML_STREAM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    void *user;
    void (*log)(void *user, const char *msg);
    void (*stage)(void *user, int stage, bool failed, int error);   // connection progress (Moonlight STAGE_*)
    void (*started)(void *user);
    void (*terminated)(void *user, int error);                      // 0 = host ended it normally
    // One whole frame, Annex B, parameter sets first and in order. Copied: valid only during the call.
    // Return false when it could not be shown: a keyframe is then requested.
    bool (*video)(void *user, const uint8_t *buf, size_t len, bool keyframe);
    // Per-frame timing for the stats overlay (microseconds; host_us = 0 when the host does not report it).
    void (*frame_timing)(void *user, uint32_t receive_us, uint32_t queue_us, uint32_t host_us);
    void (*audio_format)(void *user, int channels, int rate);      // as negotiated with the host
    void (*audio)(void *user, const int16_t *pcm, int frames);     // decoded, interleaved
    void (*rumble)(void *user, uint16_t low, uint16_t high);
    void (*status)(void *user, bool poor);
} MLCallbacks;

typedef struct {
    const char *address;        // host IP or name
    const char *app_version;    // serverinfo <appversion>
    const char *gfe_version;    // serverinfo <GfeVersion>
    const char *rtsp_url;       // <sessionUrl0> from /launch or /resume (may be empty)
    int codec_support;          // serverinfo <ServerCodecModeSupport>
    int width, height, fps, bitrate_kbps;
    bool hevc;
    uint8_t ri_key[16];         // remote input AES key sent in /launch
    int ri_key_id;
} MLConfig;

int ml_probe(void);                              // 0 when Moonlight, Opus and OpenSSL are linked
int ml_start(const MLConfig *cfg, MLCallbacks cb); // blocking until streaming or failed; run off the main thread
void ml_interrupt(void);                         // makes a pending ml_start give up
void ml_stop(void);
// XInput-style pad: Moonlight button flags, triggers 0..255, sticks with Y up-positive.
void ml_send_pad(int buttons, uint8_t lt, uint8_t rt, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
bool ml_rtt(uint32_t *rtt_ms, uint32_t *variance_ms);
const char *ml_launch_query(void);                // extra /launch query parameters Moonlight needs

#endif
