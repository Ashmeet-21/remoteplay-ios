# Patches to chiaki-ng

Applied by `scripts/build-libchiaki.sh` to the pinned chiaki-ng checkout. Keep them tiny.

- `0001-ios-deployment-target.patch`: chiaki-ng forces the build Mac's macOS version as the
  minimum OS on every Apple build. Skip that block for iOS so our `17.0` minimum is used.
- `0002-pkgconfig-before-libevent.patch`: libchiaki calls `pkg_search_module` for libevent without
  loading CMake's PkgConfig module first (it only worked when an earlier branch had loaded it).
