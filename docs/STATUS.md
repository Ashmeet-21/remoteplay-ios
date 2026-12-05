# Feature status

Stages: **—** not started · **code** written, not yet built · **built** compiles in CI · **CI-tested** unit/simulator tests pass · **device** works on the iPad against the real PS5.
Only "device" counts as done. Numbers match the matrix in FEASIBILITY.md section 3.

Last updated: 2026-12-04 (PS Cloud + Steam prototype built, run 47471530431; nothing tested on the iPad yet)

| # | Feature | Stage | Notes |
|---|---|---|---|
| 1 | 1080p/60 Remote Play | built | settings + session config; needs device test |
| 2 | HDR | — | iPad A16 screen is SDR: low priority |
| 3 | HEVC hardware decode | built | AVSampleBufferDisplayLayer (VideoToolbox) |
| 4 | Auto bitrate | built (libchiaki only) | libchiaki congestion control + packet_loss_max; own adaptive controller = phase 5 |
| 5 | Manual bitrate + presets | built | 2–50 Mbps slider, 3 presets |
| 6 | FEC mode | built (default on) | libchiaki FEC + keyframe on FEC failure |
| 7 | Low-latency mode | built | display-immediately path; latency not measured yet |
| 8 | Performance overlay | built | fps, Mbps, RTT, loss, lost frames, audio buffer; triple tap toggles |
| 9 | Internet play / PSN sign-in | built | WKWebView login, token refresh, console list, hole punch |
| 10 | Relay when hole punch fails | — | needs own server or Tailscale |
| 11 | Registration | built | automatic over PSN on every connect (libchiaki), no PIN |
| 12 | Accounts / profiles | — | single PSN account for now |
| 13 | Settings cloud sync | — | needs paid Apple account |
| 14 | DualSense / DS4 / Xbox / MFi buttons + sticks | built | GameController, valueChangedHandler |
| 15 | Controller haptics | — | phase 6 |
| 16 | Adaptive triggers | — | phase 6 (events already passed through the C layer) |
| 17 | Controller gyro | — | phase 6 |
| 18 | On-device gyro | — | phase 6 |
| 19 | On-device haptics | — | phase 6 |
| 20 | Lightbar | — | phase 6 (LED events passed through) |
| 21 | Virtual controller + layout editor | — | phase 6 |
| 22 | Backbone / MFi grips | built | same GameController path as #14 |
| 23 | Audio delay setting | built (fixed) | jitter buffer 60 ms target / 160 ms cap; setting = later |
| 24 | Mix with music | built | AVAudioSession .mixWithOthers |
| 25 | Spatial audio | — | |
| 26 | Microphone | — | C hook ready (mute toggle); capture = later |
| 27 | Party chat / friends | — | private PSN APIs: investigate later |
| 28 | Upscaling | — | Metal path, phase 7 |
| 29 | Frame generation | — | iPad is 60 Hz: little value |
| 30 | Screen filters | — | phase 7 |
| 31 | 2D→3D | — | phase 7+ |
| 32 | Ambient light spill | — | phase 7 |
| 33 | Zoom and pan | — | phase 7 |
| 34 | 4-player multiplayer | — | no libchiaki API found |
| 35 | PS Plus cloud streaming | built | see "PS Cloud" below; needs PS Plus Premium |
| 36 | Apple TV / Mac builds | — | later |

## Infrastructure
| Item | Stage |
|---|---|
| libchiaki iOS xcframework (OpenSSL, Opus, libevent, curl, json-c, miniupnpc) | CI-tested (links + lib init/crypto/base64 tests in simulator) |
| CI: simulator tests + IPA with install checks | working (run 47460715716: 21 tests pass, 9/9 install checks) |
| Log file export (Apple Devices app on Windows) | built |
| Log redaction of PSN tokens / keys | CI-tested |
| Auto-reconnect after a drop (3 tries: 2/5/10 s) | policy CI-tested; real drop untested |
| Sign-out when PSN rejects the refresh token | built (status mapping CI-tested) |

## Settings modelled on Asobi's (run 47464925723: 29 tests pass, 9/9 install checks; none tried on the iPad yet)

| Setting | Stage |
|---|---|
| Presets: Best for Long Distance (default), Basic/Normal/High/Ultra, Advanced | CI-tested (values) |
| Advanced video: 360p–1080p, Auto/Manual bitrate, slider 2–50 Mbps | CI-tested (bitrate math) |
| Latency modes: Competition / Ultra Low / Low / Normal | CI-tested (ordering) |
| Audio buffer 50–1600 ms | built |
| View mode Normal / Zoom / Stretch | built |
| Rumble (strength Off/Low/Medium/High) + light bar | built (mix CI-tested) |
| Button chords (L3/R3 + Options/Share) | CI-tested (chord logic) |
| Login PIN (Keychain, masked in logs) | built |
| Settings survive app updates (missing fields = defaults) | CI-tested |
| Not yet: upscale 2K/4K, screen filters, 3D, light spill | needs a Metal video path (after first stream) |
| Won't do: HDR, frame generation (iPad is 60 Hz SDR) | — |

## PS Cloud (PS Plus Premium), from chiaki-ngc (run 47469322853: 31 tests pass, 9/9 install checks)

| Item | Stage |
|---|---|
| Sign-in reads the NPSSO cookie (or paste it); Keychain, masked in logs | Built |
| Game catalog: grid, search, All / Owned / PS Plus filter | Built (JSON decode CI-tested) |
| Start a cloud session (Sony allocates a server) + stream | Built |
| Tested on iPad | Not started (the account needs PS Plus Premium) |

## Steam Cloud (Moonlight protocol to Sunshine on your own PC)

Stages: **Not started · In progress · Implemented** (code written) **· Built** (CI green) **· Tested on iPad** (only the user marks this).
First milestone: pair, launch Steam Big Picture, 1080p60, audio and controller working, on the home network.
Run 47471530431: 40 tests pass, 9/9 install checks. Setup: `docs/SUNSHINE_SETUP.md`. Licences: `THIRD_PARTY.md`.

| Item | Stage | Notes |
|---|---|---|
| moonlight-common-c as its own xcframework (no second OpenSSL/Opus) | Built | `scripts/build-moonlight.sh`, own CI cache |
| Pairing: SHA256(salt‖PIN)[0:16], AES-128-ECB, RSA signatures, PIN check | Built | key + AES/SHA vectors unit-tested |
| HTTPS with pinned host cert + client cert from Keychain | Built | |
| Server info, app list, launch / resume, quit | Built | |
| Video: buffers copied in order (SPS/PPS/VPS first) into one Annex B frame | Built | keyframe requested on failure |
| Audio: Opus multistream with negotiated rate / mapping / samplesPerFrame | Built | |
| Controller: buttons, sticks, triggers, rumble; PS button = Steam button | Built | mapping unit-tested |
| Stats: fps, Mbps, RTT, dropped frames, host / network / queue / submit times | Built | hardware decode time not visible via the display layer |
| Steam tab UI: add PC, pair, apps, play, disconnect / quit app | Built | |
| Tested on iPad | Not started | |
| Play away from home (Tailscale, no open ports) | Not started | |
| Steam library integration (game list from Steam) | Not started | not claimed until built and tested |
