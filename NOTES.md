# NOTES

## Status (2026-12-04)
- Phase 0+1 written, NOT yet built: CI never run. Nothing works until CI is green and the IPA runs on the iPad.
- Research done: docs/FEASIBILITY.md (Asobi public feature matrix, libchiaki facts, roadmap, licence).

## Decisions
- Target: user's iPad (A16, iPadOS 27, 60 Hz SDR). HDR / 120 fps frame gen = low priority.
- Personal use only, sideloaded; repo PUBLIC (user chose 2026-12-04 for free Mac minutes; push freely to this repo only). AGPL fine for private use.
- libchiaki pinned at chiaki-ng 43728af; OpenSSL 3.5.4 (not Mbed TLS) because bundled curl needs TLS too.
- Asobi studied only from store pages + install file names + THIRD_PARTY_NOTICES. Asobi does not use chiaki.
- Our edge over Asobi: long-distance (Canada-India ~300 ms, 5-15% loss) features, see FEASIBILITY section 5.

## Open issues / next
- Phase 1: get CI green (xcframework + simulator tests + IPA). Expect a few fix rounds.
- HTTPS for PSN on iOS: OpenSSL has no system CA store. Plan: bundle cacert.pem, setenv SSL_CERT_FILE at launch (curl built with CA_FALLBACK).
- LAN broadcast discovery on iOS needs the multicast entitlement (not available when sideloading): use manual IP / PSN instead.
- Phase 3 (internet) before phase 2 (LAN), since the PS5 is in India.
