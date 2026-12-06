#!/bin/bash
# Rebuild Telegram's OpusBinding (Ogg/Opus voice-note writer and reader) with libopus 1.5.1.
# Sources and the pinned libopus archive are bundled in Vendor/OpusBinding.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BINDING="$ROOT/Vendor/OpusBinding/Source"
OPUS_ARCHIVE="$ROOT/Vendor/OpusBinding/opus-1.5.1.tar.gz"
WORK="$ROOT/build/opus-binding"
OUT="$ROOT/Vendor/OpusBinding"
echo "b84610959b8d417b611aa12a22565e0a3732097c6389d19098d844543e340f85  $OPUS_ARCHIVE" | shasum -a 256 -c -
mkdir -p "$WORK/sources" "$OUT"
[ -d "$WORK/sources/opus-1.5.1" ] || tar -xzf "$OPUS_ARCHIVE" -C "$WORK/sources"
JOBS="$(sysctl -n hw.ncpu)"
for SLICE in ios-arm64 simulator-arm64 simulator-x86_64; do
    if [ "$SLICE" = ios-arm64 ]; then SDK=iphoneos; TARGET=arm64-apple-ios17.0; HOST=arm-apple-darwin;
    elif [ "$SLICE" = simulator-arm64 ]; then SDK=iphonesimulator; TARGET=arm64-apple-ios17.0-simulator; HOST=arm-apple-darwin20;
    else SDK=iphonesimulator; TARGET=x86_64-apple-ios17.0-simulator; HOST=x86_64-apple-darwin; fi
    SDKROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
    CC="$(xcrun --sdk "$SDK" -f clang)"
    FLAGS="-target $TARGET -isysroot $SDKROOT -Os -fPIC"
    PREFIX="$WORK/$SLICE/install"
    mkdir -p "$WORK/$SLICE/opus" "$WORK/$SLICE/objects" "$PREFIX"
    if [ ! -f "$PREFIX/lib/libopus.a" ]; then
        # Same configure switches as Telegram-iOS third-party/opus/build-opus-bazel.sh.
        (cd "$WORK/$SLICE/opus"
         CC="$CC" CFLAGS="$FLAGS" LDFLAGS="$FLAGS" \
         "$WORK/sources/opus-1.5.1/configure" --host="$HOST" --prefix="$PREFIX" \
             --disable-shared --enable-static --with-pic --disable-extra-programs --disable-doc \
             --disable-asm --enable-intrinsics
         make -j"$JOBS"
         make install)
    fi
    INCLUDES="-I$PREFIX/include -I$BINDING/Sources -I$BINDING/Sources/opusfile -I$BINDING/PublicHeaders/OpusBinding -I$BINDING/PublicHeaders"
    rm -f "$WORK/$SLICE/objects/"*.o
    for SOURCE in "$BINDING"/Sources/ogg/*.c "$BINDING"/Sources/opusfile/*.c "$BINDING"/Sources/opusenc/*.c; do
        NAME="$(basename "$(dirname "$SOURCE")")-$(basename "$SOURCE" .c)"
        "$CC" $FLAGS $INCLUDES -w -c "$SOURCE" -o "$WORK/$SLICE/objects/$NAME.o"
    done
    for SOURCE in "$BINDING"/Sources/OggOpusReader.m "$BINDING"/Sources/TGDataItem.m "$BINDING"/Sources/opusenc/opusenc.m; do
        NAME="objc-$(basename "$SOURCE" .m)"
        "$CC" $FLAGS $INCLUDES -fobjc-arc -fmodules -w -c "$SOURCE" -o "$WORK/$SLICE/objects/$NAME.o"
    done
    xcrun libtool -static -o "$WORK/$SLICE/libOpusBinding.a" "$WORK/$SLICE/objects/"*.o "$PREFIX/lib/libopus.a"
done
# Headers live in their own subdirectory: two static xcframeworks with a top-level
# module.modulemap would both be copied to the same include/ path.
rm -rf "$WORK/headers" && mkdir -p "$WORK/headers/OpusBinding" "$WORK/simulator"
cp "$BINDING"/PublicHeaders/OpusBinding/OggOpusReader.h "$BINDING"/PublicHeaders/OpusBinding/TGDataItem.h \
   "$BINDING"/PublicHeaders/OpusBinding/TGOggOpusWriter.h "$WORK/headers/OpusBinding/"
cat > "$WORK/headers/OpusBinding/module.modulemap" <<'MODULE'
module OpusBinding {
    header "OggOpusReader.h"
    header "TGDataItem.h"
    header "TGOggOpusWriter.h"
    export *
}
MODULE
xcrun lipo -create "$WORK/simulator-arm64/libOpusBinding.a" "$WORK/simulator-x86_64/libOpusBinding.a" -output "$WORK/simulator/libOpusBinding.a"
# Only this generated output is replaced; extracted sources and per-slice builds are retained.
if [ -d "$OUT/OpusBinding.xcframework" ]; then rm -r "$OUT/OpusBinding.xcframework"; fi
xcodebuild -create-xcframework \
    -library "$WORK/ios-arm64/libOpusBinding.a" -headers "$WORK/headers" \
    -library "$WORK/simulator/libOpusBinding.a" -headers "$WORK/headers" \
    -output "$OUT/OpusBinding.xcframework"
cp "$WORK/sources/opus-1.5.1/COPYING" "$OUT/LICENSE-opus.txt"
