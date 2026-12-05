# Feature status

Stages: **—** not started · **code** written, not yet built · **built** compiles in CI · **CI-tested** unit/simulator tests pass · **device** works on the iPad against the real PS5.
Only "device" counts as done. Numbers match the matrix in FEASIBILITY.md section 3.

Last updated: 2026-12-05

| # | Feature | Stage | Notes |
|---|---|---|---|
| 1 | 1080p/60 Remote Play | code | settings + session config; needs device test |
| 2 | HDR | — | iPad A16 screen is SDR: low priority |
| 3 | HEVC hardware decode | code | AVSampleBufferDisplayLayer (VideoToolbox) |
| 4 | Auto bitrate | code (libchiaki only) | libchiaki congestion control + packet_loss_max; own adaptive controller = phase 5 |
| 5 | Manual bitrate + presets | code | 2–50 Mbps slider, 3 presets |
| 6 | FEC mode | code (default on) | libchiaki FEC + keyframe on FEC failure |
| 7 | Low-latency mode | code | display-immediately path; latency not measured yet |
| 8 | Performance overlay | code | fps, Mbps, RTT, loss, lost frames, audio buffer; triple tap toggles |
| 9 | Internet play / PSN sign-in | code | WKWebView login, token refresh, console list, hole punch |
| 10 | Relay when hole punch fails | — | needs own server or Tailscale |
| 11 | Registration | code | automatic over PSN on every connect (libchiaki), no PIN |
| 12 | Accounts / profiles | — | single PSN account for now |
| 13 | Settings cloud sync | — | needs paid Apple account |
| 14 | DualSense / DS4 / Xbox / MFi buttons + sticks | code | GameController, valueChangedHandler |
| 15 | Controller haptics | — | phase 6 |
| 16 | Adaptive triggers | — | phase 6 (events already passed through the C layer) |
| 17 | Controller gyro | — | phase 6 |
| 18 | On-device gyro | — | phase 6 |
| 19 | On-device haptics | — | phase 6 |
| 20 | Lightbar | — | phase 6 (LED events passed through) |
| 21 | Virtual controller + layout editor | — | phase 6 |
| 22 | Backbone / MFi grips | code | same GameController path as #14 |
| 23 | Audio delay setting | code (fixed) | jitter buffer 60 ms target / 160 ms cap; setting = later |
| 24 | Mix with music | code | AVAudioSession .mixWithOthers |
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
| 35 | PS Plus cloud streaming | — | investigate later |
| 36 | Apple TV / Mac builds | — | later |

## Infrastructure
| Item | Stage |
|---|---|
| libchiaki iOS xcframework (OpenSSL, Opus, libevent, curl, json-c, miniupnpc) | built (CI run 47458699616, device + simulator) |
| CI: simulator tests + IPA with install checks | code |
| Log file export (Apple Devices app on Windows) | code |
| Log redaction of PSN tokens / keys | code (unit tests written) |
| Auto-reconnect after a drop (3 tries: 2/5/10 s) | code (policy unit tests written) |
| Sign-out when PSN rejects the refresh token | code |
