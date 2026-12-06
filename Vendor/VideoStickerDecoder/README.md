# Video sticker decoder

A static, offline WebM/VP9 decoder used by `Wegram/StickerMedia.swift`.
It uses FFmpeg's Matroska demuxer, libvpx VP9 decoder (including the separate
alpha stream), and libswscale. No network access, encoders, or GPL components
are enabled in this build. Frames are scaled before being returned as
premultiplied RGBA Core Graphics images; playback retains only the current frame
and the next frame, rather than decoding the whole sticker into memory.

Included slices: iOS arm64 and iOS Simulator arm64/x86_64, minimum iOS 17.

Rebuild from the repository root with:

```sh
Scripts/build-video-sticker-decoder.sh
xcodegen generate
```

The script downloads pinned official source archives, verifies SHA-256 checksums,
and retains downloaded sources and build configuration in `build/video-sticker/`.
The wrapper's complete source and public header are in `Sources/VideoStickerDecoder/`.
The bundled `.xcframework` permits ordinary app builds without rebuilding C libraries.

- FFmpeg 8.1.2, LGPL 2.1 or later: https://ffmpeg.org/releases/ffmpeg-8.1.2.tar.xz
  SHA-256: `464beb5e7bf0c311e68b45ae2f04e9cc2af88851abb4082231742a74d97b524c`
- libvpx 1.15.2, BSD license and patent grant:
  https://github.com/webmproject/libvpx/archive/refs/tags/v1.15.2.tar.gz
  SHA-256: `26fcd3db88045dee380e581862a6ef106f49b74b6396ee95c2993a260b4636aa`

License texts and the libvpx patent grant accompany the library and are copied
into the app's resources. Preserve these notices and the corresponding library
sources/build instructions when distributing the app under its license.

TGS/Lottie playback remains outside this decoder; it uses the downloaded thumbnail.
