#include "VideoStickerDecoder.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>
#include <math.h>
#include <stdlib.h>

struct WGStickerDecoder {
    AVFormatContext *format;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    struct SwsContext *scaler;
    int stream, maxDimension;
    bool draining, failed;
    double frameDuration, duration, nextTimestamp;
};

void WGStickerDecoderDestroy(WGStickerDecoder *d) {
    if (!d) return;
    sws_freeContext(d->scaler);
    av_frame_free(&d->frame);
    av_packet_free(&d->packet);
    avcodec_free_context(&d->codec);
    avformat_close_input(&d->format);
    free(d);
}

WGStickerDecoder *WGStickerDecoderCreate(const char *path, int maxDimension) {
    if (!path || maxDimension < 1 || maxDimension > 512) return NULL;
    WGStickerDecoder *d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->maxDimension = maxDimension;
    d->format = avformat_alloc_context();
    if (!d->format) goto fail;
    d->format->max_streams = 4;
    AVDictionary *options = NULL;
    av_dict_set(&options, "protocol_whitelist", "file", 0);
    int opened = avformat_open_input(&d->format, path, av_find_input_format("matroska"), &options);
    av_dict_free(&options);
    if (opened < 0 || avformat_find_stream_info(d->format, NULL) < 0) goto fail;
    d->stream = av_find_best_stream(d->format, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    if (d->stream < 0) goto fail;
    AVStream *stream = d->format->streams[d->stream];
    AVCodecParameters *params = stream->codecpar;
    if (params->codec_id != AV_CODEC_ID_VP9 || params->width < 1 || params->height < 1 ||
        params->width > 512 || params->height > 512) goto fail;
    const AVCodec *codec = avcodec_find_decoder_by_name("libvpx-vp9");
    if (!codec) goto fail;
    d->codec = avcodec_alloc_context3(codec);
    if (!d->codec || avcodec_parameters_to_context(d->codec, params) < 0) goto fail;
    d->codec->thread_count = 1;
    d->codec->max_pixels = 512 * 512;
    if (avcodec_open2(d->codec, codec, NULL) < 0) goto fail;
    d->frame = av_frame_alloc();
    d->packet = av_packet_alloc();
    if (!d->frame || !d->packet) goto fail;
    double fps = av_q2d(av_guess_frame_rate(d->format, stream, NULL));
    d->frameDuration = isfinite(fps) && fps > 0 ? 1.0 / fmin(fps, 60) : 1.0 / 30;
    d->duration = d->format->duration > 0 ? (double)d->format->duration / AV_TIME_BASE : 0;
    return d;
fail:
    WGStickerDecoderDestroy(d);
    return NULL;
}

static void releasePixels(void *info, const void *data, size_t size) { free((void *)data); }

CGImageRef WGStickerDecoderCopyFrame(WGStickerDecoder *d, double *timestamp) {
    if (!d || d->failed) return NULL;
    for (;;) {
        int result = avcodec_receive_frame(d->codec, d->frame);
        if (result == 0) break;
        if (result != AVERROR(EAGAIN) || d->draining) {
            if (result != AVERROR_EOF) d->failed = true;
            return NULL;
        }
        do {
            av_packet_unref(d->packet);
            result = av_read_frame(d->format, d->packet);
        } while (result >= 0 && d->packet->stream_index != d->stream);
        if (result < 0) {
            if (result != AVERROR_EOF) { d->failed = true; return NULL; }
            d->draining = true;
            result = avcodec_send_packet(d->codec, NULL);
        } else {
            result = avcodec_send_packet(d->codec, d->packet);
        }
        av_packet_unref(d->packet);
        if (result < 0 && result != AVERROR_EOF) { d->failed = true; return NULL; }
    }
    AVFrame *frame = d->frame;
    if (frame->width < 1 || frame->height < 1 || frame->width > 512 || frame->height > 512) {
        d->failed = true;
        return NULL;
    }
    double scale = fmin(1, (double)d->maxDimension / fmax(frame->width, frame->height));
    int width = fmax(1, lround(frame->width * scale));
    int height = fmax(1, lround(frame->height * scale));
    int stride = width * 4;
    uint8_t *pixels = malloc((size_t)stride * height);
    if (!pixels) { d->failed = true; return NULL; }
    d->scaler = sws_getCachedContext(d->scaler, frame->width, frame->height, frame->format,
                                    width, height, AV_PIX_FMT_RGBA, SWS_BILINEAR, NULL, NULL, NULL);
    if (!d->scaler) { free(pixels); d->failed = true; return NULL; }
    uint8_t *dest[] = { pixels, NULL, NULL, NULL };
    int strides[] = { stride, 0, 0, 0 };
    if (sws_scale(d->scaler, (const uint8_t *const *)frame->data, frame->linesize,
                  0, frame->height, dest, strides) != height) {
        free(pixels); d->failed = true; return NULL;
    }
    // Core Graphics expects premultiplied RGB; WebM carries a separate straight alpha plane.
    for (size_t i = 0; i < (size_t)stride * height; i += 4) {
        unsigned alpha = pixels[i + 3];
        for (int c = 0; c < 3; c++) pixels[i + c] = (pixels[i + c] * alpha + 127) / 255;
    }
    double pts = frame->best_effort_timestamp == AV_NOPTS_VALUE ? d->nextTimestamp :
        frame->best_effort_timestamp * av_q2d(d->format->streams[d->stream]->time_base);
    if (!isfinite(pts) || pts < 0 || pts > 10) { free(pixels); d->failed = true; return NULL; }
    if (timestamp) *timestamp = pts;
    d->nextTimestamp = pts + d->frameDuration;
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, (size_t)stride * height, releasePixels);
    if (!provider) { free(pixels); d->failed = true; return NULL; }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGImageRef image = CGImageCreate(width, height, 8, 32, stride, colorSpace,
                                    kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast,
                                    provider, NULL, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(colorSpace);
    CGDataProviderRelease(provider);
    av_frame_unref(frame);
    return image;
}

bool WGStickerDecoderRewind(WGStickerDecoder *d) {
    if (!d || d->failed || av_seek_frame(d->format, d->stream, 0, AVSEEK_FLAG_BACKWARD) < 0) return false;
    avcodec_flush_buffers(d->codec);
    d->draining = false;
    d->nextTimestamp = 0;
    return true;
}

double WGStickerDecoderFrameDuration(WGStickerDecoder *d) { return d->frameDuration; }
double WGStickerDecoderDuration(WGStickerDecoder *d) { return d->duration; }
