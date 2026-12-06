#!/bin/bash
# Rebuild the small LGPL FFmpeg + BSD libvpx decoder, without network, encoders, or GPL components.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/video-sticker"
OUT="$ROOT/Vendor/VideoStickerDecoder"
mkdir -p "$WORK/sources" "$OUT"
fetch() {
    local url="$1" name="$2" checksum="$3"
    if [ ! -f "$WORK/sources/$name" ]; then curl -fL --retry 2 "$url" -o "$WORK/sources/$name"; fi
    echo "$checksum  $WORK/sources/$name" | shasum -a 256 -c -
}
fetch https://github.com/webmproject/libvpx/archive/refs/tags/v1.15.2.tar.gz libvpx-1.15.2.tar.gz 26fcd3db88045dee380e581862a6ef106f49b74b6396ee95c2993a260b4636aa
fetch https://ffmpeg.org/releases/ffmpeg-8.1.2.tar.xz ffmpeg-8.1.2.tar.xz 464beb5e7bf0c311e68b45ae2f04e9cc2af88851abb4082231742a74d97b524c
[ -d "$WORK/sources/libvpx-1.15.2" ] || tar -xf "$WORK/sources/libvpx-1.15.2.tar.gz" -C "$WORK/sources"
[ -d "$WORK/sources/ffmpeg-8.1.2" ] || tar -xf "$WORK/sources/ffmpeg-8.1.2.tar.xz" -C "$WORK/sources"
JOBS="$(sysctl -n hw.ncpu)"
for SLICE in ios-arm64 simulator-arm64 simulator-x86_64; do
    if [ "$SLICE" = ios-arm64 ]; then SDK=iphoneos; TARGET=arm64-apple-ios17.0; ARCH=aarch64;
    elif [ "$SLICE" = simulator-arm64 ]; then SDK=iphonesimulator; TARGET=arm64-apple-ios17.0-simulator; ARCH=aarch64;
    else SDK=iphonesimulator; TARGET=x86_64-apple-ios17.0-simulator; ARCH=x86_64; fi
    SDKROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
    CC="$(xcrun --sdk "$SDK" -f clang)"
    FLAGS="-target $TARGET -isysroot $SDKROOT -O2 -fPIC"
    PREFIX="$WORK/$SLICE/install"
    mkdir -p "$WORK/$SLICE/vpx" "$WORK/$SLICE/ffmpeg" "$PREFIX"
    if [ ! -f "$PREFIX/lib/libvpx.a" ]; then
        (cd "$WORK/$SLICE/vpx"
         CC="$CC" CXX="$(xcrun -f clang++)" AR="$(xcrun -f ar)" LD="$CC" \
         CFLAGS="$FLAGS" CXXFLAGS="$FLAGS" LDFLAGS="$FLAGS" \
         "$WORK/sources/libvpx-1.15.2/configure" --target=generic-gnu --prefix="$PREFIX" \
             --disable-examples --disable-tools --disable-docs --disable-unit-tests --disable-webm-io \
             --disable-vp8 --disable-vp9-encoder --disable-runtime-cpu-detect --enable-pic
         make -j"$JOBS"
         make install)
    fi
    if [ ! -f "$PREFIX/lib/libavcodec.a" ]; then
        (cd "$WORK/$SLICE/ffmpeg"
         PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" \
         "$WORK/sources/ffmpeg-8.1.2/configure" --prefix="$PREFIX" \
             --enable-cross-compile --target-os=darwin --arch="$ARCH" --cc="$CC" --ar="$(xcrun -f ar)" \
             --extra-cflags="$FLAGS -I$PREFIX/include" --extra-ldflags="$FLAGS -L$PREFIX/lib" \
             --disable-everything --disable-programs --disable-doc --disable-debug --disable-network \
             --disable-autodetect --disable-asm --enable-pic --enable-static --disable-shared \
             --enable-avcodec --enable-avformat --enable-swscale --disable-avdevice --disable-avfilter \
             --disable-swresample --enable-libvpx --enable-decoder=libvpx_vp9 \
             --enable-demuxer=matroska --enable-protocol=file --enable-parser=vp9 \
             --pkg-config-flags=--static
         make -j"$JOBS"
         make install)
    fi
    "$CC" $FLAGS -I"$PREFIX/include" -c "$ROOT/Sources/VideoStickerDecoder/VideoStickerDecoder.c" -o "$WORK/$SLICE/decoder.o"
    xcrun libtool -static -o "$WORK/$SLICE/libVideoStickerDecoder.a" "$WORK/$SLICE/decoder.o" \
        "$PREFIX/lib/libavformat.a" "$PREFIX/lib/libavcodec.a" "$PREFIX/lib/libswscale.a" \
        "$PREFIX/lib/libavutil.a" "$PREFIX/lib/libvpx.a"
done
mkdir -p "$WORK/headers" "$WORK/simulator"
cp "$ROOT/Sources/VideoStickerDecoder/VideoStickerDecoder.h" "$WORK/headers/"
cat > "$WORK/headers/module.modulemap" <<'MODULE'
module VideoStickerDecoder {
    header "VideoStickerDecoder.h"
    export *
}
MODULE
xcrun lipo -create "$WORK/simulator-arm64/libVideoStickerDecoder.a" "$WORK/simulator-x86_64/libVideoStickerDecoder.a" -output "$WORK/simulator/libVideoStickerDecoder.a"
# Only this generated output is replaced; source and cached build files are retained.
if [ -d "$OUT/VideoStickerDecoder.xcframework" ]; then rm -r "$OUT/VideoStickerDecoder.xcframework"; fi
xcodebuild -create-xcframework \
    -library "$WORK/ios-arm64/libVideoStickerDecoder.a" -headers "$WORK/headers" \
    -library "$WORK/simulator/libVideoStickerDecoder.a" -headers "$WORK/headers" \
    -output "$OUT/VideoStickerDecoder.xcframework"
cp "$WORK/sources/libvpx-1.15.2/LICENSE" "$OUT/LICENSE-libvpx.txt"
cp "$WORK/sources/libvpx-1.15.2/PATENTS" "$OUT/PATENTS-libvpx.txt"
cp "$WORK/sources/ffmpeg-8.1.2/COPYING.LGPLv2.1" "$OUT/LICENSE-FFmpeg.txt"
