#!/bin/bash
# Exercise real SQLCipher encryption beside the real VoIP library, without an account/network.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/native-library-probe"
DERIVED="${WEGRAM_DERIVED_DATA:-$ROOT/build/WegramDerivedData}"
TDLIB="$DERIVED/SourcePackages/artifacts/tdlibframework/TDLibFramework/TDLibFramework.xcframework/ios-arm64_x86_64-simulator/TDLibFramework.framework/TDLibFramework"
FRAMEWORK_DIR="$ROOT/Vendor/TgVoipDynamic/TgVoipFramework.xcframework/ios-arm64-simulator"
DEVICE="${1:-booted}"
mkdir -p "$WORK"
PROBE_DB="$(mktemp -d "$WORK/db.XXXXXX")"
trap 'rm -rf "$PROBE_DB"' EXIT
SDK_PATH="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun clang -target arm64-apple-ios17.0-simulator -isysroot "$SDK_PATH" -fobjc-arc -g \
    "$ROOT/Sources/NativeLibraryProbe/database-probe.m" \
    -F "$FRAMEWORK_DIR" -framework TgVoipFramework "$TDLIB" \
    -Wl,-rpath,"$FRAMEWORK_DIR" -framework Foundation -framework UIKit -framework Security \
    -lc++ -lz -o "$WORK/probe"
xcrun simctl spawn "$DEVICE" "$WORK/probe" "$PROBE_DB"
