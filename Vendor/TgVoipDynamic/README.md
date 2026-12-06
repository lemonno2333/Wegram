# TgVoipFramework

Wegram links and embeds the bundled dynamic framework (iOS arm64 and Simulator arm64). Its isolated crypto/media symbols prevent collisions with TDLib. Do not link the original static TgVoip archive into the app.

The public export contains the prebuilt dynamic library only. The large original static archives, build cache, and dSYM are excluded. Ordinary app builds require none of those files.

`Scripts/build-tgvoip-dynamic.sh` is an optional relinking tool; it requires an independently supplied `Vendor/TgVoip/TgVoipFramework.xcframework`. It is not a complete source build. The archive helper warns and continues when the optional matching dSYM is absent.

Source provenance, third-party notices, and reproducible source builds for this inherited binary remain incomplete. See [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).
