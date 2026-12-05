# Patches to chiaki-ng

Applied by `scripts/build-libchiaki.sh` to the pinned chiaki-ng checkout. Keep them tiny.

- `0001-ios-deployment-target.patch`: chiaki-ng forces the build Mac's macOS version as the
  minimum OS on every Apple build. Skip that block for iOS so our `17.0` minimum is used.
- `0002-pkgconfig-before-libevent.patch`: libchiaki calls `pkg_search_module` for libevent without
  loading CMake's PkgConfig module first (it only worked when an earlier branch had loaded it).

## 0003-ps-cloud-from-chiaki-ngc.patch
PS Plus cloud streaming (catalog, server allocation, cloud sessions) from
[chiaki-ngc](https://github.com/tertiumndatur/chiaki-ngc) commit 7dce796a (AGPL-3.0, same license as chiaki-ng),
moved onto our pinned chiaki-ng. Three conflicts (common.c, takion.c, lib/CMakeLists.txt) were both-sides
additions and keep both. Reviewed: the NPSSO cookie is only sent to ca.account.sony.com; no secrets are logged.
