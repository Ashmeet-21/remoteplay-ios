# Third-party code

This app is AGPL-3.0 (see `LICENSE`). Its full source, build scripts and patches are in this repository.
Libraries are built from pinned upstream releases by `scripts/build-libchiaki.sh` and `scripts/build-moonlight.sh`.

| Component | Used for | Licence |
|---|---|---|
| [chiaki-ng](https://github.com/streetpea/chiaki-ng) libchiaki | PS5 / PS4 Remote Play | AGPL-3.0 (`LICENSE`) |
| [chiaki-ngc](https://github.com/streetpea/chiaki-ng) cloud code (`patches/0003`) | PS Cloud | AGPL-3.0 |
| [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c) | Steam / Sunshine streaming | GPL-3.0 (`LICENSES/GPL-3.0.txt`) |
| [ENet](https://github.com/cgutman/enet) (Moonlight's fork) | Moonlight input/control channel | MIT |
| [nanors](https://github.com/sleepybishop/nanors) | Moonlight FEC | MIT |
| OpenSSL | crypto, TLS | Apache-2.0 |
| Opus | audio | BSD-3-Clause |
| libevent | PSN hole punching | BSD-3-Clause |
| curl | HTTP in libchiaki | curl licence |
| json-c | JSON in libchiaki | MIT |
| miniupnpc | UPnP in libchiaki | BSD-3-Clause |
| nanopb | protobuf in libchiaki | zlib |
| jerasure / gf-complete | FEC in libchiaki | BSD-3-Clause |

GPL-3.0 and AGPL-3.0 code may be combined (section 13 of each licence). The Moonlight parts stay under GPL-3.0;
the combined app is distributed under AGPL-3.0 with source.

The Sunshine pairing steps in `App/Sources/Steam/SunshineClient.swift` follow the GameStream protocol as
implemented in Moonlight's open-source clients (GPL-3.0); the Swift and C code here is our own.
