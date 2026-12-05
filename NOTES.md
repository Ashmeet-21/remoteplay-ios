# NOTES

## Status (2026-12-04)
- Latest IPA: run 47472338633 (PS Cloud + Steam + in-stream menu, keyboard, weak-connection badge), DownloadsRemotePlayRemotePlay.ipa. NOT installed yet. Previous: RemotePlay-steam-47471530431.ipa.
  Installed on the iPad: run 47464925723 (Asobi-style settings). Older: RemotePlay-first.ipa.
- PS Cloud (chiaki-ngc patch 0003) built; needs PS Plus Premium, user's account lacks it.
- Steam tab built: Moonlight core (GPL-3.0) as MoonlightCore.xcframework, Sunshine pairing/launch, stream, stats.
  Setup on the Victus: docs/SUNSHINE_SETUP.md (LAN only, no port forwarding).
- Nothing tested on the iPad yet. Feature truth: docs/STATUS.md. Install: docs/INSTALL.md.

## Decisions
- Target: user's iPad (A16, iPadOS 27.2, 60 Hz SDR). Min iOS 17. HDR / 120 fps frame gen = low priority.
- Repo PUBLIC (user chose 2026-12-04 for free Mac minutes; push freely to this repo only). Commits use the noreply email (set in repo config).
- libchiaki pinned at chiaki-ng 43728af + patches/ (0001 deployment target, 0002 pkg-config before libevent).
- OpenSSL 3.5.4 (curl needs TLS); CA list = curl.se cacert.pem downloaded in CI, SSL_CERT_FILE set at launch.
- PSN connect: libchiaki re-registers over PSN on every connect, so no PIN and no stored keys.
- Video MVP = AVSampleBufferDisplayLayer (display immediately). A Metal/VideoToolbox path comes later for upscaling/filters.
- Swift talks to libchiaki only through App/Native/rp_session.{h,c} (no chiaki types in Swift).
- Asobi: user allowed local decompile for learning only (2026-12-04). Results in C:\Users\ashme\asobi-study, never in this repo; no code copied.
- Sony PS Remote Play core is encrypted (anti-tamper): not unpacked, ever. Only its unprotected .NET UI was read, locally.
- Steam: kept apart from libchiaki (App/Native/ml_*.c, App/Sources/Steam). Reuses CChiaki's OpenSSL + Opus. One codec offered so it matches the renderer.

## Open issues / next
- User installs run 47471530431 with Impactor, tests PSN stream, then Steam with Sunshine on the Victus, sends the log.
- Steam next: Tailscale for away-from-home; real decode time needs VTDecompressionSession (display layer hides it).
- Bridge/module.modulemap is unused now (Swift uses App/Native); remove it next time libchiaki must rebuild anyway.
- LAN discovery needs the multicast entitlement (unavailable when sideloading): PSN path only for now.
- Not yet: haptics/triggers/gyro/LED, virtual controller, mic, own adaptive bitrate, latency measurement.
