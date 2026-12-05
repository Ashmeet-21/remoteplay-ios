#!/bin/bash
# Builds the app for iPhone/iPad and writes build/RemotePlay.ipa.
# Signed ad hoc only: the sideloader on Windows (Impactor / Sideloadly) re-signs it with your Apple ID.
# Refuses to package an app bundle that fails the install checks below.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ -d build/CChiaki.xcframework ] || { echo "run scripts/build-libchiaki.sh first" >&2; exit 1; }
MIN_IOS="$(grep -A1 'deploymentTarget' project.yml | grep -o '[0-9][0-9.]*' | head -1)"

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
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
SAPP="$STAGE/Payload/RemotePlay.app"
# Record which commit this IPA came from (shown in the log at app start)
plutil -replace BuildCommit -string "$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)" "$SAPP/Info.plist"
codesign --force --sign - --timestamp=none "$SAPP"

echo "==> install checks"
fail=0
check() { if eval "$2" >/dev/null 2>&1; then echo "  ok    $1"; else echo "  FAIL  $1" >&2; fail=1; fi; }
BIN="$SAPP/$(plutil -extract CFBundleExecutable raw "$SAPP/Info.plist")"
check "executable present"            "[ -f '$BIN' ]"
check "arm64 device binary"           "lipo -archs '$BIN' | grep -qw arm64"
check "built for iOS devices"         "vtool -show-build '$BIN' | grep -q 'platform IOS$'"
check "minimum iOS $MIN_IOS"          "vtool -show-build '$BIN' | grep -q 'minos $MIN_IOS'"
check "bundle id set"                 "plutil -extract CFBundleIdentifier raw '$SAPP/Info.plist'"
check "UIDeviceFamily includes iPad"  "plutil -extract UIDeviceFamily json -o - '$SAPP/Info.plist' | grep -q 2"
check "CA certificates bundled"       "[ -s '$SAPP/cacert.pem' ]"
check "signature valid"               "codesign --verify --deep --strict '$SAPP'"
check "no simulator slices"           "! lipo -archs '$BIN' | grep -q x86_64"
[ $fail -eq 0 ] || { echo "==> bundle failed install checks; nothing packaged" >&2; exit 1; }

rm -f "$ROOT/build/RemotePlay.ipa"
(cd "$STAGE" && zip -qry "$ROOT/build/RemotePlay.ipa" Payload)
shasum -a 256 "$ROOT/build/RemotePlay.ipa" | tee "$ROOT/build/RemotePlay.ipa.sha256"
ls -lh "$ROOT/build/RemotePlay.ipa"
