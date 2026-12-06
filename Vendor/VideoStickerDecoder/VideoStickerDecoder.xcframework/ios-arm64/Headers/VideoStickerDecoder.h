#ifndef VideoStickerDecoder_h
#define VideoStickerDecoder_h
#include <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>

typedef struct WGStickerDecoder WGStickerDecoder;
WGStickerDecoder *WGStickerDecoderCreate(const char *path, int maxDimension);
void WGStickerDecoderDestroy(WGStickerDecoder *decoder);
CGImageRef WGStickerDecoderCopyFrame(WGStickerDecoder *decoder, double *timestamp) CF_RETURNS_RETAINED;
bool WGStickerDecoderRewind(WGStickerDecoder *decoder);
double WGStickerDecoderFrameDuration(WGStickerDecoder *decoder);
double WGStickerDecoderDuration(WGStickerDecoder *decoder);
#endif
