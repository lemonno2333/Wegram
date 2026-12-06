#!/bin/bash
# Isolate Telegram WebRTC's BoringSSL/FFmpeg/Opus from TDLib's OpenSSL and media decoders.
# Relinks the existing arm64 archives locally; no source downloads or user data access.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INPUT="$ROOT/Vendor/TgVoip/TgVoipFramework.xcframework"
if [ ! -d "$INPUT" ]; then
    echo "error: optional static TgVoip input is not bundled; normal builds use Vendor/TgVoipDynamic. See THIRD_PARTY_NOTICES.md." >&2
    exit 1
fi
WORK="$ROOT/build/tgvoip-dynamic"
OUTPUT="$ROOT/Vendor/TgVoipDynamic/TgVoipFramework.xcframework"
OUTPUT_DSYM="$ROOT/Vendor/TgVoipDynamic/TgVoipFramework.framework.dSYM"
mkdir -p "$WORK" "$(dirname "$OUTPUT")"
uuid_of() { xcrun dwarfdump --uuid "$1" 2>/dev/null | head -1 | awk '{print $2}'; }
for SLICE in ios-arm64-simulator ios-arm64; do
    if [ "$SLICE" = ios-arm64-simulator ]; then
        SDK=iphonesimulator; TARGET=arm64-apple-ios17.0-simulator; PLATFORM=iPhoneSimulator
    else
        SDK=iphoneos; TARGET=arm64-apple-ios17.0; PLATFORM=iPhoneOS
    fi
    SOURCE="$INPUT/$SLICE/TgVoipFramework.framework"
    FRAMEWORK="$WORK/$SLICE/TgVoipFramework.framework"
    mkdir -p "$FRAMEWORK/Headers" "$FRAMEWORK/Modules"
    cp -R "$SOURCE/Headers/." "$FRAMEWORK/Headers/"
    cp "$SOURCE/Modules/module.modulemap" "$FRAMEWORK/Modules/"
    xcrun nm -gU "$SOURCE/TgVoipFramework" > "$WORK/$SLICE-symbols.txt" 2>/dev/null
    python3 - "$SOURCE/Headers" "$WORK/$SLICE-symbols.txt" "$WORK/$SLICE-exports.txt" <<'PY'
from pathlib import Path
import re,sys
headers=Path(sys.argv[1])
classes=set()
for header in headers.rglob('*.h'):
    classes.update(re.findall(r'@interface\s+(\w+)',header.read_text()))
symbols={line.split()[-1] for line in Path(sys.argv[2]).read_text().splitlines()
         if len(line.split())==3 and len(line.split()[1])==1}
exports=sorted(symbol for symbol in symbols if any(
    symbol==f'_OBJC_CLASS_$_{name}' or symbol==f'_OBJC_METACLASS_$_{name}'
    or symbol.startswith(f'_OBJC_IVAR_$_{name}.') for name in classes))
assert '_OBJC_CLASS_$_OngoingCallThreadLocalContextWebrtc' in exports
Path(sys.argv[3]).write_text('\n'.join(exports)+'\n')
PY
    SDK_PATH="$(xcrun --sdk "$SDK" --show-sdk-path)"
    xcrun --sdk "$SDK" clang -target "$TARGET" -isysroot "$SDK_PATH" \
        -dynamiclib -g -Wl,-ObjC "$SOURCE/TgVoipFramework" \
        -Wl,-exported_symbols_list,"$WORK/$SLICE-exports.txt" \
        -Wl,-install_name,@rpath/TgVoipFramework.framework/TgVoipFramework \
        -Wl,-dead_strip -Wl,-no_warn_duplicate_libraries \
        -framework AVFoundation -framework AudioToolbox -framework CFNetwork \
        -framework CoreAudio -framework CoreGraphics -framework CoreMedia \
        -framework CoreTelephony -framework CoreVideo -framework Foundation \
        -framework GLKit -framework QuartzCore -framework Security \
        -framework SystemConfiguration -framework UIKit -framework VideoToolbox \
        -framework Metal -framework MetalKit -framework Accelerate -framework Network \
        -lc++ -lz -lbz2 -liconv -lresolv \
        -o "$FRAMEWORK/TgVoipFramework"
    cat > "$FRAMEWORK/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.leo.wegram.TgVoipFramework</string>
<key>CFBundleName</key><string>TgVoipFramework</string>
<key>CFBundleExecutable</key><string>TgVoipFramework</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
</dict></plist>
PLIST
    # The static archive carries full DWARF, but the shipped dylib must stay small:
    # extract the dSYM from the debug-enabled dylib first, then strip the debug
    # sections (strip keeps the Mach-O UUID, so the dSYM still matches).
    if [ "$SLICE" = ios-arm64 ]; then
        rm -rf "$WORK/TgVoipFramework.framework.dSYM"
        xcrun dsymutil "$FRAMEWORK/TgVoipFramework" -o "$WORK/TgVoipFramework.framework.dSYM"
    fi
    xcrun strip -S "$FRAMEWORK/TgVoipFramework"
    # Public exports must never include third-party C/C++ ABI symbols.
    xcrun nm -gU "$FRAMEWORK/TgVoipFramework" > "$WORK/$SLICE-dynamic-symbols.txt"
    python3 - "$WORK/$SLICE-dynamic-symbols.txt" <<'PY_CHECK'
from pathlib import Path
import sys
for line in Path(sys.argv[1]).read_text().splitlines():
    parts=line.split()
    if len(parts)==3:
        assert not parts[-1].startswith(('_EVP_', '_CRYPTO_', '_OPENSSL_', '_SSL_', '_avcodec_', '_opus_', '_vpx_')), line
PY_CHECK

done
if [ -d "$OUTPUT" ]; then rm -rf "$OUTPUT"; fi
xcodebuild -create-xcframework \
    -framework "$WORK/ios-arm64-simulator/TgVoipFramework.framework" \
    -framework "$WORK/ios-arm64/TgVoipFramework.framework" \
    -output "$OUTPUT"

# Ship the device dSYM next to the xcframework and prove it matches the dylib
# actually embedded in the app, so Archive dSYM uploads line up by UUID.
DEVICE_BIN="$OUTPUT/ios-arm64/TgVoipFramework.framework/TgVoipFramework"
BIN_UUID=$(uuid_of "$DEVICE_BIN")
DSYM_UUID=$(uuid_of "$WORK/TgVoipFramework.framework.dSYM")
if [ -z "$BIN_UUID" ] || [ "$BIN_UUID" != "$DSYM_UUID" ]; then
    echo "dSYM UUID ($DSYM_UUID) does not match the dylib UUID ($BIN_UUID)" >&2
    exit 1
fi
rm -rf "$OUTPUT_DSYM"
cp -R "$WORK/TgVoipFramework.framework.dSYM" "$OUTPUT_DSYM"
echo "dylib UUID: $BIN_UUID"
echo "dSYM: $OUTPUT_DSYM"
