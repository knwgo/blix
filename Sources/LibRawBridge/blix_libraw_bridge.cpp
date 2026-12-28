// blix_libraw_bridge.cpp
// MIT License — Copyright (c) 2026 knwgo
//
// Thin C ABI bridge dynamically linked against unmodified libraw_r.dylib
// (LGPL 2.1 / CDDL 1.0). Loaded via dlopen() by BlixCore as a seamless
// fallback RAW decoder when macOS CIRAWFilter does not support a camera body.

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include "libraw/libraw.h"

extern "C" {

typedef struct {
    int32_t width;
    int32_t height;
    int32_t flip;
    int32_t iso;
    double focalLength;
    double aperture;
    double shutterSpeed;
    int64_t timestamp;
    char make[64];
    char model[64];
    char lens[128];
} BlixLibRawMetadata;

typedef struct {
    int32_t isJPEG;
    int32_t width;
    int32_t height;
    int32_t colors;
    int32_t bits;
    int32_t flip;
    uint32_t dataSize;
    uint8_t *data;
} BlixLibRawThumb;

typedef struct {
    int32_t width;
    int32_t height;
    int32_t colors;
    int32_t bits;
    float headroomScale;
    float baselineExposureEV;
    uint32_t dataSize;
    uint8_t *data;
} BlixLibRawLinearImage;

typedef int (*BlixLibRawCancelCheck)(void *context);

static void copyCString(char *dst, size_t dstSize, const char *src) {
    if (!dst || dstSize == 0) return;
    dst[0] = '\0';
    if (!src) return;
    size_t len = std::strlen(src);
    while (len > 0 && (src[len - 1] == ' ' || src[len - 1] == '\t' || src[len - 1] == '\r' || src[len - 1] == '\n')) {
        len--;
    }
    size_t start = 0;
    while (start < len && (src[start] == ' ' || src[start] == '\t')) {
        start++;
    }
    size_t n = std::min(len - start, dstSize - 1);
    if (n > 0) {
        std::memcpy(dst, src + start, n);
    }
    dst[n] = '\0';
}

struct CancelBridge {
    BlixLibRawCancelCheck check;
    void *ctx;
};

static int progressTrampoline(void *data, enum LibRaw_progress /*stage*/, int /*iteration*/, int /*expected*/) {
    if (!data) return 0;
    CancelBridge *cb = static_cast<CancelBridge *>(data);
    if (cb->check && cb->check(cb->ctx) != 0) {
        return 1; // Non-zero triggers LIBRAW_CANCELLED_BY_CALLBACK
    }
    return 0;
}

__attribute__((visibility("default")))
const char *blix_libraw_version(void) {
    return LibRaw::version();
}

__attribute__((visibility("default")))
int blix_libraw_read_metadata(const char *path, BlixLibRawMetadata *outMeta) {
    if (!path || !outMeta) return -1;
    std::memset(outMeta, 0, sizeof(BlixLibRawMetadata));

    try {
        LibRaw raw;
        int rc = raw.open_file(path);
        if (rc != LIBRAW_SUCCESS) return rc;

        raw.adjust_sizes_info_only();

        outMeta->width = static_cast<int32_t>(raw.imgdata.sizes.iwidth);
        outMeta->height = static_cast<int32_t>(raw.imgdata.sizes.iheight);
        outMeta->flip = static_cast<int32_t>(raw.imgdata.sizes.flip);

        float isoVal = raw.imgdata.other.iso_speed;
        if (isoVal <= 0.0f && raw.imgdata.makernotes.common.real_ISO > 0.0f) {
            isoVal = raw.imgdata.makernotes.common.real_ISO;
        }
        outMeta->iso = (isoVal > 0.0f && std::isfinite(isoVal)) ? static_cast<int32_t>(std::lround(isoVal)) : 0;
        outMeta->focalLength = (raw.imgdata.other.focal_len > 0.0f && std::isfinite(raw.imgdata.other.focal_len))
            ? static_cast<double>(raw.imgdata.other.focal_len) : 0.0;
        outMeta->aperture = (raw.imgdata.other.aperture > 0.0f && std::isfinite(raw.imgdata.other.aperture))
            ? static_cast<double>(raw.imgdata.other.aperture) : 0.0;
        outMeta->shutterSpeed = (raw.imgdata.other.shutter > 0.0f && std::isfinite(raw.imgdata.other.shutter))
            ? static_cast<double>(raw.imgdata.other.shutter) : 0.0;
        outMeta->timestamp = static_cast<int64_t>(raw.imgdata.other.timestamp);

        copyCString(outMeta->make, sizeof(outMeta->make), raw.imgdata.idata.make);
        copyCString(outMeta->model, sizeof(outMeta->model), raw.imgdata.idata.model);

        const char *lensStr = raw.imgdata.lens.Lens;
        if (!lensStr || lensStr[0] == '\0') {
            lensStr = raw.imgdata.lens.makernotes.Lens;
        }
        copyCString(outMeta->lens, sizeof(outMeta->lens), lensStr);

        return 0;
    } catch (...) {
        return -2;
    }
}

__attribute__((visibility("default")))
int blix_libraw_extract_thumbnail(const char *path, BlixLibRawThumb *outThumb) {
    if (!path || !outThumb) return -1;
    std::memset(outThumb, 0, sizeof(BlixLibRawThumb));

    try {
        LibRaw raw;
        int rc = raw.open_file(path);
        if (rc != LIBRAW_SUCCESS) return rc;

        rc = raw.unpack_thumb();
        if (rc != LIBRAW_SUCCESS) return rc;

        int errc = 0;
        libraw_processed_image_t *img = raw.dcraw_make_mem_thumb(&errc);
        if (!img || errc != LIBRAW_SUCCESS || img->data_size == 0) {
            if (img) LibRaw::dcraw_clear_mem(img);
            return errc != 0 ? errc : -3;
        }

        if (img->type != LIBRAW_IMAGE_JPEG && img->type != LIBRAW_IMAGE_BITMAP) {
            LibRaw::dcraw_clear_mem(img);
            return -4;
        }

        uint8_t *buf = static_cast<uint8_t *>(std::malloc(img->data_size));
        if (!buf) {
            LibRaw::dcraw_clear_mem(img);
            return -5;
        }
        std::memcpy(buf, img->data, img->data_size);

        outThumb->isJPEG = (img->type == LIBRAW_IMAGE_JPEG) ? 1 : 0;
        outThumb->width = static_cast<int32_t>(img->width);
        outThumb->height = static_cast<int32_t>(img->height);
        outThumb->colors = static_cast<int32_t>(img->colors);
        outThumb->bits = static_cast<int32_t>(img->bits);
        outThumb->flip = static_cast<int32_t>(raw.imgdata.sizes.flip);
        outThumb->dataSize = img->data_size;
        outThumb->data = buf;

        LibRaw::dcraw_clear_mem(img);
        return 0;
    } catch (...) {
        return -2;
    }
}

__attribute__((visibility("default")))
int blix_libraw_decode_linear_rec2020(
    const char *path,
    int maxLongEdge,
    int demosaicQuality,
    int highlightMode,
    int fbddNoiseReduction,
    BlixLibRawCancelCheck cancelCheck,
    void *cancelContext,
    BlixLibRawLinearImage *outImage
) {
    if (!path || !outImage) return -1;
    std::memset(outImage, 0, sizeof(BlixLibRawLinearImage));

    try {
        LibRaw raw;

        CancelBridge cb{cancelCheck, cancelContext};
        if (cancelCheck) {
            raw.set_progress_handler(progressTrampoline, &cb);
        }

        // Configure pure linear wide-gamut Rec.2020 (D65) scene-referred output:
        // - gamm = {1, 1}, output_bps = 16, no_auto_bright = 1, bright = 1.0 -> identity curve
        // - adjust_maximum_thr = 0 -> disables per-photo saturation shrinking so exposure stays rock-steady
        // - output_color = 8 (Rec.2020 D65) preserves >99.9% Display P3 & Adobe RGB without clamping
        // - highlight = 2 (Blend) scales channels by 1/dmax in scale_colors(), keeping ~+1 EV
        //   of unclipped HDR luminance inside 16-bit integer with zero magenta cast.
        //   We return headroomScale = 1/min(pre_mul) so the Metal kernel restores exact linear scale.
        auto &p = raw.imgdata.params;
        p.output_bps = 16;
        p.gamm[0] = 1.0;
        p.gamm[1] = 1.0;
        p.no_auto_bright = 1;
        p.bright = 1.0f;
        p.adjust_maximum_thr = 0.0f;
        p.use_camera_wb = 1;
        p.use_auto_wb = 0;
        p.use_camera_matrix = 1;
        p.output_color = 8; // Rec.2020 D65
        p.user_qual = demosaicQuality;
        p.highlight = highlightMode;
        p.fbdd_noiserd = fbddNoiseReduction;
        p.med_passes = 0;
        p.user_flip = -1; // Respect EXIF orientation

        int rc = raw.open_file(path);
        if (rc != LIBRAW_SUCCESS) return rc;

        // Decide fast half-size demosaic in the same open_file() pass when sensor is >= 2x requested preview edge
        int rawLong = std::max<int>(raw.imgdata.sizes.width, raw.imgdata.sizes.height);
        p.half_size = (maxLongEdge > 0 && maxLongEdge <= 2400 && rawLong >= maxLongEdge * 2) ? 1 : 0;

        rc = raw.unpack();
        if (rc != LIBRAW_SUCCESS) return rc;

        rc = raw.dcraw_process();
        if (rc != LIBRAW_SUCCESS) return rc;

        // Compute exact headroom recovery factor from post-scale_colors() normalized pre_mul
        float headroomScale = 1.0f;
        int nColors = raw.imgdata.idata.colors;
        if (highlightMode >= 1 && nColors >= 3) {
            float minMul = 1.0f;
            bool found = false;
            for (int c = 0; c < 3; ++c) {
                float m = raw.imgdata.color.pre_mul[c];
                if (std::isfinite(m) && m > 0.02f && m <= 1.0001f) {
                    if (!found || m < minMul) {
                        minMul = m;
                        found = true;
                    }
                }
            }
            if (found && minMul > 0.05f && minMul < 1.0f) {
                headroomScale = 1.0f / minMul;
            }
        }

        // Read DNG baseline exposure if present (e.g., Leica/Adobe DNGs with built-in headroom shift)
        float baseEV = 0.0f;
        if (raw.imgdata.idata.dng_version != 0) {
            float dngBase = raw.imgdata.color.dng_levels.baseline_exposure;
            if (std::isfinite(dngBase) && dngBase > -6.0f && dngBase < 6.0f) {
                baseEV = dngBase;
            }
        }

        // Fujifilm DR200/DR400 underexposes the sensor by 1-2 EV to preserve highlight roll-off
        // and expects the RAW developer to lift midtones back up. LibRaw does not apply this shift
        // automatically. Guard with baseEV < 0.75f to avoid double-boosting converted DNGs.
        if (baseEV < 0.75f) {
            const uint16_t devDR = raw.imgdata.makernotes.fuji.DevelopmentDynamicRange;
            const uint16_t autoDR = raw.imgdata.makernotes.fuji.AutoDynamicRange;
            const uint16_t fujiDR = (devDR > 0) ? devDR : autoDR;
            if (fujiDR >= 100) {
                const double drEV = std::log2(static_cast<double>(fujiDR) / 100.0);
                if (std::isfinite(drEV) && drEV > 0.0) {
                    baseEV += static_cast<float>(std::min(drEV, 2.0));
                }
            }
        }

        int errc = 0;
        libraw_processed_image_t *img = raw.dcraw_make_mem_image(&errc);
        if (!img || errc != LIBRAW_SUCCESS || img->type != LIBRAW_IMAGE_BITMAP || img->data_size == 0) {
            if (img) LibRaw::dcraw_clear_mem(img);
            return errc != 0 ? errc : -3;
        }

        uint8_t *buf = static_cast<uint8_t *>(std::malloc(img->data_size));
        if (!buf) {
            LibRaw::dcraw_clear_mem(img);
            return -5;
        }
        std::memcpy(buf, img->data, img->data_size);

        outImage->width = static_cast<int32_t>(img->width);
        outImage->height = static_cast<int32_t>(img->height);
        outImage->colors = static_cast<int32_t>(img->colors);
        outImage->bits = static_cast<int32_t>(img->bits);
        outImage->headroomScale = headroomScale;
        outImage->baselineExposureEV = baseEV;
        outImage->dataSize = img->data_size;
        outImage->data = buf;

        LibRaw::dcraw_clear_mem(img);
        return 0;
    } catch (...) {
        return -2;
    }
}

__attribute__((visibility("default")))
void blix_libraw_free(void *ptr) {
    if (ptr) {
        std::free(ptr);
    }
}

} // extern "C"
