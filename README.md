# remoteplay-ios

Personal native iPad/iPhone client for streaming my own PS4/PS5 console, built on
[chiaki-ng](https://github.com/streetpea/chiaki-ng)'s libchiaki (AGPL-3.0) with SwiftUI and Apple frameworks.
Not affiliated with Sony or any other remote play app. Personal use, sideloaded.

- Research and plan: [docs/FEASIBILITY.md](docs/FEASIBILITY.md)
- Status: [NOTES.md](NOTES.md)

## Build (no Mac needed)
GitHub Actions (`.github/workflows/build.yml`) runs on a macOS runner:
1. `scripts/build-libchiaki.sh`: OpenSSL, Opus, libevent and libchiaki for iOS + simulator, as `build/CChiaki.xcframework` (cached).
2. Smoke tests in the iPad simulator.
3. `scripts/package-ipa.sh`: unsigned `RemotePlay.ipa` artifact. Sign and install it with Impactor/Sideloadly on Windows.

## Licence
AGPL-3.0, because it links libchiaki. Bundled: OpenSSL (Apache-2.0), Opus (BSD), libevent (BSD),
curl (curl licence), json-c (MIT), miniupnpc (BSD), jerasure/gf-complete (BSD), nanopb (zlib).
The Steam tab uses moonlight-common-c (GPL-3.0, with ENet and nanors, MIT). Full list: `THIRD_PARTY.md`.
