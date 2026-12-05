#!/bin/bash
# Builds moonlight-common-c (Moonlight's GPL-3.0 streaming core: RTSP, video/audio RTP + FEC, ENet input)
# for iOS device + Apple-silicon simulator, into build/MoonlightCore.xcframework.
#
# Kept apart from libchiaki on purpose (Steam / Sunshine streaming only).
# It does NOT contain OpenSSL or Opus: those are already inside CChiaki.xcframework, and linking
# a second copy would clash. We only ship their headers here, from the same pinned releases,
# so the app's Moonlight glue code (App/Native/ml_*.c) can include them.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build"
SRC="$OUT/src"
WORK="$OUT/moonlight"
IOS_MIN="17.0"

MOONLIGHT_SHA="f007641bd148a0d2f3b611178f4f606facb9156b" # moonlight-common-c master, 2026-12-04
OPENSSL_V="3.5.4";  OPENSSL_SHA256="967311f84955316969bdb1d8d4b983718ef42338639c621ec4c34fddef355e99"
OPUS_V="1.5.2";     OPUS_SHA256="65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1"

mkdir -p "$SRC" "$WORK"
fetch() { # url sha256 file
    local url="$1" sum="$2" file="$SRC/$3"
    [ -f "$file" ] || curl -fsSL --retry 5 -o "$file" "$url"
    echo "$sum  $file" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $file" >&2; rm -f "$file"; exit 1; }
}
fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_V/openssl-$OPENSSL_V.tar.gz" "$OPENSSL_SHA256" openssl.tar.gz
fetch "https://downloads.xiph.org/releases/opus/opus-$OPUS_V.tar.gz" "$OPUS_SHA256" opus.tar.gz

ML="$SRC/moonlight-common-c"
if [ ! -d "$ML/.git" ]; then
    git init -q "$ML"
    git -C "$ML" remote add origin https://github.com/moonlight-stream/moonlight-common-c.git
fi
if [ "$(git -C "$ML" rev-parse HEAD 2>/dev/null)" != "$MOONLIGHT_SHA" ]; then
    git -C "$ML" fetch -q --depth 1 origin "$MOONLIGHT_SHA"
    git -C "$ML" checkout -q --force FETCH_HEAD
fi
git -C "$ML" submodule update -q --init --depth 1

# ---------- headers: Moonlight + Opus + OpenSSL (generated once, same for both arm64 slices) ----------
HDR="$WORK/Headers"
rm -rf "$HDR"; mkdir -p "$HDR/opus"
cp "$ML/src/Limelight.h" "$HDR/"
tar -xzf "$SRC/opus.tar.gz" -C "$WORK"
cp "$WORK/opus-$OPUS_V"/include/*.h "$HDR/opus/"

OSSL="$WORK/openssl-$OPENSSL_V"
if [ ! -f "$OSSL/include/openssl/configuration.h" ]; then
    tar -xzf "$SRC/openssl.tar.gz" -C "$WORK"
    (cd "$OSSL" && ./Configure ios64-xcrun no-shared no-tests no-apps >/dev/null && make -s build_generated >/dev/null)
fi
cp -R "$OSSL/include/openssl" "$HDR/"

# ---------- compile moonlight-common-c + enet + nanors per SDK ----------
SOURCES=("$ML"/src/*.c "$ML"/enet/*.c "$ML/nanors/rs.c" "$ML/nanors/deps/obl/oblas_common.c" "$ML/nanors/deps/obl/oblas_lite.c")
DEFS=(-DNDEBUG -DHAS_SOCKLEN_T=1 -DHAS_FCNTL=1 -DHAS_IOCTL=1 -DHAS_POLL=1 -DHAS_GETADDRINFO=1
      -DHAS_GETNAMEINFO=1 -DHAS_INET_PTON=1 -DHAS_INET_NTOP=1 -DHAS_MSGHDR_FLAGS=1)
INCS=(-I"$ML/src" -I"$ML/enet/include" -I"$ML/nanors" -I"$ML/nanors/deps" -I"$ML/nanors/deps/obl" -I"$HDR")

build_sdk() { # iphoneos | iphonesimulator
    local SDK="$1" OBJ="$WORK/obj-$1"
    local MINFLAG="-mios-version-min=$IOS_MIN"
    [ "$SDK" = iphonesimulator ] && MINFLAG="-mios-simulator-version-min=$IOS_MIN"
    rm -rf "$OBJ"; mkdir -p "$OBJ"
    echo "==> [$SDK] moonlight-common-c (${#SOURCES[@]} files)"
    for f in "${SOURCES[@]}"; do
        # unique object names: enet and src could share file names
        local o="$OBJ/$(echo "${f#$ML/}" | tr '/' '_').o"
        xcrun --sdk "$SDK" clang -arch arm64 "$MINFLAG" -isysroot "$(xcrun --sdk "$SDK" --show-sdk-path)" \
            -std=c11 -O2 -fPIC -w "${DEFS[@]}" "${INCS[@]}" -c "$f" -o "$o"
    done
    libtool -static -o "$WORK/libmoonlight-$SDK.a" "$OBJ"/*.o
}
build_sdk iphoneos
build_sdk iphonesimulator

rm -rf "$OUT/MoonlightCore.xcframework"
xcodebuild -create-xcframework \
    -library "$WORK/libmoonlight-iphoneos.a" -headers "$HDR" \
    -library "$WORK/libmoonlight-iphonesimulator.a" -headers "$HDR" \
    -output "$OUT/MoonlightCore.xcframework"
echo "==> built $OUT/MoonlightCore.xcframework"
