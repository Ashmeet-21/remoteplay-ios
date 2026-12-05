#!/bin/bash
# Builds libchiaki (chiaki-ng's protocol library) and everything it needs for iOS,
# for iPhone/iPad (arm64) and the Apple-silicon simulator (arm64), and packs it all
# into build/CChiaki.xcframework: one static library + headers + a Swift module map.
#
# Runs on macOS with Xcode (GitHub Actions macOS runner). Needs: cmake, ninja, python3 + protobuf.
#
# Order per platform:
#   1. OpenSSL  - crypto for libchiaki and TLS for curl
#   2. Opus     - audio decode / mic encode
#   3. libevent - socket polling used by PSN hole punching (internet play)
#   4. libchiaki, with curl, json-c, miniupnpc, nanopb, jerasure built in-tree by its own CMake
#   5. merge all .a files into one libchiaki-all.a
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build"
SRC="$OUT/src"
IOS_MIN="17.0"

CHIAKI_SHA="43728af2e639fecb8a7af1cd68c29820a40de973" # chiaki-ng main, 2026-11-03
OPENSSL_V="3.5.4";  OPENSSL_SHA256="967311f84955316969bdb1d8d4b983718ef42338639c621ec4c34fddef355e99"
OPUS_V="1.5.2";     OPUS_SHA256="65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1"
LIBEVENT_V="2.1.12-stable"; LIBEVENT_SHA256="92e6de1be9ec176428fd2367677e61ceffc2ee1cb119035037a27d346b0403bb"

JOBS="$(sysctl -n hw.ncpu)"
# Host tool: protobuf compiler for takion.proto (CMake's iOS mode will not search the Mac's tools itself)
PROTOC="${PROTOC:-$(command -v protoc || echo "$(brew --prefix protobuf@29 2>/dev/null)/bin/protoc")}"
[ -x "$PROTOC" ] || { echo "protoc not found (brew install protobuf@29)" >&2; exit 1; }
mkdir -p "$SRC"

# ---------- sources ----------
fetch() { # url sha256 file
    local url="$1" sum="$2" file="$SRC/$3"
    [ -f "$file" ] || curl -fsSL --retry 5 -o "$file" "$url"
    echo "$sum  $file" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $file" >&2; rm -f "$file"; exit 1; }
}
fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_V/openssl-$OPENSSL_V.tar.gz" "$OPENSSL_SHA256" openssl.tar.gz
fetch "https://downloads.xiph.org/releases/opus/opus-$OPUS_V.tar.gz" "$OPUS_SHA256" opus.tar.gz
fetch "https://github.com/libevent/libevent/releases/download/release-$LIBEVENT_V/libevent-$LIBEVENT_V.tar.gz" "$LIBEVENT_SHA256" libevent.tar.gz

CHIAKI="$SRC/chiaki-ng"
if [ ! -d "$CHIAKI/.git" ]; then
    git init -q "$CHIAKI"
    git -C "$CHIAKI" remote add origin https://github.com/streetpea/chiaki-ng.git
fi
if [ "$(git -C "$CHIAKI" rev-parse HEAD 2>/dev/null)" != "$CHIAKI_SHA" ]; then
    git -C "$CHIAKI" fetch -q --depth 1 origin "$CHIAKI_SHA"
    git -C "$CHIAKI" checkout -q --force FETCH_HEAD
fi
git -C "$CHIAKI" submodule update -q --init --depth 1 third-party/nanopb third-party/jerasure third-party/gf-complete third-party/curl
# Our small iOS changes to chiaki-ng's build files (see patches/README.md)
for p in "$ROOT"/patches/*.patch; do
    [ -e "$p" ] || continue
    git -C "$CHIAKI" apply --check "$p" 2>/dev/null && git -C "$CHIAKI" apply "$p" && echo "applied $(basename "$p")" \
        || git -C "$CHIAKI" apply --reverse --check "$p" 2>/dev/null || { echo "patch does not apply: $p" >&2; exit 1; }
done

# ---------- one platform ----------
build_platform() { # sdk: iphoneos | iphonesimulator
    local SDK="$1"
    local P="$OUT/$SDK"            # work dir
    local PREFIX="$P/prefix"       # installed deps
    mkdir -p "$P" "$PREFIX"
    local SYSROOT; SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
    local MINFLAG="-mios-version-min=$IOS_MIN"
    [ "$SDK" = iphonesimulator ] && MINFLAG="-mios-simulator-version-min=$IOS_MIN"

    # Only our prefix is visible to pkg-config, never the runner's Homebrew (macOS) libraries
    export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
    unset PKG_CONFIG_PATH

    local CMAKE_IOS=(-G Ninja -DCMAKE_BUILD_TYPE=Release
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$SYSROOT" -DCMAKE_OSX_ARCHITECTURES=arm64
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" -DCMAKE_INSTALL_PREFIX="$PREFIX"
        -DCMAKE_PREFIX_PATH="$PREFIX" -DCMAKE_FIND_ROOT_PATH="$PREFIX"
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5   # old cmake_minimum_required() lines in deps, CMake 4
        -DBUILD_SHARED_LIBS=OFF)

    echo "==> [$SDK] OpenSSL $OPENSSL_V"
    if [ ! -f "$PREFIX/lib/libcrypto.a" ]; then
        rm -rf "$P/openssl" && mkdir -p "$P/openssl" && tar -xzf "$SRC/openssl.tar.gz" -C "$P/openssl" --strip-components 1
        local OSSL_TARGET=ios64-xcrun
        [ "$SDK" = iphonesimulator ] && OSSL_TARGET=iossimulator-arm64-xcrun
        (cd "$P/openssl" && ./Configure "$OSSL_TARGET" no-shared no-tests no-apps no-docs no-module \
            --prefix="$PREFIX" --libdir=lib "$MINFLAG" >/dev/null && make -j"$JOBS" build_libs >/dev/null && make install_dev >/dev/null)
    fi

    echo "==> [$SDK] Opus $OPUS_V"
    if [ ! -f "$PREFIX/lib/libopus.a" ]; then
        rm -rf "$P/opus" && mkdir -p "$P/opus" && tar -xzf "$SRC/opus.tar.gz" -C "$P/opus" --strip-components 1
        cmake -S "$P/opus" -B "$P/opus/build" "${CMAKE_IOS[@]}" -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_TESTING=OFF >/dev/null
        cmake --build "$P/opus/build" --target install >/dev/null
    fi

    echo "==> [$SDK] libevent $LIBEVENT_V"
    if [ ! -f "$PREFIX/lib/libevent_core.a" ]; then
        rm -rf "$P/libevent" && mkdir -p "$P/libevent" && tar -xzf "$SRC/libevent.tar.gz" -C "$P/libevent" --strip-components 1
        cmake -S "$P/libevent" -B "$P/libevent/build" "${CMAKE_IOS[@]}" -DEVENT__LIBRARY_TYPE=STATIC \
            -DEVENT__DISABLE_OPENSSL=ON -DEVENT__DISABLE_MBEDTLS=ON -DEVENT__DISABLE_TESTS=ON \
            -DEVENT__DISABLE_SAMPLES=ON -DEVENT__DISABLE_BENCHMARK=ON -DEVENT__DISABLE_REGRESS=ON >/dev/null
        cmake --build "$P/libevent/build" --target install >/dev/null
    fi

    echo "==> [$SDK] libchiaki"
    local B="$P/chiaki"
    cmake -S "$CHIAKI" -B "$B" "${CMAKE_IOS[@]}" \
        -DCHIAKI_ENABLE_TESTS=OFF -DCHIAKI_ENABLE_CLI=OFF -DCHIAKI_ENABLE_GUI=OFF \
        -DCHIAKI_ENABLE_SETSU=OFF -DCHIAKI_ENABLE_STEAMDECK_NATIVE=OFF -DCHIAKI_ENABLE_STEAM_SHORTCUT=OFF \
        -DCHIAKI_ENABLE_FFMPEG_DECODER=OFF -DCHIAKI_ENABLE_PI_DECODER=OFF -DCHIAKI_ENABLE_SPEEX=OFF \
        -DCHIAKI_ENABLE_RUDP=ON -DCHIAKI_LIB_ENABLE_OPUS=ON -DCHIAKI_LIB_ENABLE_MBEDTLS=OFF \
        -DCHIAKI_USE_SYSTEM_CURL=OFF -DCHIAKI_USE_SYSTEM_NANOPB=OFF -DCHIAKI_USE_SYSTEM_JERASURE=OFF \
        -DCHIAKI_LIB_JSONC_EXTERNAL_PROJECT=ON -DCHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT=ON \
        -DOPENSSL_ROOT_DIR="$PREFIX" -DOPENSSL_INCLUDE_DIR="$PREFIX/include" \
        -DOPENSSL_CRYPTO_LIBRARY="$PREFIX/lib/libcrypto.a" -DOPENSSL_SSL_LIBRARY="$PREFIX/lib/libssl.a" \
        -DOPENSSL_USE_STATIC_LIBS=ON \
        -DOpus_INCLUDE_DIRS="$PREFIX/include" -DOpus_LIBRARIES="$PREFIX/lib/libopus.a" \
        -DCURL_USE_OPENSSL=ON -DCURL_USE_LIBPSL=OFF -DUSE_LIBIDN2=OFF -DCURL_USE_LIBSSH2=OFF \
        -DUSE_NGHTTP2=OFF -DCURL_ZLIB=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF \
        -DCURL_CA_BUNDLE=none -DCURL_CA_PATH=none -DCURL_CA_FALLBACK=ON
    # CA_FALLBACK: curl uses OpenSSL's default store, which the app points at its bundled CA file (SSL_CERT_FILE).
    cmake --build "$B" --target chiaki-lib -j"$JOBS"

    echo "==> [$SDK] merge"
    local LIBS=()
    while IFS= read -r a; do LIBS+=("$a"); done < <(find "$B" -name '*.a' -not -path '*/CMakeFiles/*' | sort)
    LIBS+=("$PREFIX/lib/libssl.a" "$PREFIX/lib/libcrypto.a" "$PREFIX/lib/libopus.a"
           "$PREFIX/lib/libevent_core.a" "$PREFIX/lib/libevent_extra.a")
    [ -f "$PREFIX/lib/libevent_pthreads.a" ] && LIBS+=("$PREFIX/lib/libevent_pthreads.a")
    printf '   %s\n' "${LIBS[@]#$P/}"
    mkdir -p "$P/merged"
    libtool -static -no_warning_for_no_symbols -o "$P/merged/libchiaki-all.a" "${LIBS[@]}"

    # headers: public chiaki headers + the generated config.h + Swift umbrella/module map
    local H="$P/headers"
    rm -rf "$H" && mkdir -p "$H"
    cp -R "$CHIAKI/lib/include/chiaki" "$H/"
    cp "$B/lib/include/chiaki/config.h" "$H/chiaki/config.h"
    cp "$ROOT/Bridge/CChiaki.h" "$ROOT/Bridge/module.modulemap" "$H/"
}

build_platform iphoneos
build_platform iphonesimulator

echo "==> xcframework"
rm -rf "$OUT/CChiaki.xcframework"
xcodebuild -create-xcframework \
    -library "$OUT/iphoneos/merged/libchiaki-all.a" -headers "$OUT/iphoneos/headers" \
    -library "$OUT/iphonesimulator/merged/libchiaki-all.a" -headers "$OUT/iphonesimulator/headers" \
    -output "$OUT/CChiaki.xcframework"
du -sh "$OUT/CChiaki.xcframework"
echo "==> done: $OUT/CChiaki.xcframework"
