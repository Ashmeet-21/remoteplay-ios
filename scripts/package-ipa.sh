#!/bin/bash
# Builds the app for iPhone/iPad, unsigned, and writes build/RemotePlay.ipa.
# The sideloader on Windows (Impactor, Sideloadly, AltStore) signs it with your Apple ID.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ -d build/CChiaki.xcframework ] || { echo "run scripts/build-libchiaki.sh first" >&2; exit 1; }

xcodegen generate >/dev/null
DD="$ROOT/build/DerivedData"
LOG="$ROOT/build/app-build.log"
xcodebuild -project RemotePlay.xcodeproj -scheme RemotePlay -configuration Release \
    -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$LOG" 2>&1 || {
    grep -E "error:|BUILD" "$LOG" | sort -u | tail -40
    echo "==> app build failed; nothing packaged" >&2
    exit 1
}

APP="$DD/Build/Products/Release-iphoneos/RemotePlay.app"
[ -f "$APP/RemotePlay" ] || { echo "missing app binary" >&2; exit 1; }
# Record which commit this IPA came from (shown later in Settings > About)
plutil -replace BuildCommit -string "$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)" "$APP/Info.plist"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
rm -f "$ROOT/build/RemotePlay.ipa"
(cd "$STAGE" && zip -qry "$ROOT/build/RemotePlay.ipa" Payload)
ls -lh "$ROOT/build/RemotePlay.ipa"
