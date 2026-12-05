# Feasibility report: native iOS PS4/PS5 Remote Play client

Working name: **remoteplay-ios** (final name must not use "Asobi", "PlayStation" or "PS5": trademarks).
Date: 2026-12-04. Benchmark: Asobi: Remote Play (Steam build 26631188, App Store v2.1).

## 1. How the benchmark was studied

Only legitimate sources were used:

- Public store pages: Steam app 4505440, App Store id6754204833 (including version history).
- File names in the local Steam install and its public `THIRD_PARTY_NOTICES.txt`.
- No disassembly or decompiling, no unpacking of assets, and no DRM or licence bypass.

Findings from the install:

- **Asobi does not use chiaki.** Its notices list SDL2, Opus, Mbed TLS, Dear ImGui, ncnn (Vulkan NN), MiDaS, spdlog, fmt, nlohmann/json and libsecp256k1. It has its own Remote Play protocol code, so none of it can be reused. We build on libchiaki instead.
- Its premium effects are GPU shaders, judging by the file names:
  - frame generation: `ffg_lk`, `ffg_median`, `ffg_composite` (optical-flow style)
  - HDR tone mapping: `ycbcr_hdr_tonemap`
  - 2D→3D side-by-side: `stereo_sbs` plus the MiDaS depth model
  - ambient light: `lightspill`
- None of this needs a matching protocol. These effects happen on the client after decoding.

## 2. libchiaki facts (checked in source, chiaki-ng @ 43728af, 2026-11-03)

| Area | In libchiaki? | Where |
|---|---|---|
| Local discovery, registration, wake | Yes | `discovery.c`, `regist.c` |
| Registration without a PIN (PSN-based) | Yes | `session.h: auto_regist` |
| Internet play via PSN hole punching | Yes, needs a PSN OAuth token, curl+WebSockets, json-c, miniupnpc | `remote/holepunch.c`, `rudp.c` |
| H.264 / HEVC stream, HDR flag | Yes, delivers raw NAL units; we decode them | `videoreceiver.c` |
| FEC and packet-loss stats | Yes | `fec.c` (jerasure), `packetstats.c`, `packet_loss_max` |
| Congestion control and bitrate setting | Yes (bitrate is set per session) | `congestioncontrol.c`, `bitrate` |
| Audio (Opus) and microphone | Yes | `opusdecoder.c`, `audiosender.c` |
| Rumble, DualSense haptics (as PCM), adaptive triggers | Yes, as events and a haptics audio sink | `session.h` |
| Gyro and touchpad input | Yes | `controller.h`, `orientation.c` |
| Crypto | OpenSSL or **Mbed TLS** (option); Mbed TLS is easier to cross-compile for iOS | `CMakeLists.txt` |
| Video decoder | FFmpeg (optional). We turn it off and use VideoToolbox | |
| More than one local player | No API found | |
| Cloud streaming (PS Plus) | No | |

Licence: **AGPL-3.0-only with an OpenSSL exception**. This matters; see section 6.

## 3. Feature comparison matrix

Legend: **libchiaki** = the protocol supports it. **Apple** = an Apple framework can do the client side. Possible = can it be done on iOS.

| # | Asobi feature (public) | What it does | iOS relevant | libchiaki | Apple framework | Extra engineering | Possible on iOS |
|---|---|---|---|---|---|---|---|
| 1 | 1080p/60 Remote Play | Stream quality | Yes | Yes | VideoToolbox | Low-latency decode and present path | Yes |
| 2 | HDR | 10-bit HEVC with EDR display | Yes | Yes (HDR flag, HEVC Main10) | VideoToolbox, AVSampleBufferDisplayLayer / Metal EDR | HDR metadata, tone mapping on SDR screens | Yes, on HDR iPhones |
| 3 | HEVC hardware decode | Lower bitrate for the same quality | Yes | Yes | VideoToolbox | None | Yes |
| 4 | Auto bitrate | Adjusts to the network | Yes | Partly (congestion control) | – | **Our own adaptive controller** (see section 5) | Yes |
| 5 | Manual bitrate up to 50 Mbps, presets | Settings | Yes | Yes | SwiftUI | Settings UI | Yes |
| 6 | Experimental FEC mode | Recovers lost packets | Yes | Yes | – | Expose a setting | Yes |
| 7 | Low-latency modes | Less client delay | Yes | – | VideoToolbox, CADisplayLink | Sync decode, present straight away, measure | Yes |
| 8 | Performance overlay (latency, fps, pacing, jitter, server) | Stats | Yes | Yes (RTT, loss, bitrate) | SwiftUI | Frame timing probes | Yes |
| 9 | Internet Remote Play / PSN sign-in | Connect from anywhere | **Critical** (Canada↔India) | Yes (hole punching) | WKWebView / ASWebAuthenticationSession | OAuth flow, token store in Keychain | Yes |
| 10 | Remote Access with a TURN relay (beta) | Works when hole punching fails | Yes | No | Network.framework | Needs **our own relay server**, or Tailscale | Possible with a server we run |
| 11 | Automatic and manual registration | Pairing | Yes | Yes | – | UI | Yes |
| 12 | Multiple accounts and profiles | Settings | Yes | – | Keychain, SwiftData | UI | Yes |
| 13 | Settings cloud sync | Across devices | Yes | – | iCloud key-value store | Needs a paid Apple developer account | Only with a paid account |
| 14 | DualShock 4 / DualSense / Edge | Physical controllers | Yes | Yes | GameController | Button and touchpad mapping | Yes |
| 15 | Controller haptics | Rumble and HD haptics | Yes | Yes (rumble + haptics PCM) | GameController + CoreHaptics | PCM→haptic pattern conversion; **not truly 1:1** on iOS | Approximate |
| 16 | Adaptive triggers 1:1 | DualSense triggers | Yes | Yes (trigger events) | `GCDualSenseAdaptiveTrigger` | Map PS5 effect modes to Apple's modes | Mostly (Apple supports fewer modes) |
| 17 | Gyro (controller) | Motion aim | Yes | Yes | `GCMotion` | Unit conversion | Yes |
| 18 | On-device gyro | Phone as gyro | Yes | Yes | CoreMotion | Calibration | Yes |
| 19 | On-device haptics | Phone vibrates | Yes | Yes | CoreHaptics | Rumble→pattern | Yes |
| 20 | Lightbar / halo | Colour from game | Yes | Yes (led events) | `GCDeviceLight` + overlay | Small | Yes |
| 21 | Virtual controller and custom layouts | Touch play | **Yes (iOS only)** | Yes | UIKit/SwiftUI multitouch | Our own editor (Apple's `GCVirtualController` layout is fixed) | Yes |
| 22 | Backbone / MFi controllers | Phone grips | Yes | – | GameController | None | Yes |
| 23 | Audio delay settings | Sync | Yes | – | AVAudioEngine | Jitter buffer size setting | Yes |
| 24 | Mix with music | Background audio | Yes | – | AVAudioSession `.mixWithOthers` | Trivial | Yes |
| 25 | Spatial audio / Tempest 3D | Headphone 3D | Yes | Stereo only | AVAudioSession spatial | System spatialisation of stereo only | Partly |
| 26 | Microphone / voice | Party chat with console | Yes | Yes | AVAudioEngine + echo cancel (voice processing) | Permissions | Yes |
| 27 | Party Chat, friends list | PSN social | Low | No | – | Private PSN APIs | **Not planned** |
| 28 | Up to 4K upscaling | Sharper image | Yes | – | MetalFX spatial | Metal render path | Yes |
| 29 | Frame generation to 120 fps | Smoother on ProMotion | Yes (ProMotion iPhones) | – | Metal / MetalFX (check on target iOS) | Interpolation **adds latency**; off by default | Probably; must benchmark |
| 30 | 16 screen filters | Looks | Yes | – | Metal shaders | Easy, original shaders | Yes |
| 31 | 2D→3D (SBS, anaglyph) | Novelty | Low on iPhone | – | CoreML depth model | Heavy GPU/battery use | Possible, low priority |
| 32 | Ambient light spill | Glow around video | Low | – | Metal | Easy | Yes |
| 33 | Zoom and pan | Crop | Yes | – | Gestures | Easy | Yes |
| 34 | Multiplayer 4 players | Couch co-op | Medium | **No API found** | – | Needs protocol research | Unknown |
| 35 | PS Plus cloud streaming | Sony cloud games | Medium | No | – | Private Sony cloud service; legal risk | **Not planned** |
| 36 | Apple TV / Mac / Vision builds | More platforms | – | – | SwiftUI | Later | Later |

## 4. What cannot match a desktop build

- Background streaming: iOS suspends apps, so a stream stops when the app leaves the screen. Audio-only keep-alive is the only option.
- DualSense HD haptics: iOS gives no raw access to the actuators. We can only approximate them with CoreHaptics.
- Sideloaded app with a free Apple ID: no iCloud and no push notifications, and the app must be re-signed every 7 days.

## 5. Where we can beat the benchmark (long-distance play)

Your real problem is Canada↔India: about 290–340 ms RTT and 5–15% packet loss at 1080p (chiaki logs, 2026-11-19). Asobi tunes for local and regional play. Our differentiators:

1. **Loss-driven adaptive bitrate.** Drop bitrate and resolution early when loss or jitter rises, and step back up slowly. Ideally switch mid-session if the protocol allows it; otherwise reconnect quickly with new settings.
2. **Adaptive jitter buffer** for audio and video, sized from measured jitter.
3. **Connection doctor.** Before a session, test RTT, loss and NAT type, then show a plain verdict and a suggested preset.
4. **Path choice.** Try PSN hole punching, then the Tailscale route, and remember whichever worked.
5. **Auto-reconnect** that keeps the session after short drops.
6. **Session log export** with per-second loss, RTT and bitrate, for tuning.

## 6. Licensing and distribution obligations

- libchiaki is **AGPL-3.0-only (with an OpenSSL exception)**. An app that links it is AGPL too:
  - The full source must be available to anyone who receives the app. A public GitHub repo covers this.
  - The App Store's extra usage restrictions are widely seen as incompatible with (A)GPL. **Plan: sideload only** (AltStore, SideStore or Impactor with a free or paid Apple ID).
  - Bundled libraries: Mbed TLS (Apache-2.0), Opus (BSD), curl (curl licence), json-c (MIT), miniupnpc (BSD), jerasure/gf-complete (BSD), nanopb (zlib). Each one needs a notices screen.
- Sony and Asobi trademarks: no "PlayStation", "PS5" or "Asobi" in the app name or icon. Describing compatibility ("works with PS5 consoles") is fine.
- Use only accounts and consoles you own. PSN tokens go in the Keychain only and are never logged.

## 7. Architecture

```
SwiftUI app (screens: Consoles, Settings, Stream, Layout editor, Stats)
  │
  ├─ StreamSession (Swift)       owns one ChiakiSession, state machine, reconnect
  │    ├─ VideoPipeline           NAL → CMSampleBuffer → VTDecompressionSession → Metal/AVSBDL
  │    ├─ AudioPipeline           PCM (from libchiaki Opus) → AVAudioEngine, mic → audiosender
  │    ├─ InputHub                GameController + virtual pad + CoreMotion → ChiakiControllerState
  │    ├─ FeedbackHub             rumble / haptics / triggers / LED → GC + CoreHaptics
  │    ├─ NetAdaptor              loss/RTT → bitrate decisions (our differentiator)
  │    └─ Stats                   per-frame timing, overlay, log export
  │
  ├─ ChiakiBridge (C shim + module map)   thin, callback-safe wrapper over libchiaki
  └─ libchiaki.xcframework (C)   built in CI: arm64 device + arm64 simulator,
                                 deps: Mbed TLS, Opus, curl(ws), json-c, miniupnpc, jerasure, nanopb
```

Build: XcodeGen `project.yml` (text, editable on Windows), then GitHub Actions on `macos-latest`:
xcframework → app → unsigned `.ipa` artifact → signed by the sideload tool on Windows.

## 8. Roadmap (each step verified before the next)

| Phase | Goal | Done when |
|---|---|---|
| 0 | Repo + CI skeleton | CI builds an empty SwiftUI app to an unsigned .ipa |
| 1 | libchiaki for iOS | CI produces `libchiaki.xcframework` (device + simulator), and a smoke test calls `chiaki_lib_init` in the simulator |
| 2 | Local session MVP | Register and stream the PS5 on the same LAN: video + audio + controller *(needs a reachable console; yours is in India, so phase 3 may come first)* |
| 3 | Internet play | PSN sign-in + hole punching to the India PS5 from Canada |
| 4 | Quality | HEVC/HDR, low-latency path, stats overlay, bitrate presets |
| 5 | Long-distance features | Adaptive bitrate, jitter buffer, connection doctor, auto-reconnect |
| 6 | Controllers | DualSense triggers, haptics, gyro, LED; virtual pad + layout editor |
| 7 | Extras | Upscaling, filters, zoom/pan, frame gen (benchmark latency), audio options |
| 8 | Polish | Onboarding, notices screen, docs, benchmarks |

Not planned: PS Plus cloud streaming, PSN party chat and friends, 2D→3D (maybe later).

## 9. Testing and benchmarks plan

- CI: build, unit tests (Swift `XCTest` for the bitrate controller, mapping tables, NAL parsing) and simulator smoke tests.
- On device (you run them; I give the steps): glass-to-glass latency with a slow-motion phone video, fps and frame pacing from the stats overlay, loss and RTT logs compared with chiaki-ng on Windows on the same day.
- Nothing is called "done" until it has run on a real iPhone against the real PS5.
