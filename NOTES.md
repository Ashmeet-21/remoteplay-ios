# NOTES

## Status (2026-12-05)
- 2026-12-04: run 47464925723 (Asobi-style settings, Best for Long Distance default, rumble/light bar, chords, login PIN) INSTALLED on the iPad via Impactor (100% Finished). Not yet opened/tested. Previous IPA kept as Downloads\RemotePlay\RemotePlay-first.ipa.
- Asobi (Windows) set by me for long distance: Advanced 1080p Manual 20 Mbps (slider steps of 10), HDR off, Haptics on, audio 100 ms, perf overlay on, Lock Wi-Fi on.
- Feature-by-feature truth: docs/STATUS.md. Install guide: docs/INSTALL.md.
- Nothing tested on the iPad yet. First milestone: PSN sign-in -> console list -> video from the India PS5.

## Decisions
- Target: user's iPad (A16, iPadOS 27.2, 60 Hz SDR). Min iOS 17. HDR / 120 fps frame gen = low priority.
- Repo PUBLIC (user chose 2026-12-04 for free Mac minutes; push freely to this repo only). Commits use the noreply email (set in repo config).
- libchiaki pinned at chiaki-ng 43728af + patches/ (0001 deployment target, 0002 pkg-config before libevent).
- OpenSSL 3.5.4 (curl needs TLS); CA list = curl.se cacert.pem downloaded in CI, SSL_CERT_FILE set at launch.
- PSN connect: libchiaki re-registers over PSN on every connect, so no PIN and no stored keys.
- Video MVP = AVSampleBufferDisplayLayer (display immediately). A Metal/VideoToolbox path comes later for upscaling/filters.
- Swift talks to libchiaki only through App/Native/rp_session.{h,c} (no chiaki types in Swift).
- Asobi studied only from store pages + install file names + THIRD_PARTY_NOTICES. Asobi does not use chiaki.

## Open issues / next
- User installs with Impactor (docs/INSTALL.md), tests PSN sign-in + stream, sends the log.
- Bridge/module.modulemap is unused now (Swift uses App/Native); remove it next time libchiaki must rebuild anyway.
- LAN discovery needs the multicast entitlement (unavailable when sideloading): PSN path only for now.
- Not yet: haptics/triggers/gyro/LED, virtual controller, mic, own adaptive bitrate, latency measurement.
