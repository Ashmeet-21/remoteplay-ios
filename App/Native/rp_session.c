#include "rp_session.h"

#include <chiaki/common.h>
#include <chiaki/log.h>
#include <chiaki/session.h>
#include <chiaki/opusdecoder.h>
#include <chiaki/controller.h>
#include <chiaki/remote/holepunch.h>
#include <chiaki/cloudcatalog.h>
#include <chiaki/cloudsession.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>

struct RPSession {
    RPCallbacks cb;
    bool ps5;
    uint8_t duid[32];
    ChiakiLog log;
    ChiakiSession session;
    ChiakiOpusDecoder opus;
    ChiakiHolepunchSession holepunch;
    bool session_inited;
    bool started;
    pthread_mutex_t pad_lock;
    ChiakiControllerState pad;      // last pad state from Swift
    ChiakiControllerState touch;    // touchpad fingers
    int8_t touch_ids[2];
    bool cloud;
    char *cloud_host, *cloud_launch_spec, *cloud_handshake_key, *cloud_session_id; // must outlive the session
};

static void free_cloud_strings(RPSession *s) {
    free(s->cloud_host); free(s->cloud_launch_spec); free(s->cloud_handshake_key); free(s->cloud_session_id);
}

// ---------- libchiaki -> Swift callbacks ----------

static void on_log(ChiakiLogLevel level, const char *msg, void *user) {
    RPSession *s = user;
    if (s->cb.log) s->cb.log(s->cb.user, (int)level, msg);
}

static void on_event(ChiakiEvent *e, void *user) {
    RPSession *s = user;
    if (!s->cb.event) return;
    RPEvent ev = {0};
    switch (e->type) {
    case CHIAKI_EVENT_CONNECTED: ev.type = RP_EVENT_CONNECTED; break;
    case CHIAKI_EVENT_HOLEPUNCH: ev.type = RP_EVENT_HOLEPUNCH; ev.flag = e->data_holepunch.finished; break;
    case CHIAKI_EVENT_QUIT:
        ev.type = RP_EVENT_QUIT;
        ev.code = (int)e->quit.reason;
        ev.text = e->quit.reason_str ? e->quit.reason_str : chiaki_quit_reason_string(e->quit.reason);
        break;
    case CHIAKI_EVENT_RUMBLE: ev.type = RP_EVENT_RUMBLE; ev.a = e->rumble.left; ev.b = e->rumble.right; break;
    case CHIAKI_EVENT_LED_COLOR:
        ev.type = RP_EVENT_LED; ev.a = e->led_state[0]; ev.b = e->led_state[1]; ev.c = e->led_state[2];
        break;
    case CHIAKI_EVENT_TRIGGER_EFFECTS:
        ev.type = RP_EVENT_TRIGGERS;
        ev.trigger_type_left = e->trigger_effects.type_left;
        ev.trigger_type_right = e->trigger_effects.type_right;
        memcpy(ev.trigger_left, e->trigger_effects.left, sizeof(ev.trigger_left));
        memcpy(ev.trigger_right, e->trigger_effects.right, sizeof(ev.trigger_right));
        break;
    case CHIAKI_EVENT_VIDEO_FEC_FAILURE:
        ev.type = RP_EVENT_FEC_FAILURE; ev.flag = e->video_fec_failure.idr_request_sent;
        break;
    case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
        ev.type = RP_EVENT_LOGIN_PIN; ev.flag = e->login_pin_request.pin_incorrect;
        break;
    case CHIAKI_EVENT_KEYBOARD_OPEN: ev.type = RP_EVENT_KEYBOARD_OPEN; ev.text = e->keyboard.text_str; break;
    case CHIAKI_EVENT_KEYBOARD_TEXT_CHANGE: ev.type = RP_EVENT_KEYBOARD_TEXT; ev.text = e->keyboard.text_str; break;
    case CHIAKI_EVENT_KEYBOARD_REMOTE_CLOSE: ev.type = RP_EVENT_KEYBOARD_CLOSE; break;
    default: return; // nickname, player index...
    }
    s->cb.event(s->cb.user, &ev);
}

static bool on_video(uint8_t *buf, size_t size, int32_t frames_lost, bool recovered, void *user) {
    RPSession *s = user;
    return s->cb.video ? s->cb.video(s->cb.user, buf, size, frames_lost, recovered) : true;
}

static void on_audio_settings(uint32_t channels, uint32_t rate, void *user) {
    RPSession *s = user;
    if (s->cb.audio_format) s->cb.audio_format(s->cb.user, channels, rate);
}

static void on_audio_frame(int16_t *buf, size_t samples, void *user) {
    RPSession *s = user;
    if (s->cb.audio) s->cb.audio(s->cb.user, buf, samples);
}

// ---------- helpers ----------

static bool hex_to_bytes(const char *hex, uint8_t *out, size_t out_size) {
    if (!hex || strlen(hex) != out_size * 2) return false;
    for (size_t i = 0; i < out_size; i++) {
        unsigned int v;
        char pair[3] = { hex[i * 2], hex[i * 2 + 1], 0 };
        char *end;
        v = (unsigned int)strtoul(pair, &end, 16);
        if (*end) return false;
        out[i] = (uint8_t)v;
    }
    return true;
}

static void bytes_to_hex(const uint8_t *in, size_t n, char *out) {
    static const char d[] = "0123456789abcdef";
    for (size_t i = 0; i < n; i++) { out[i * 2] = d[in[i] >> 4]; out[i * 2 + 1] = d[in[i] & 15]; }
    out[n * 2] = 0;
}

// ---------- public API ----------

int rp_lib_init(void) { return (int)chiaki_lib_init(); }

const char *rp_error_string(int code) { return chiaki_error_string((ChiakiErrorCode)code); }

RPSession *rp_session_create(const RPConfig *c, RPCallbacks cb, int *error_out) {
    *error_out = CHIAKI_ERR_INVALID_DATA;
    RPSession *s = calloc(1, sizeof(RPSession));
    if (!s) { *error_out = CHIAKI_ERR_MEMORY; return NULL; }
    s->cb = cb;
    s->ps5 = c->ps5;
    pthread_mutex_init(&s->pad_lock, NULL);
    chiaki_controller_state_set_idle(&s->pad);
    chiaki_controller_state_set_idle(&s->touch);
    s->touch_ids[0] = s->touch_ids[1] = -1;

    uint32_t mask = CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE;
    if (!c->log_debug) mask &= ~CHIAKI_LOG_DEBUG;
    chiaki_log_init(&s->log, mask, on_log, s);

    s->cloud = c->cloud != NULL;
    if (!s->cloud) {
        if (!hex_to_bytes(c->duid_hex, s->duid, sizeof(s->duid))) {
            CHIAKI_LOGE(&s->log, "console id is not 64 hex characters");
            goto fail;
        }
        s->holepunch = chiaki_holepunch_session_init(c->psn_token, &s->log);
        if (!s->holepunch) { *error_out = CHIAKI_ERR_MEMORY; goto fail; }
    }

    ChiakiConnectInfo info;
    memset(&info, 0, sizeof(info));
    info.ps5 = c->ps5;
    info.host = NULL; // chosen by the hole punch
    info.video_profile.width = c->width;
    info.video_profile.height = c->height;
    info.video_profile.max_fps = c->fps;
    info.video_profile.bitrate = c->bitrate_kbps;
    info.video_profile.codec = c->ps5 ? (ChiakiCodec)c->codec : CHIAKI_CODEC_H264; // PS4: H.264 only
    info.video_profile_auto_downgrade = true;
    info.enable_dualsense = true;
    info.enable_keyboard = true; // console text boxes come to the iPad keyboard
    info.enable_idr_on_fec_failure = true;
    info.packet_loss_max = c->packet_loss_max;
    info.holepunch_session = s->holepunch;
    memcpy(info.psn_account_id, c->account_id, RP_ACCOUNT_ID_SIZE);
    if (s->cloud) {
        // Sony's cloud server instead of our console: no hole punch, the server's own keys
        const RPCloudServer *cs = c->cloud;
        s->cloud_host = strdup(cs->server_ip);
        s->cloud_launch_spec = strdup(cs->launch_spec ? cs->launch_spec : "");
        s->cloud_handshake_key = strdup(cs->handshake_key ? cs->handshake_key : "");
        s->cloud_session_id = strdup(cs->session_id ? cs->session_id : "");
        info.ps5 = cs->pscloud;
        info.host = s->cloud_host;
        info.video_profile.codec = cs->pscloud ? (ChiakiCodec)c->codec : CHIAKI_CODEC_H264;
        info.service_type = cs->pscloud ? CHIAKI_SERVICE_TYPE_PSCLOUD : CHIAKI_SERVICE_TYPE_PSNOW;
        info.cloud_launch_spec = s->cloud_launch_spec;
        info.cloud_handshake_key = s->cloud_handshake_key;
        info.cloud_session_id = s->cloud_session_id;
        info.cloud_port = (uint16_t)cs->port;
        info.cloud_psn_wrapper_type = cs->wrapper_type;
        info.cloud_mtu_in = cs->mtu_in;
        info.cloud_mtu_out = cs->mtu_out;
        info.cloud_rtt_us = cs->rtt_us;
    }

    ChiakiErrorCode err = chiaki_session_init(&s->session, &info, &s->log);
    if (err != CHIAKI_ERR_SUCCESS) {
        // chiaki_session_init already freed the hole punch session on its error path: don't free it twice
        s->holepunch = NULL;
        *error_out = err;
        goto fail;
    }
    s->session_inited = true;

    chiaki_opus_decoder_init(&s->opus, &s->log);
    chiaki_opus_decoder_set_cb(&s->opus, on_audio_settings, on_audio_frame, s);
    ChiakiAudioSink sink;
    chiaki_opus_decoder_get_sink(&s->opus, &sink);
    chiaki_session_set_audio_sink(&s->session, &sink);
    chiaki_session_set_video_sample_cb(&s->session, on_video, s);
    chiaki_session_set_event_cb(&s->session, on_event, s);

    *error_out = CHIAKI_ERR_SUCCESS;
    return s;
fail:
    pthread_mutex_destroy(&s->pad_lock);
    free_cloud_strings(s);
    free(s);
    return NULL;
}

// The same steps as chiaki-ng's desktop app (StreamSession::ConnectPsnConnection).
int rp_session_connect(RPSession *s) {
    if (s->cloud) return CHIAKI_ERR_SUCCESS; // the cloud server is reachable directly
    ChiakiHolepunchSession hp = s->holepunch;
    ChiakiErrorCode err = chiaki_holepunch_upnp_discover(hp);
    if (err != CHIAKI_ERR_SUCCESS) { CHIAKI_LOGE(&s->log, "UPnP discover failed"); return err; }
    if ((err = chiaki_holepunch_session_create(hp)) != CHIAKI_ERR_SUCCESS) { CHIAKI_LOGE(&s->log, "PSN session create failed"); return err; }
    if ((err = holepunch_session_create_offer(hp)) != CHIAKI_ERR_SUCCESS) { CHIAKI_LOGE(&s->log, "control offer failed"); return err; }
    ChiakiHolepunchConsoleType type = s->ps5 ? CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5 : CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS4;
    if ((err = chiaki_holepunch_session_start(hp, s->duid, type)) != CHIAKI_ERR_SUCCESS) { CHIAKI_LOGE(&s->log, "PSN session start failed"); return err; }
    if ((err = chiaki_holepunch_session_punch_hole(hp, CHIAKI_HOLEPUNCH_PORT_TYPE_CTRL)) != CHIAKI_ERR_SUCCESS) {
        CHIAKI_LOGE(&s->log, "control hole punch failed");
        return err;
    }
    CHIAKI_LOGI(&s->log, "control connection ready");
    return CHIAKI_ERR_SUCCESS;
}

int rp_session_start(RPSession *s) {
    ChiakiErrorCode err = chiaki_session_start(&s->session);
    if (err == CHIAKI_ERR_SUCCESS) s->started = true;
    return err;
}

void rp_session_cancel_connect(RPSession *s) {
    if (s->holepunch) chiaki_holepunch_main_thread_cancel(s->holepunch, true);
}

static void send_pad_locked(RPSession *s) {
    ChiakiControllerState merged;
    chiaki_controller_state_or(&merged, &s->pad, &s->touch);
    chiaki_session_set_controller_state(&s->session, &merged);
}

void rp_session_set_pad(RPSession *s, const RPPad *p) {
    if (!s->started) return;
    pthread_mutex_lock(&s->pad_lock);
    s->pad.buttons = p->buttons;
    s->pad.l2_state = p->l2; s->pad.r2_state = p->r2;
    s->pad.left_x = p->left_x; s->pad.left_y = p->left_y;
    s->pad.right_x = p->right_x; s->pad.right_y = p->right_y;
    s->pad.gyro_x = p->gyro_x; s->pad.gyro_y = p->gyro_y; s->pad.gyro_z = p->gyro_z;
    s->pad.accel_x = p->accel_x; s->pad.accel_y = p->accel_y; s->pad.accel_z = p->accel_z;
    s->pad.orient_x = p->orient_x; s->pad.orient_y = p->orient_y;
    s->pad.orient_z = p->orient_z; s->pad.orient_w = p->orient_w;
    send_pad_locked(s);
    pthread_mutex_unlock(&s->pad_lock);
}

void rp_session_touch(RPSession *s, int finger, bool down, uint16_t x, uint16_t y) {
    if (!s->started || finger < 0 || finger > 1) return;
    pthread_mutex_lock(&s->pad_lock);
    int8_t *id = &s->touch_ids[finger];
    if (down) {
        if (*id < 0) *id = chiaki_controller_state_start_touch(&s->touch, x, y);
        else chiaki_controller_state_set_touch_pos(&s->touch, (uint8_t)*id, x, y);
    } else if (*id >= 0) {
        chiaki_controller_state_stop_touch(&s->touch, (uint8_t)*id);
        *id = -1;
    }
    send_pad_locked(s);
    pthread_mutex_unlock(&s->pad_lock);
}

void rp_session_request_idr(RPSession *s) {
    if (s->started) chiaki_session_request_idr(&s->session);
}

void rp_session_set_login_pin(RPSession *s, const char *pin) {
    if (pin) chiaki_session_set_login_pin(&s->session, (const uint8_t *)pin, strlen(pin));
}

void rp_session_set_mic_muted(RPSession *s, bool muted) {
    if (s->started) chiaki_session_toggle_microphone(&s->session, muted);
}

void rp_session_keyboard_set_text(RPSession *s, const char *text) {
    if (s->started && text) chiaki_session_keyboard_set_text(&s->session, text);
}

void rp_session_keyboard_done(RPSession *s, bool accept) {
    if (!s->started) return;
    if (accept) chiaki_session_keyboard_accept(&s->session);
    else chiaki_session_keyboard_reject(&s->session);
}

void rp_session_goto_bed(RPSession *s) {
    if (s->started) chiaki_session_goto_bed(&s->session);
}

RPStats rp_session_stats(RPSession *s) {
    RPStats st = {0};
    if (!s->started) return st;
    st.rtt_ms = (double)s->session.rtt_us / 1000.0;
    st.measured_mbps = s->session.stream_connection.measured_bitrate;
    st.packet_loss = s->session.stream_connection.congestion_control.packet_loss;
    return st;
}

void rp_session_stop(RPSession *s) {
    if (s->started) chiaki_session_stop(&s->session);
}

void rp_session_destroy(RPSession *s) {
    if (!s) return;
    if (s->started) {
        chiaki_session_stop(&s->session);
        chiaki_session_join(&s->session);
    }
    if (s->session_inited) {
        chiaki_session_fini(&s->session); // also frees the hole punch session
        chiaki_opus_decoder_fini(&s->opus);
    }
    pthread_mutex_destroy(&s->pad_lock);
    free_cloud_strings(s);
    free(s);
}

// ---------- PS Cloud ----------

static void on_cloud_log(ChiakiLogLevel level, const char *msg, void *user) {
    RPLogFn fn = (RPLogFn)user;
    if (fn) fn((int)level, msg);
}

int rp_cloud_catalog(const char *npsso, const char *locale, const char *cache_dir, bool refresh,
                     RPLogFn logfn, char **json_out, char **error_out) {
    *json_out = NULL; *error_out = NULL;
    ChiakiLog log;
    chiaki_log_init(&log, CHIAKI_LOG_INFO | CHIAKI_LOG_WARNING | CHIAKI_LOG_ERROR, on_cloud_log, (void *)logfn);
    ChiakiCloudCatalogConfig cfg = { .npsso = npsso, .locale = locale, .cache_dir = cache_dir, .force_refresh = refresh };
    ChiakiCloudCatalogResult res;
    memset(&res, 0, sizeof(res));
    ChiakiErrorCode err = chiaki_cloudcatalog_fetch_unified(&cfg, &res, &log);
    if (res.json) *json_out = strdup(res.json);
    if (res.error_message) *error_out = strdup(res.error_message);
    chiaki_cloudcatalog_result_fini(&res);
    return err;
}

static bool cloud_cancelled(void *user) {
    const volatile bool *flag = user;
    return flag && *flag;
}

int rp_cloud_provision(const RPCloudRequest *r, RPLogFn logfn, RPCloudServer *out, char **error_out) {
    memset(out, 0, sizeof(*out));
    *error_out = NULL;
    ChiakiLog log;
    chiaki_log_init(&log, CHIAKI_LOG_INFO | CHIAKI_LOG_WARNING | CHIAKI_LOG_ERROR, on_cloud_log, (void *)logfn);
    ChiakiCloudProvisionConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.service_type = r->service_type;
    cfg.game_identifier = r->identifier;
    cfg.game_name = r->name;
    cfg.concept_id = r->concept_id;
    cfg.npsso = r->npsso;
    cfg.store_country = r->store_country;
    cfg.store_lang = r->store_lang;
    cfg.game_language = r->game_language;
    cfg.owned_entitlement_id = r->owned_entitlement_id;
    cfg.owned_platform = r->owned_platform;
    cfg.plus_catalog = r->plus_catalog;
    cfg.catalog_is_foreign = r->catalog_is_foreign;
    cfg.forced_datacenter = "Auto";
    cfg.prior_datacenters_json = "[]";
    cfg.resolution = r->resolution;
    cfg.bitrate_kbps = r->bitrate_kbps;
    cfg.is_cancelled = cloud_cancelled;
    cfg.user = (void *)r->cancel;

    ChiakiCloudProvisionResult res;
    memset(&res, 0, sizeof(res));
    ChiakiErrorCode err = chiaki_cloud_provision_session(&cfg, &res, &log);
    if (err == CHIAKI_ERR_SUCCESS) {
        out->pscloud = r->service_type && strcmp(r->service_type, "pscloud") == 0;
        snprintf(out->server_ip, sizeof(out->server_ip), "%s", res.server_ip);
        out->port = res.server_port;
        out->handshake_key = res.handshake_key ? strdup(res.handshake_key) : NULL;
        out->launch_spec = res.launch_spec ? strdup(res.launch_spec) : NULL;
        out->session_id = res.session_id ? strdup(res.session_id) : NULL;
        out->wrapper_type = res.psn_wrapper_type;
        out->mtu_in = res.mtu_in; out->mtu_out = res.mtu_out;
        out->rtt_us = res.rtt_us;
    }
    if (res.error_message) *error_out = strdup(res.error_message);
    chiaki_cloud_provision_result_fini(&res);
    return err;
}

void rp_cloud_server_free(RPCloudServer *s) {
    if (!s) return;
    free(s->handshake_key); free(s->launch_spec); free(s->session_id);
    s->handshake_key = s->launch_spec = s->session_id = NULL;
}

int rp_list_consoles(const char *psn_token, bool ps5, RPConsole *out, int max, int *count) {
    *count = 0;
    ChiakiLog log;
    chiaki_log_init(&log, CHIAKI_LOG_ERROR | CHIAKI_LOG_WARNING | CHIAKI_LOG_INFO, chiaki_log_cb_print, NULL);
    ChiakiHolepunchDeviceInfo *devices = NULL;
    size_t n = 0;
    ChiakiErrorCode err = chiaki_holepunch_list_devices(psn_token,
        ps5 ? CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5 : CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS4, &devices, &n, &log);
    if (err != CHIAKI_ERR_SUCCESS) return err;
    for (size_t i = 0; i < n && *count < max; i++) {
        RPConsole *c = &out[*count];
        memset(c, 0, sizeof(*c));
        memcpy(c->name, devices[i].device_name, sizeof(c->name) - 1);
        bytes_to_hex(devices[i].device_uid, sizeof(devices[i].device_uid), c->duid_hex);
        c->ps5 = devices[i].type == CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5;
        c->remoteplay_enabled = devices[i].remoteplay_enabled;
        (*count)++;
    }
    chiaki_holepunch_free_device_list(&devices);
    return CHIAKI_ERR_SUCCESS;
}

int rp_generate_client_duid(char *out, size_t out_size) {
    size_t size = out_size;
    return chiaki_holepunch_generate_client_device_uid(out, &size);
}
