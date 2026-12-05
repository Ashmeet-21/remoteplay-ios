#include "ml_stream.h"

#include <Limelight.h>
#include <opus/opus_multistream.h>
#include <openssl/evp.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// Moonlight's callbacks carry no user pointer, and it runs one connection at a time: keep the state here.
static MLCallbacks g_cb;
static OpusMSDecoder *g_opus;
static int16_t *g_pcm;
static int g_samples_per_frame, g_channels;
static uint8_t *g_frame;          // reused frame buffer (one decoder thread)
static size_t g_frame_cap;

int ml_probe(void) {
    STREAM_CONFIGURATION cfg;
    LiInitializeStreamConfiguration(&cfg);
    int opus = opus_multistream_decoder_get_size(1, 1);
    const EVP_MD *md = EVP_sha256();
    return (cfg.width == 0 && opus > 0 && md != NULL) ? 0 : -1;
}

static uint64_t now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000u + (uint64_t)ts.tv_nsec / 1000u;
}

// ---------- connection listener ----------

static void on_log(const char *format, ...) {
    char buf[512];
    va_list ap;
    va_start(ap, format);
    vsnprintf(buf, sizeof(buf), format, ap);
    va_end(ap);
    size_t n = strlen(buf);
    if (n && buf[n - 1] == '\n') buf[n - 1] = 0;
    if (g_cb.log) g_cb.log(g_cb.user, buf);
}
static void on_stage_starting(int stage) { if (g_cb.stage) g_cb.stage(g_cb.user, stage, false, 0); }
static void on_stage_failed(int stage, int err) { if (g_cb.stage) g_cb.stage(g_cb.user, stage, true, err); }
static void on_started(void) { if (g_cb.started) g_cb.started(g_cb.user); }
static void on_terminated(int err) { if (g_cb.terminated) g_cb.terminated(g_cb.user, err); }
static void on_rumble(unsigned short pad, unsigned short low, unsigned short high) {
    if (pad == 0 && g_cb.rumble) g_cb.rumble(g_cb.user, low, high);
}
static void on_status(int status) { if (g_cb.status) g_cb.status(g_cb.user, status == CONN_STATUS_POOR); }

// ---------- video: join Moonlight's buffer chain into one Annex B frame ----------

static int on_video_setup(int format, int w, int h, int fps, void *ctx, int flags) {
    (void)ctx; (void)flags;
    on_log("video: format 0x%x %dx%d@%d\n", format, w, h, fps);
    return 0;
}

static int on_decode_unit(PDECODE_UNIT du) {
    // Copy every buffer in list order (SPS/PPS/VPS come first on keyframes): Moonlight frees them after we return.
    size_t total = (size_t)du->fullLength;
    if (total > g_frame_cap) {
        uint8_t *bigger = realloc(g_frame, total);
        if (!bigger) return DR_NEED_IDR;
        g_frame = bigger; g_frame_cap = total;
    }
    size_t off = 0;
    for (PLENTRY e = du->bufferList; e; e = e->next) {
        if (off + (size_t)e->length > total) return DR_NEED_IDR;
        memcpy(g_frame + off, e->data, (size_t)e->length);
        off += (size_t)e->length;
    }
    if (g_cb.frame_timing) {
        uint64_t now = now_us();
        uint32_t receive = (uint32_t)(du->enqueueTimeUs - du->receiveTimeUs);
        uint32_t queue = now > du->enqueueTimeUs ? (uint32_t)(now - du->enqueueTimeUs) : 0;
        g_cb.frame_timing(g_cb.user, receive, queue, (uint32_t)du->frameHostProcessingLatency * 100u);
    }
    bool ok = g_cb.video && g_cb.video(g_cb.user, g_frame, off, du->frameType == FRAME_TYPE_IDR);
    return ok ? DR_OK : DR_NEED_IDR;
}

// ---------- audio: Opus multistream -> PCM, using what the host negotiated ----------

static int on_audio_init(int audio_config, const POPUS_MULTISTREAM_CONFIGURATION oc, void *ctx, int flags) {
    (void)audio_config; (void)ctx; (void)flags;
    int err = 0;
    g_opus = opus_multistream_decoder_create(oc->sampleRate, oc->channelCount, oc->streams,
                                             oc->coupledStreams, oc->mapping, &err);
    if (!g_opus || err != OPUS_OK) { on_log("opus decoder failed: %d\n", err); return -1; }
    g_samples_per_frame = oc->samplesPerFrame;
    g_channels = oc->channelCount;
    g_pcm = malloc(sizeof(int16_t) * (size_t)g_samples_per_frame * (size_t)g_channels);
    if (!g_pcm) return -1;
    on_log("audio: %d ch %d Hz, %d samples per packet\n", oc->channelCount, oc->sampleRate, oc->samplesPerFrame);
    if (g_cb.audio_format) g_cb.audio_format(g_cb.user, oc->channelCount, oc->sampleRate);
    return 0;
}

static void on_audio_cleanup(void) {
    if (g_opus) opus_multistream_decoder_destroy(g_opus);
    free(g_pcm);
    g_opus = NULL; g_pcm = NULL;
}

static void on_audio_sample(char *data, int len) {
    if (!g_opus || !g_pcm) return;
    // data == NULL means a lost packet: Opus fills the gap (packet loss concealment)
    int frames = opus_multistream_decode(g_opus, (const unsigned char *)data, len, g_pcm, g_samples_per_frame, 0);
    if (frames > 0 && g_cb.audio) g_cb.audio(g_cb.user, g_pcm, frames);
}

// ---------- control ----------

int ml_start(const MLConfig *c, MLCallbacks cb) {
    g_cb = cb;

    SERVER_INFORMATION si;
    LiInitializeServerInformation(&si);
    si.address = c->address;
    si.serverInfoAppVersion = c->app_version;
    si.serverInfoGfeVersion = c->gfe_version;
    si.rtspSessionUrl = (c->rtsp_url && *c->rtsp_url) ? c->rtsp_url : NULL;
    si.serverCodecModeSupport = c->codec_support;

    STREAM_CONFIGURATION sc;
    LiInitializeStreamConfiguration(&sc);
    sc.width = c->width;
    sc.height = c->height;
    sc.fps = c->fps;
    sc.bitrate = c->bitrate_kbps;
    sc.packetSize = 1392;
    sc.streamingRemotely = STREAM_CFG_AUTO;
    sc.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    sc.supportedVideoFormats = VIDEO_FORMAT_H264 | (c->hevc ? VIDEO_FORMAT_H265 : 0);
    sc.clientRefreshRateX100 = c->fps * 100;
    sc.colorSpace = COLORSPACE_REC_709;
    sc.colorRange = COLOR_RANGE_LIMITED;
    sc.encryptionFlags = ENCFLG_ALL;
    memcpy(sc.remoteInputAesKey, c->ri_key, sizeof(sc.remoteInputAesKey));
    memset(sc.remoteInputAesIv, 0, sizeof(sc.remoteInputAesIv));
    uint32_t id = (uint32_t)c->ri_key_id; // the IV starts with the key id, big endian
    sc.remoteInputAesIv[0] = (char)(id >> 24); sc.remoteInputAesIv[1] = (char)(id >> 16);
    sc.remoteInputAesIv[2] = (char)(id >> 8);  sc.remoteInputAesIv[3] = (char)id;

    CONNECTION_LISTENER_CALLBACKS cl;
    LiInitializeConnectionCallbacks(&cl);
    cl.stageStarting = on_stage_starting;
    cl.stageFailed = on_stage_failed;
    cl.connectionStarted = on_started;
    cl.connectionTerminated = on_terminated;
    cl.logMessage = on_log;
    cl.rumble = on_rumble;
    cl.connectionStatusUpdate = on_status;

    DECODER_RENDERER_CALLBACKS dr;
    LiInitializeVideoCallbacks(&dr);
    dr.setup = on_video_setup;
    dr.submitDecodeUnit = on_decode_unit;   // called on Moonlight's own decoder thread

    AUDIO_RENDERER_CALLBACKS ar;
    LiInitializeAudioCallbacks(&ar);
    ar.init = on_audio_init;
    ar.cleanup = on_audio_cleanup;
    ar.decodeAndPlaySample = on_audio_sample;

    return LiStartConnection(&si, &sc, &cl, &dr, &ar, NULL, 0, NULL, 0);
}

void ml_interrupt(void) { LiInterruptConnection(); }

void ml_stop(void) {
    LiStopConnection();
    memset(&g_cb, 0, sizeof(g_cb));
    free(g_frame); g_frame = NULL; g_frame_cap = 0;
}

void ml_send_pad(int buttons, uint8_t lt, uint8_t rt, int16_t lx, int16_t ly, int16_t rx, int16_t ry) {
    LiSendMultiControllerEvent(0, 0x1, buttons, lt, rt, lx, ly, rx, ry);
}

bool ml_rtt(uint32_t *rtt_ms, uint32_t *variance_ms) { return LiGetEstimatedRttInfo(rtt_ms, variance_ms); }

const char *ml_launch_query(void) { return LiGetLaunchUrlQueryParameters(); }
