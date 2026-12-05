// Small C layer between Swift and libchiaki.
// Swift only sees these plain types; libchiaki's big structs and unions stay in rp_session.c.
#ifndef RP_SESSION_H
#define RP_SESSION_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define RP_ACCOUNT_ID_SIZE 8
#define RP_DUID_HEX_SIZE 65 // 32 bytes as hex + NUL

typedef struct RPSession RPSession;

typedef enum {
    RP_EVENT_HOLEPUNCH,    // flag: true when the data connection hole punch finished
    RP_EVENT_CONNECTED,
    RP_EVENT_QUIT,         // code: quit reason, text: reason text
    RP_EVENT_RUMBLE,       // a: left (low freq), b: right (high freq)
    RP_EVENT_LED,          // a, b, c: red, green, blue
    RP_EVENT_TRIGGERS,     // trigger_* fields
    RP_EVENT_FEC_FAILURE,  // flag: a keyframe was requested
    RP_EVENT_LOGIN_PIN,    // the console profile has a passcode; flag: the last PIN was wrong
} RPEventType;

typedef struct {
    RPEventType type;
    int code;
    bool flag;
    const char *text;
    uint8_t a, b, c;
    uint8_t trigger_type_left, trigger_type_right;
    uint8_t trigger_left[10], trigger_right[10];
} RPEvent;

typedef struct {
    void *user;
    void (*log)(void *user, int level, const char *msg);
    void (*event)(void *user, const RPEvent *event);
    // Encoded video (Annex B H.264/HEVC). Return false if it could not be decoded: a keyframe is then requested.
    bool (*video)(void *user, const uint8_t *buf, size_t size, int32_t frames_lost, bool recovered);
    void (*audio_format)(void *user, uint32_t channels, uint32_t rate);
    void (*audio)(void *user, const int16_t *pcm, size_t frames);
} RPCallbacks;

typedef enum { RP_CODEC_H264 = 0, RP_CODEC_H265 = 1, RP_CODEC_H265_HDR = 2 } RPCodec;

typedef struct {
    bool ps5;
    const char *psn_token;                     // PSN OAuth access token
    uint8_t account_id[RP_ACCOUNT_ID_SIZE];    // PSN account id, little endian
    const char *duid_hex;                      // console id from rp_list_consoles
    uint32_t width, height, fps, bitrate_kbps;
    RPCodec codec;
    double packet_loss_max;                    // 0..1, when libchiaki starts dropping quality
    bool log_debug;
} RPConfig;

// The controller as the console sees it. Buttons use libchiaki's bit values (see RPButton).
typedef struct {
    uint32_t buttons;
    uint8_t l2, r2;
    int16_t left_x, left_y, right_x, right_y;
    float gyro_x, gyro_y, gyro_z;
    float accel_x, accel_y, accel_z;
    float orient_x, orient_y, orient_z, orient_w;
} RPPad;

typedef enum {
    RP_BTN_CROSS = 1 << 0, RP_BTN_CIRCLE = 1 << 1, RP_BTN_SQUARE = 1 << 2, RP_BTN_TRIANGLE = 1 << 3,
    RP_BTN_LEFT = 1 << 4, RP_BTN_RIGHT = 1 << 5, RP_BTN_UP = 1 << 6, RP_BTN_DOWN = 1 << 7,
    RP_BTN_L1 = 1 << 8, RP_BTN_R1 = 1 << 9, RP_BTN_L3 = 1 << 10, RP_BTN_R3 = 1 << 11,
    RP_BTN_OPTIONS = 1 << 12, RP_BTN_SHARE = 1 << 13, RP_BTN_TOUCHPAD = 1 << 14, RP_BTN_PS = 1 << 15,
} RPButton;

typedef struct {
    double rtt_ms;
    double measured_mbps;
    double packet_loss;   // 0..1
} RPStats;

typedef struct {
    char name[32];
    char duid_hex[RP_DUID_HEX_SIZE];
    bool ps5;
    bool remoteplay_enabled;
} RPConsole;

// --- Session lifetime: create -> connect (PSN hole punch, blocking) -> start -> ... -> stop -> destroy
RPSession *rp_session_create(const RPConfig *config, RPCallbacks callbacks, int *error_out);
int rp_session_connect(RPSession *s);   // blocking, run off the main thread
int rp_session_start(RPSession *s);
void rp_session_cancel_connect(RPSession *s);
void rp_session_set_pad(RPSession *s, const RPPad *pad);
void rp_session_touch(RPSession *s, int finger, bool down, uint16_t x, uint16_t y); // finger 0/1, PS5 pad 1920x1079
void rp_session_request_idr(RPSession *s);
// Answers RP_EVENT_LOGIN_PIN. pin: the console profile's digits as text.
void rp_session_set_login_pin(RPSession *s, const char *pin);
void rp_session_set_mic_muted(RPSession *s, bool muted);
RPStats rp_session_stats(RPSession *s);
void rp_session_stop(RPSession *s);
void rp_session_destroy(RPSession *s);  // joins the session thread, then frees

// --- PSN helpers
int rp_list_consoles(const char *psn_token, bool ps5, RPConsole *out, int max, int *count);
int rp_generate_client_duid(char *out, size_t out_size); // for the PSN login URL
const char *rp_error_string(int code);
int rp_lib_init(void);

#endif
