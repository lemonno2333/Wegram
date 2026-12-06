# OpusBinding

Telegram-iOS's `submodules/OpusBinding` (Ogg/Opus voice-note writer `TGOggOpusWriter` and reader `OggOpusReader`), statically linked with libopus 1.5.1. Wegram uses it in `Wegram/VoiceMessages.swift` to record voice notes in the same format as the official client (48 kHz mono, 20 ms frames, 30 kbit/s) and to decode received voice notes.

Slices: iOS arm64 and iOS Simulator arm64/x86_64, minimum iOS 17.

Rebuild from the repository root with:

```sh
Scripts/build-opus-binding.sh
xcodegen generate
```

The script needs no network access. It reads the binding sources from `Vendor/OpusBinding/Source` and the opus archive from `Vendor/OpusBinding/opus-1.5.1.tar.gz` (SHA-256 `b84610959b8d417b611aa12a22565e0a3732097c6389d19098d844543e340f85`), using the same configure switches as Telegram's `build-opus-bazel.sh`. Intermediate files stay in `build/opus-binding/`.

Licenses: libopus, libogg and libopusfile are BSD-licensed by Xiph.Org (`LICENSE-opus.txt` is bundled as an app resource; the libogg/opusfile notices are in the source headers). The Objective-C wrapper is part of Telegram-iOS, which is GPL; Wegram as a whole is distributed under GPL-3.0 (`LICENSE`).
