#ifndef FS_SKELETAL_STOCK_TRACKS_H
#define FS_SKELETAL_STOCK_TRACKS_H

#include <float.h>
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

// MARK: - Borrowed SKL1 view

typedef struct {
    const uint8_t *bytes;
    uint32_t jointCount, frameCount, framesPerSecond;
} SkeletalStockTracks;

typedef struct {
    uint32_t firstFrame, secondFrame;
    double fraction;
} SkeletalStockTracksFrame;

#ifdef __cplusplus
#define FS_SKL_STATIC_ASSERT static_assert
#else
#define FS_SKL_STATIC_ASSERT _Static_assert
#endif
FS_SKL_STATIC_ASSERT(sizeof(float) == 4 && FLT_RADIX == 2 && FLT_MANT_DIG == 24 &&
                     FLT_MAX_EXP == 128, "SKL1 requires binary32 floats");
#undef FS_SKL_STATIC_ASSERT

#define FS_SKL_CONSTANT UINT32_C(0x80000000)
#define FS_SKL_OFFSET UINT32_C(0x7fffffff)

static inline uint32_t SkeletalStockTracksReadU32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 |
           (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static inline float SkeletalStockTracksReadFloat(const uint8_t *p) {
    uint32_t bits = SkeletalStockTracksReadU32(p);
    float value;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static inline const uint8_t *SkeletalStockTracksDescriptor(const uint8_t *bytes, uint32_t joint) {
    return bytes + 64 + 16 * joint;
}

static inline bool SkeletalStockTracksValidateTrack(const uint8_t *bytes, size_t byteLength,
                                                     uint32_t encodedOffset, uint32_t frames,
                                                     unsigned components, size_t *cursor) {
    uint32_t count = (encodedOffset & FS_SKL_CONSTANT) ? 1 : frames;
    size_t trackBytes = (size_t)count * components * 4;
    if ((encodedOffset & FS_SKL_OFFSET) != *cursor || trackBytes > byteLength - *cursor) return false;

    const uint8_t *sample = bytes + *cursor;
    for (uint32_t frame = 0; frame < count; ++frame) {
        double normSquared = 0;
        for (unsigned component = 0; component < components; ++component, sample += 4) {
            double value = SkeletalStockTracksReadFloat(sample);
            if (!isfinite(value)) return false;
            normSquared += value * value;
        }
        // Allow float32 source rounding while rejecting degenerate or non-unit rotations.
        if (components == 4 && fabs(normSquared - 1) > 1e-4) return false;
    }
    *cursor += trackBytes;
    return true;
}

// The caller owns the buffer and keeps it immutable for the lifetime of the view.
// The optional expectedSourceDigest is a trusted 32-byte pin for the source archive.
static inline bool SkeletalStockTracksOpen(SkeletalStockTracks *out, const void *buffer,
                                            size_t length, const uint8_t expectedSourceDigest[32]) {
    if (!out) return false;
    const SkeletalStockTracks empty = {NULL, 0, 0, 0};
    *out = empty;
    const uint8_t *bytes = (const uint8_t *)buffer;
    if (!bytes || length < 64 || length > FS_SKL_OFFSET || memcmp(bytes, "SKL1", 4) != 0 ||
        SkeletalStockTracksReadU32(bytes + 4) != length ||
        SkeletalStockTracksReadU32(bytes + 28) != 0 ||
        (expectedSourceDigest && memcmp(bytes + 32, expectedSourceDigest, 32) != 0)) return false;

    uint32_t joints = SkeletalStockTracksReadU32(bytes + 8);
    uint32_t frames = SkeletalStockTracksReadU32(bytes + 12);
    uint32_t fps = SkeletalStockTracksReadU32(bytes + 16);
    uint32_t namesOffset = SkeletalStockTracksReadU32(bytes + 20);
    uint32_t samplesOffset = SkeletalStockTracksReadU32(bytes + 24);
    if (joints < 1 || joints > 512 || frames < 2 || frames > 4096 || fps < 1 || fps > 1000 ||
        namesOffset != 64 + joints * 16 || samplesOffset <= namesOffset ||
        samplesOffset >= length || samplesOffset % 4 != 0) return false;

    size_t nameCursor = namesOffset;
    for (uint32_t joint = 0; joint < joints; ++joint) {
        const uint8_t *descriptor = SkeletalStockTracksDescriptor(bytes, joint);
        uint32_t pathOffset = SkeletalStockTracksReadU32(descriptor);
        uint32_t parent = SkeletalStockTracksReadU32(descriptor + 4);
        if (pathOffset != nameCursor) return false;

        bool emptyComponent = true;
        size_t lastSlash = 0;
        while (nameCursor < samplesOffset && bytes[nameCursor] != 0) {
            unsigned c = bytes[nameCursor];
            if (c < 0x20 || c > 0x7e || (c == '/' && emptyComponent)) return false;
            emptyComponent = c == '/';
            if (emptyComponent) lastSlash = nameCursor;
            ++nameCursor;
        }
        if (emptyComponent || nameCursor == samplesOffset) return false;
        ++nameCursor;

        if (lastSlash == 0) {
            if (parent != UINT32_MAX) return false;
        } else {
            if (parent >= joint) return false;
            uint32_t parentPath = SkeletalStockTracksReadU32(SkeletalStockTracksDescriptor(bytes, parent));
            size_t prefixLength = lastSlash - pathOffset;
            if (strncmp((const char *)bytes + parentPath, (const char *)bytes + pathOffset, prefixLength) != 0 ||
                bytes[parentPath + prefixLength] != 0) return false;
        }
        for (uint32_t previous = 0; previous < joint; ++previous) {
            uint32_t previousPath = SkeletalStockTracksReadU32(SkeletalStockTracksDescriptor(bytes, previous));
            if (strcmp((const char *)bytes + previousPath, (const char *)bytes + pathOffset) == 0) return false;
        }
    }

    size_t alignedNameEnd = (nameCursor + 3) & ~(size_t)3;
    if (alignedNameEnd != samplesOffset) return false;
    for (; nameCursor < samplesOffset; ++nameCursor) {
        if (bytes[nameCursor] != 0) return false;
    }

    size_t sampleCursor = samplesOffset;
    for (uint32_t joint = 0; joint < joints; ++joint) {
        const uint8_t *descriptor = SkeletalStockTracksDescriptor(bytes, joint);
        if (!SkeletalStockTracksValidateTrack(bytes, length, SkeletalStockTracksReadU32(descriptor + 8),
                                               frames, 3, &sampleCursor) ||
            !SkeletalStockTracksValidateTrack(bytes, length, SkeletalStockTracksReadU32(descriptor + 12),
                                               frames, 4, &sampleCursor)) return false;
    }
    if (sampleCursor != length) return false;

    const SkeletalStockTracks validated = {bytes, joints, frames, fps};
    *out = validated;
    return true;
}

static inline const char *SkeletalStockTracksJointPath(const SkeletalStockTracks *clip, uint32_t joint) {
    if (!clip || joint >= clip->jointCount) return NULL;
    uint32_t offset = SkeletalStockTracksReadU32(SkeletalStockTracksDescriptor(clip->bytes, joint));
    return (const char *)clip->bytes + offset;
}

static inline uint32_t SkeletalStockTracksJointParent(const SkeletalStockTracks *clip, uint32_t joint) {
    if (!clip || joint >= clip->jointCount) return UINT32_MAX;
    return SkeletalStockTracksReadU32(SkeletalStockTracksDescriptor(clip->bytes, joint) + 4);
}

static inline double SkeletalStockTracksDuration(const SkeletalStockTracks *clip) {
    if (!clip || !clip->bytes) return 0;
    return (clip->frameCount - 1) / (double)clip->framesPerSecond;
}

// MARK: - Track sampling

// Negative elapsed clamps to zero. Looping samples [0, duration), including the wrap to zero.
static inline bool SkeletalStockTracksPrepareFrame(const SkeletalStockTracks *clip, double timeSeconds,
                                                    bool loop, SkeletalStockTracksFrame *out) {
    if (!clip || !clip->bytes || !out || !isfinite(timeSeconds)) return false;
    double duration = SkeletalStockTracksDuration(clip);
    double time = fmax(0, timeSeconds);
    if (time >= duration) {
        if (!loop) {
            uint32_t last = clip->frameCount - 1;
            const SkeletalStockTracksFrame end = {last, last, 0};
            *out = end;
            return true;
        }
        time = fmod(time, duration);
    }

    double frame = time * clip->framesPerSecond;
    uint32_t nearest = (uint32_t)(frame + 0.5);
    // Comparing in seconds preserves exact source keys even if multiplication rounded.
    if (time == nearest / (double)clip->framesPerSecond || frame >= clip->frameCount - 1) {
        const SkeletalStockTracksFrame key = {nearest, nearest, 0};
        *out = key;
        return true;
    }
    uint32_t first = (uint32_t)frame;
    const SkeletalStockTracksFrame interval = {first, first + 1, frame - first};
    *out = interval;
    return true;
}

static inline void SkeletalStockTracksReadSample(const uint8_t *bytes, uint32_t trackOffset,
                                                  uint32_t frame, unsigned components, float *out) {
    if (trackOffset & FS_SKL_CONSTANT) frame = 0;
    const uint8_t *sample = bytes + (trackOffset & FS_SKL_OFFSET) + (size_t)frame * components * 4;
    for (unsigned component = 0; component < components; ++component) {
        out[component] = SkeletalStockTracksReadFloat(sample + component * 4);
    }
}

static inline void SkeletalStockTracksInterpolateRotation(float a[4], const float b[4], double fraction) {
    double dot = 0;
    for (unsigned c = 0; c < 4; ++c) dot += (double)a[c] * b[c];
    double sign = dot < 0 ? -1 : 1;
    dot = fabs(dot);
    double weightA = 1 - fraction;
    double weightB = fraction;
    if (dot < 0.9995) {
        double angle = acos(dot);
        double denominator = sin(angle);
        weightA = sin(weightA * angle) / denominator;
        weightB = sin(weightB * angle) / denominator;
    }
    double normSquared = 0;
    double mixed[4];
    for (unsigned c = 0; c < 4; ++c) {
        mixed[c] = weightA * a[c] + sign * weightB * b[c];
        normSquared += mixed[c] * mixed[c];
    }
    double inverseNorm = 1 / sqrt(normSquared);
    for (unsigned c = 0; c < 4; ++c) a[c] = (float)(mixed[c] * inverseNorm);
}

// Output is local translation XYZ and local quaternion XYZW. Use a frame prepared for this clip.
static inline bool SkeletalStockTracksSampleFrame(const SkeletalStockTracks *clip,
                                                   const SkeletalStockTracksFrame *frame, uint32_t joint,
                                                   float translation[3], float rotation[4]) {
    if (!clip || !frame || joint >= clip->jointCount || !translation || !rotation ||
        frame->firstFrame >= clip->frameCount || frame->secondFrame >= clip->frameCount ||
        !(frame->fraction >= 0 && frame->fraction <= 1)) return false;
    const uint8_t *descriptor = SkeletalStockTracksDescriptor(clip->bytes, joint);
    uint32_t translationOffset = SkeletalStockTracksReadU32(descriptor + 8);
    uint32_t rotationOffset = SkeletalStockTracksReadU32(descriptor + 12);
    uint32_t first = frame->fraction == 1 ? frame->secondFrame : frame->firstFrame;
    SkeletalStockTracksReadSample(clip->bytes, translationOffset, first, 3, translation);
    SkeletalStockTracksReadSample(clip->bytes, rotationOffset, first, 4, rotation);
    if (first == frame->secondFrame || frame->fraction == 0) return true;

    if (!(translationOffset & FS_SKL_CONSTANT)) {
        float next[3];
        SkeletalStockTracksReadSample(clip->bytes, translationOffset, frame->secondFrame, 3, next);
        for (unsigned c = 0; c < 3; ++c) {
            translation[c] = (float)((1 - frame->fraction) * translation[c] + frame->fraction * next[c]);
        }
    }
    if (!(rotationOffset & FS_SKL_CONSTANT)) {
        float next[4];
        SkeletalStockTracksReadSample(clip->bytes, rotationOffset, frame->secondFrame, 4, next);
        SkeletalStockTracksInterpolateRotation(rotation, next, frame->fraction);
    }
    return true;
}

static inline bool SkeletalStockTracksSample(const SkeletalStockTracks *clip, uint32_t joint,
                                              double timeSeconds, bool loop,
                                              float translation[3], float rotation[4]) {
    SkeletalStockTracksFrame frame;
    return SkeletalStockTracksPrepareFrame(clip, timeSeconds, loop, &frame) &&
           SkeletalStockTracksSampleFrame(clip, &frame, joint, translation, rotation);
}

#undef FS_SKL_CONSTANT
#undef FS_SKL_OFFSET
#endif
