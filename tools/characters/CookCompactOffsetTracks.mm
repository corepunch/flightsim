// Offline owner-local schema-2 -> schema-3 cooker. Runtime formats and
// private source are separate: validate the source pins, encode candidate
// rigid tracks, then choose the smallest packet meeting the explicit
// all-profile stock skinning bound against the authored native sampler.
// This native worker is invoked by cook_compact_character_pack.py; only
// that wrapper installs a derived pack after verifying its complete pin set.
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <mach/mach.h>
#import <simd/simd.h>
#import "SkeletalCharacterMotion.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <vector>
#include <string>
#include <stdio.h>
#include <time.h>

#define REQUIRE(c, msg)                                                                                      \
    do {                                                                                                     \
        if (!(c)) {                                                                                          \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, msg);                                    \
            abort();                                                                                         \
        }                                                                                                    \
    } while (0)
@interface SkeletalOffsetRig (CompactAuditReference)
- (NSData *)localTransforms:(NSData *)world;
- (NSData *)interpolateLocals:(NSData *)a toward:(NSData *)b fraction:(double)t;
@end
struct LocalKey {
    simd_quatd rotation;
    simd_double3 translation;
};
struct Influence {
    uint32_t bone;
    float weight, x, y, z, nx, ny, nz;
};
static_assert(sizeof(Influence) == 32, "Original local offset skin record");
static LocalKey LocalAt(NSData *data, size_t bone) {
    LocalKey v;
    memcpy(&v, (const uint8_t *)data.bytes + bone * sizeof(v), sizeof(v));
    return v;
}
static simd_double4x4 WorldAt(NSData *data, size_t bone) {
    simd_double4x4 v;
    memcpy(&v, (const uint8_t *)data.bytes + bone * sizeof(v), sizeof(v));
    return v;
}
static simd_double3 D3(simd_float3 v) {
    return (simd_double3){v.x, v.y, v.z};
}
static double Angular(simd_quatd a, simd_quatd b) {
    double dot =
        std::min(1.0, std::max(0.0, std::abs(simd_dot(simd_normalize(a).vector, simd_normalize(b).vector))));
    return 2 * std::acos(dot);
}
static simd_double4 Canonical(simd_quatd q) {
    simd_double4 v = simd_normalize(q).vector;
    size_t largest = 0;
    for (size_t i = 1; i < 4; i++)
        if (std::abs(v[i]) > std::abs(v[largest]))
            largest = i;
    return v[largest] < 0 ? -v : v;
}
static double AngleBetween(simd_double3 a, simd_double3 b) {
    double len = simd_length(a) * simd_length(b);
    return len > 1e-18 ? std::acos(std::max(-1.0, std::min(1.0, simd_dot(a, b) / len))) : 0;
}
constexpr double kInvSqrt2 = 0.707106781186547524400844362104849;
struct SmallestThreeRaw {
    uint8_t omitted;
    double values[3];
};
struct SmallestThree {
    uint8_t omitted;
    int16_t values[3];
};
static SmallestThreeRaw RawQuat(simd_quatd q) {
    simd_double4 v = simd_normalize(q).vector;
    int largest = 0;
    for (int i = 1; i < 4; i++)
        if (std::abs(v[i]) > std::abs(v[largest]))
            largest = i;
    if (v[largest] < 0)
        v = -v;
    SmallestThreeRaw out = {(uint8_t)largest, {0, 0, 0}};
    int k = 0;
    for (int i = 0; i < 4; i++)
        if (i != largest)
            out.values[k++] = v[i];
    return out;
}
static SmallestThree EncodeQuat(simd_quatd q, int precision) {
    SmallestThreeRaw raw = RawQuat(q);
    double limit = precision == 8 ? 127 : 32767;
    SmallestThree out = {raw.omitted, {0, 0, 0}};
    for (int k = 0; k < 3; k++)
        out.values[k] = (int16_t)std::llround(std::clamp(raw.values[k] / kInvSqrt2, -1., 1.) * limit);
    return out;
}
static simd_quatd RestoreQuat(uint8_t omitted, const double *values) {
    simd_double4 v = {0, 0, 0, 0};
    int k = 0;
    double sum = 0;
    for (int i = 0; i < 4; i++)
        if (i != omitted) {
            v[i] = values[k++];
            sum += v[i] * v[i];
        }
    v[omitted] = std::sqrt(std::max(0., 1. - sum));
    simd_quatd q;
    q.vector = simd_normalize(v);
    return q;
}
static simd_quatd DecodeQuat(SmallestThree q, int precision) {
    double inv = kInvSqrt2 / (precision == 8 ? 127. : 32767.);
    double values[3];
    for (int c = 0; c < 3; c++)
        values[c] = q.values[c] * inv;
    return RestoreQuat(q.omitted, values);
}
// Mode 80 is not an 80-bit key: it means signed eight-bit components
// quantized within the actual track's per-omitted-index source range.
constexpr int kRange8 = 80;
// Wire encoding: one flag byte per track; FP32 base XYZ and an extent for
// each varying translation component; constant quaternion is four floats
// once, dynamic quaternions 3 signed 8- or16-bit values plus packed 2-bit
// omitted indices; uint16 varying translation samples. Uniform sample time
// and clip metadata remain existing authored values, not duplicated per key.
struct Track {
    uint32_t indexOffset = 0, rotationOffset = 0, rotationRangeOffset = 0;
    uint32_t translationOffset[3] = {};
    float base[3] = {}, extent[3] = {};
    uint8_t flags = 0;
};
struct PackedClip {
    uint16_t bones = 0, frames = 0;
    std::vector<uint8_t> bytes;
    std::vector<Track> tracks;
    size_t constantRotations = 0, constantTranslationAxes = 0, dynamic8 = 0, dynamic16 = 0, dynamicRange8 = 0;
};
static void Write16(std::vector<uint8_t> &data, uint16_t value) {
    data.push_back(value & 0xff);
    data.push_back(value >> 8);
}
static uint16_t Read16(const std::vector<uint8_t> &data, size_t offset) {
    REQUIRE(offset + 2 <= data.size(), "Packed 16-bit read out of range");
    return uint16_t(data[offset]) | uint16_t(data[offset + 1]) << 8;
}
static void Write32(std::vector<uint8_t> &data, float value) {
    uint32_t bits;
    memcpy(&bits, &value, 4);
    for (size_t i = 0; i < 4; i++)
        data.push_back((bits >> (8 * i)) & 0xff);
}
static float Read32(const std::vector<uint8_t> &data, size_t offset) {
    REQUIRE(offset + 4 <= data.size(), "Packed 32-bit read out of range");
    uint32_t bits = 0;
    for (size_t i = 0; i < 4; i++)
        bits |= uint32_t(data[offset + i]) << (8 * i);
    float v;
    memcpy(&v, &bits, 4);
    return v;
}
static bool SameRotation(simd_quatd a, simd_quatd b) {
    simd_double4 x = Canonical(a), y = Canonical(b);
    return simd_length(x - y) <= 1e-12 || simd_length(x + y) <= 1e-12;
}
static float LowerFloat(double x) {
    float f = (float)x;
    return double(f) > x ? std::nextafter(f, -std::numeric_limits<float>::infinity()) : f;
}
static float UpperExtent(double maxValue, float base) {
    float e = (float)(maxValue - double(base));
    return double(base) + double(e) < maxValue ? std::nextafter(e, std::numeric_limits<float>::infinity())
                                               : e;
}
static void Parse(PackedClip &out) {
    REQUIRE(out.bytes.size() >= 8 && !memcmp(out.bytes.data(), "CPK1", 4), "Bad compact header");
    out.bones = Read16(out.bytes, 4);
    out.frames = Read16(out.bytes, 6);
    REQUIRE(out.bones && out.bones <= 512 && out.frames && out.frames <= 4096, "Bad compact dimensions");
    out.tracks.clear();
    out.tracks.reserve(out.bones);
    out.constantRotations = out.constantTranslationAxes = out.dynamic8 = out.dynamic16 = out.dynamicRange8 =
        0;
    size_t at = 8;
    for (size_t b = 0; b < out.bones; b++) {
        Track t;
        REQUIRE(at < out.bytes.size(), "Missing track header");
        t.flags = out.bytes[at++];
        REQUIRE(!(t.flags & ~63) && !((t.flags & 1) && (t.flags & 32)), "Unknown/conflicting track flags");
        for (int c = 0; c < 3; c++) {
            t.base[c] = Read32(out.bytes, at);
            at += 4;
            REQUIRE(std::isfinite(t.base[c]), "Nonfinite translation base");
        }
        for (int c = 0; c < 3; c++) {
            if (t.flags & (4 << c)) {
                t.extent[c] = Read32(out.bytes, at);
                at += 4;
                REQUIRE(std::isfinite(t.extent[c]) && t.extent[c] > 0, "Bad translation extent");
            } else
                out.constantTranslationAxes++;
        }
        if (t.flags & 2) {
            REQUIRE(!(t.flags & 32), "Constant track has no rotation range header");
            out.constantRotations++;
            t.rotationOffset = (uint32_t)at;
            at += 16;
        } else {
            if (t.flags & 32) {
                out.dynamicRange8++;
                t.rotationRangeOffset = (uint32_t)at;
                REQUIRE(at < out.bytes.size(), "Missing rotation range mask");
                uint8_t mask = out.bytes[at++];
                REQUIRE(mask && !(mask & ~15), "Bad rotation range mask");
                for (int g = 0; g < 4; g++)
                    if (mask & (1 << g)) {
                        for (int i = 0; i < 3; i++) {
                            float v = Read32(out.bytes, at);
                            at += 4;
                            REQUIRE(std::isfinite(v), "Invalid quaternion range base");
                        }
                        for (int i = 0; i < 3; i++) {
                            float v = Read32(out.bytes, at);
                            at += 4;
                            REQUIRE(std::isfinite(v) && v >= 0, "Invalid quaternion range extent");
                        }
                    }
            } else if (t.flags & 1)
                out.dynamic16++;
            else
                out.dynamic8++;
            t.indexOffset = (uint32_t)at;
            at += (out.frames + 3) / 4;
            t.rotationOffset = (uint32_t)at;
            at += size_t(out.frames) * 3 * ((t.flags & 1) ? 2 : 1);
        }
        for (int c = 0; c < 3; c++)
            if (t.flags & (4 << c)) {
                t.translationOffset[c] = (uint32_t)at;
                at += size_t(out.frames) * 2;
            }
        REQUIRE(at <= out.bytes.size(), "Truncated compact track");
        out.tracks.push_back(t);
    }
    REQUIRE(at == out.bytes.size(), "Unexpected trailing compact bytes");
}
static PackedClip Encode(NSArray<NSData *> *locals, size_t bones, const std::vector<int> &bits) {
    REQUIRE(bones > 0 && bones <= 512 && locals.count > 0 && locals.count <= 4096 && bits.size() == bones,
            "Invalid clip dimensions");
    PackedClip out;
    out.bones = bones;
    out.frames = locals.count;
    out.tracks.resize(bones);
    out.bytes.insert(out.bytes.end(), {'C', 'P', 'K', '1'});
    Write16(out.bytes, out.bones);
    Write16(out.bytes, out.frames);
    for (size_t b = 0; b < bones; b++) {
        Track t;
        LocalKey first = LocalAt(locals[0], b);
        bool rotationConstant = true;
        double lo[3], hi[3];
        for (int c = 0; c < 3; c++)
            lo[c] = hi[c] = first.translation[c];
        for (NSData *frame in locals) {
            LocalKey k = LocalAt(frame, b);
            rotationConstant &= SameRotation(first.rotation, k.rotation);
            for (int c = 0; c < 3; c++) {
                lo[c] = std::min(lo[c], k.translation[c]);
                hi[c] = std::max(hi[c], k.translation[c]);
            }
        }
        REQUIRE(bits[b] == 8 || bits[b] == 16 || bits[b] == kRange8, "Invalid rotation format");
        t.flags = (bits[b] == 16 ? 1 : 0) | (rotationConstant ? 2 : 0) |
                  (!rotationConstant && bits[b] == kRange8 ? 32 : 0);
        for (int c = 0; c < 3; c++) {
            bool varying = hi[c] - lo[c] > 1e-9;
            if (varying) {
                t.flags |= 4 << c;
                t.base[c] = LowerFloat(lo[c]);
                t.extent[c] = UpperExtent(hi[c], t.base[c]);
                REQUIRE(t.extent[c] > 0, "Invalid varying translation extent");
            } else {
                t.base[c] = (float)first.translation[c];
                out.constantTranslationAxes++;
            }
        }
        out.bytes.push_back(t.flags);
        for (int c = 0; c < 3; c++)
            Write32(out.bytes, t.base[c]);
        for (int c = 0; c < 3; c++)
            if (t.flags & (4 << c))
                Write32(out.bytes, t.extent[c]);
        if (rotationConstant) {
            out.constantRotations++;
            t.rotationOffset = (uint32_t)out.bytes.size();
            simd_double4 q = Canonical(first.rotation);
            for (int c = 0; c < 4; c++)
                Write32(out.bytes, (float)q[c]);
        } else {
            float rangeBase[4][3]{}, rangeExtent[4][3]{};
            uint8_t mask = 0;
            if (bits[b] == kRange8) {
                double lo[4][3], hi[4][3];
                for (int g = 0; g < 4; g++)
                    for (int k = 0; k < 3; k++) {
                        lo[g][k] = INFINITY;
                        hi[g][k] = -INFINITY;
                    }
                for (NSData *f in locals) {
                    SmallestThreeRaw q = RawQuat(LocalAt(f, b).rotation);
                    mask |= 1 << q.omitted;
                    for (int k = 0; k < 3; k++) {
                        lo[q.omitted][k] = std::min(lo[q.omitted][k], q.values[k]);
                        hi[q.omitted][k] = std::max(hi[q.omitted][k], q.values[k]);
                    }
                }
                t.rotationRangeOffset = (uint32_t)out.bytes.size();
                out.bytes.push_back(mask);
                for (int g = 0; g < 4; g++)
                    if (mask & (1 << g)) {
                        for (int k = 0; k < 3; k++) {
                            rangeBase[g][k] = LowerFloat(lo[g][k]);
                            Write32(out.bytes, rangeBase[g][k]);
                        }
                        for (int k = 0; k < 3; k++) {
                            rangeExtent[g][k] =
                                hi[g][k] - lo[g][k] > 1e-12 ? UpperExtent(hi[g][k], rangeBase[g][k]) : 0;
                            Write32(out.bytes, rangeExtent[g][k]);
                        }
                    }
                out.dynamicRange8++;
            } else if (bits[b] == 8)
                out.dynamic8++;
            else
                out.dynamic16++;
            t.indexOffset = (uint32_t)out.bytes.size();
            out.bytes.resize(out.bytes.size() + (out.frames + 3) / 4, 0);
            t.rotationOffset = (uint32_t)out.bytes.size();
            for (size_t f = 0; f < out.frames; f++) {
                if (bits[b] == kRange8) {
                    SmallestThreeRaw q = RawQuat(LocalAt(locals[f], b).rotation);
                    out.bytes[t.indexOffset + f / 4] |= q.omitted << ((f % 4) * 2);
                    for (int k = 0; k < 3; k++) {
                        double extent = rangeExtent[q.omitted][k];
                        double value = extent > 0 ? (q.values[k] - rangeBase[q.omitted][k]) / extent : 0;
                        int code = (int)std::llround(std::clamp(value, 0., 1.) * 254) - 127;
                        out.bytes.push_back((uint8_t)(int8_t)code);
                    }
                } else {
                    SmallestThree q = EncodeQuat(LocalAt(locals[f], b).rotation, bits[b]);
                    out.bytes[t.indexOffset + f / 4] |= q.omitted << ((f % 4) * 2);
                    for (int k = 0; k < 3; k++)
                        if (bits[b] == 8)
                            out.bytes.push_back((uint8_t)(int8_t)q.values[k]);
                        else
                            Write16(out.bytes, (uint16_t)q.values[k]);
                }
            }
        }
        for (int c = 0; c < 3; c++)
            if (t.flags & (4 << c)) {
                t.translationOffset[c] = (uint32_t)out.bytes.size();
                for (size_t f = 0; f < out.frames; f++) {
                    double x = LocalAt(locals[f], b).translation[c];
                    double normalized = (x - t.base[c]) / t.extent[c];
                    Write16(out.bytes, (uint16_t)std::llround(std::clamp(normalized, 0., 1.) * 65535.));
                }
            }
        out.tracks[b] = t;
    }
    Parse(out); // Decoder descriptors derived ONLY from actual packed bytes.
    return out;
}
static NSData *DecodeFrame(const PackedClip &c, size_t frame) {
    REQUIRE(frame < c.frames, "Frame out of bounds");
    NSMutableData *data = [NSMutableData dataWithLength:c.bones * sizeof(LocalKey)];
    for (size_t b = 0; b < c.bones; b++) {
        const Track &t = c.tracks[b];
        LocalKey key{};
        if (t.flags & 2) {
            simd_double4 v;
            for (int i = 0; i < 4; i++)
                v[i] = Read32(c.bytes, t.rotationOffset + i * 4);
            key.rotation.vector = simd_normalize(v);
        } else {
            int precision = (t.flags & 1) ? 16 : 8;
            SmallestThree q{};
            q.omitted = (c.bytes[t.indexOffset + frame / 4] >> ((frame % 4) * 2)) & 3;
            if (t.flags & 32) {
                uint8_t mask = c.bytes[t.rotationRangeOffset];
                REQUIRE(mask & (1 << q.omitted), "Missing omitted-index range");
                size_t range = t.rotationRangeOffset + 1;
                for (int g = 0; g < q.omitted; g++)
                    if (mask & (1 << g))
                        range += 24;
                double values[3];
                for (int i = 0; i < 3; i++) {
                    int code = (int8_t)c.bytes[t.rotationOffset + frame * 3 + i];
                    values[i] = double(Read32(c.bytes, range + i * 4)) +
                                double(Read32(c.bytes, range + 12 + i * 4)) * (code + 127) / 254.;
                }
                key.rotation = RestoreQuat(q.omitted, values);
            } else {
                for (int i = 0; i < 3; i++) {
                    size_t at = t.rotationOffset + (frame * 3 + i) * (precision / 8);
                    q.values[i] = precision == 8 ? (int8_t)c.bytes[at] : (int16_t)Read16(c.bytes, at);
                }
                key.rotation = DecodeQuat(q, precision);
            }
        }
        for (int i = 0; i < 3; i++) {
            double x = t.base[i];
            if (t.flags & (4 << i))
                x += double(t.extent[i]) * double(Read16(c.bytes, t.translationOffset[i] + frame * 2)) /
                     65535.;
            key.translation[i] = x;
        }
        memcpy((uint8_t *)data.mutableBytes + b * sizeof(key), &key, sizeof(key));
    }
    return data;
}
struct ErrorStats {
    double max = 0, square = 0;
    uint64_t count = 0;
    void add(double x) {
        REQUIRE(std::isfinite(x) && x >= 0, "Nonfinite/negative error");
        max = std::max(max, x);
        square += x * x;
        count++;
    }
    NSDictionary *json(double scale = 1) const {
        return @{
            @"max" : @(max * scale),
            @"rms" : @(count ? std::sqrt(square / count) * scale : 0),
            @"samples" : @(count)
        };
    }
};
struct SkinError {
    ErrorStats positions, normals, hands, feet;
    std::array<uint64_t, 1001> histogram{};
    void position(double metres) {
        positions.add(metres);
        histogram[std::min<size_t>(1000, (size_t)std::floor(metres * 10000))]++;
    }
    double percentile(double p) const {
        if (!positions.count)
            return 0;
        uint64_t target = (uint64_t)std::ceil(positions.count * p), sum = 0;
        for (size_t i = 0; i < histogram.size(); i++) {
            sum += histogram[i];
            if (sum >= target)
                return i == 1000 ? std::max(100., positions.max * 1000) : (i + 1) * .1;
        }
        return positions.max * 1000;
    }
    NSDictionary *json() const {
        return @{
            @"positionMm" : positions.json(1000),
            @"positionP95MmUpperBin" : @(percentile(.95)),
            @"positionP99MmUpperBin" : @(percentile(.99)),
            @"normalDegrees" : normals.json(180 / M_PI),
            @"handVertexMm" : hands.json(1000),
            @"footVertexMm" : feet.json(1000)
        };
    }
};
struct VariantError {
    ErrorStats worldPosition, worldRotation, rootPosition, handPosition, footPosition, allProfilesBound,
        endpointPosition, fractionalPosition, contactFoot, contactRoot;
    SkinError skin;
    size_t payloadBytes = 0, descriptorBytes = 0, constantRotation = 0, constantTranslation = 0, dynamic8 = 0,
           dynamic16 = 0, dynamicRange8 = 0;
    NSDictionary *json() const {
        return @{
            @"jointPositionMm" : worldPosition.json(1000),
            @"jointRotationDegrees" : worldRotation.json(180 / M_PI),
            @"endpointJointMm" : endpointPosition.json(1000),
            @"fractionalJointMm" : fractionalPosition.json(1000),
            @"contactFootJointMm" : contactFoot.json(1000),
            @"contactRootMm" : contactRoot.json(1000),
            @"rootPositionMm" : rootPosition.json(1000),
            @"handJointMm" : handPosition.json(1000),
            @"footJointMm" : footPosition.json(1000),
            @"conservativeAllProfileSkinBoundMm" : allProfilesBound.json(1000),
            @"actualSkin" : skin.json(),
            @"payloadBytes" : @(payloadBytes),
            @"runtimeDescriptorsBytes" : @(descriptorBytes),
            @"constantRotationTracks" : @(constantRotation),
            @"constantTranslationAxes" : @(constantTranslation),
            @"dynamic8Tracks" : @(dynamic8),
            @"dynamic16Tracks" : @(dynamic16),
            @"dynamicRange8Tracks" : @(dynamicRange8)
        };
    }
};
static void Merge(ErrorStats &a, const ErrorStats &b) {
    a.max = std::max(a.max, b.max);
    a.square += b.square;
    a.count += b.count;
}
static void Merge(SkinError &a, const SkinError &b) {
    Merge(a.positions, b.positions);
    Merge(a.normals, b.normals);
    Merge(a.hands, b.hands);
    Merge(a.feet, b.feet);
    for (size_t i = 0; i < a.histogram.size(); i++)
        a.histogram[i] += b.histogram[i];
}
static void Merge(VariantError &a, const VariantError &b) {
    Merge(a.worldPosition, b.worldPosition);
    Merge(a.worldRotation, b.worldRotation);
    Merge(a.rootPosition, b.rootPosition);
    Merge(a.handPosition, b.handPosition);
    Merge(a.footPosition, b.footPosition);
    Merge(a.allProfilesBound, b.allProfilesBound);
    Merge(a.endpointPosition, b.endpointPosition);
    Merge(a.fractionalPosition, b.fractionalPosition);
    Merge(a.contactFoot, b.contactFoot);
    Merge(a.contactRoot, b.contactRoot);
    Merge(a.skin, b.skin);
    a.payloadBytes += b.payloadBytes;
    a.descriptorBytes += b.descriptorBytes;
    a.constantRotation += b.constantRotation;
    a.constantTranslation += b.constantTranslation;
    a.dynamic8 += b.dynamic8;
    a.dynamic16 += b.dynamic16;
    a.dynamicRange8 += b.dynamicRange8;
}
static int Region(NSString *name) {
    NSString *n = name.lowercaseString;
    if ([n containsString:@"hand"] || [n containsString:@"finger"] || [n containsString:@"thumb"] ||
        [n containsString:@"wrist"])
        return 1;
    if ([n containsString:@"foot"] || [n containsString:@"toe"] || [n containsString:@"ankle"])
        return 2;
    return 0;
}
struct SkinProbe {
    __strong NSString *name;
    __strong SkeletalOffsetSkin *skin;
    std::vector<uint8_t> vertexRegion;
    size_t count;
    double scale, maxRadius;
};
static NSString *Digest(NSData *data) {
    REQUIRE(data && data.length <= UINT32_MAX, "Pinned source unavailable");
    unsigned char sha[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, sha);
    NSMutableString *s = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        [s appendFormat:@"%02x", sha[i]];
    return s;
}
static NSString *PayloadDigest(const PackedClip &c) {
    NSData *d = [NSData dataWithBytesNoCopy:(void *)c.bytes.data() length:c.bytes.size() freeWhenDone:NO];
    return Digest(d);
}
static NSDictionary *Packet(NSURL *folder, NSDictionary *row) {
    NSString *name = row[@"file"];
    NSCharacterSet *safe =
        [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-_."];
    REQUIRE([name isKindOfClass:NSString.class] && name.length && name.length <= 96 &&
                ![name hasPrefix:@"."] && ![name containsString:@".."] &&
                [name.pathExtension isEqual:@"plist"] &&
                [name rangeOfCharacterFromSet:safe.invertedSet].location == NSNotFound,
            "Invalid owner-local packet filename");
    NSURL *url = [folder URLByAppendingPathComponent:name];
    NSNumber *link = nil, *regular = nil, *size = nil;
    REQUIRE([url getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:NULL] && !link.boolValue &&
                [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:NULL] &&
                regular.boolValue && [url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] &&
                size.unsignedLongLongValue <= 64 * 1024 * 1024,
            "Redirected, missing or oversized owner-local packet");
    NSData *d = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    REQUIRE([Digest(d) isEqual:row[@"sha256"]], "Private authored packet digest changed");
    NSDictionary *doc = [NSPropertyListSerialization propertyListWithData:d
                                                                  options:NSPropertyListImmutable
                                                                   format:NULL
                                                                    error:NULL];
    REQUIRE([doc isKindOfClass:NSDictionary.class] && [doc[@"privateLocalOnly"] isEqual:@YES],
            "Invalid authored owner-local packet");
    return doc;
}
static void ReadSkins(NSURL *folder, NSDictionary *manifest, NSString *rigKey, SkeletalOffsetRig *rig,
                      std::vector<SkinProbe> &skins, std::vector<double> &radius, double *scaleMax,
                      double *basisTranslationMax) {
    for (NSString *key in [[manifest[@"profiles"] allKeys] sortedArrayUsingSelector:@selector(compare:)])
        @autoreleasepool {
            NSDictionary *row = manifest[@"profiles"][key];
            if (![row[@"rig"] isEqual:rigKey])
                continue;
            NSDictionary *doc = Packet(folder, row);
            NSUInteger count = [doc[@"vertexCount"] unsignedIntegerValue];
            SkeletalOffsetSkin *skin = [[SkeletalOffsetSkin alloc] initWithRig:rig
                                                                        starts:doc[@"starts"]
                                                                       records:doc[@"records"]
                                                                         basis:doc[@"rawToScene"]
                                                                   vertexCount:count];
            REQUIRE(skin, "Source skin invalid");
            simd_double4x4 basis = WorldAt(doc[@"rawToScene"], 0);
            double scale = simd_length(basis.columns[0].xyz);
            *scaleMax = std::max(*scaleMax, scale);
            *basisTranslationMax = std::max(*basisTranslationMax, simd_length(basis.columns[3].xyz));
            SkinProbe probe{key, skin, std::vector<uint8_t>(count), count, scale, 0};
            const uint8_t *starts = (const uint8_t *)[doc[@"starts"] bytes],
                          *records = (const uint8_t *)[doc[@"records"] bytes];
            for (size_t v = 0; v < count; v++) {
                uint32_t begin, end;
                memcpy(&begin, starts + v * 4, 4);
                memcpy(&end, starts + (v + 1) * 4, 4);
                float strongest = -1;
                uint32_t dominant = 0;
                for (uint32_t r = begin; r < end; r++) {
                    Influence w;
                    memcpy(&w, records + r * sizeof(w), sizeof(w));
                    double len = simd_length((simd_double3){w.x, w.y, w.z});
                    radius[w.bone] = std::max(radius[w.bone], len);
                    probe.maxRadius = std::max(probe.maxRadius, len * scale);
                    if (w.weight > strongest) {
                        strongest = w.weight;
                        dominant = w.bone;
                    }
                }
                probe.vertexRegion[v] = Region(rig.names[dominant]);
            }
            skins.push_back(std::move(probe));
        }
}
static void WorldErrors(VariantError &errors, NSData *actual, NSData *reference, SkeletalOffsetRig *rig,
                        const std::vector<double> &radius, double scale, double basisTranslation,
                        bool endpoint, bool contact) {
    double bound = 0;
    for (size_t b = 0; b < rig.names.count; b++) {
        simd_double4x4 a = WorldAt(actual, b), r = WorldAt(reference, b);
        double pos = simd_distance(a.columns[3].xyz, r.columns[3].xyz),
               ang = Angular(simd_quaternion(a), simd_quaternion(r));
        errors.worldPosition.add(pos * scale);
        (endpoint ? errors.endpointPosition : errors.fractionalPosition).add(pos * scale);
        errors.worldRotation.add(ang);
        int region = Region(rig.names[b]);
        if (b == 0) {
            errors.rootPosition.add(pos * scale);
            if (contact)
                errors.contactRoot.add(pos * scale);
        }
        if (region == 1)
            errors.handPosition.add(pos * scale);
        if (region == 2) {
            errors.footPosition.add(pos * scale);
            if (contact)
                errors.contactFoot.add(pos * scale);
        }
        // Each skin vertex is a weighted sum of bone-local offsets. A conservative
        // matrix Frobenius bound covers even the source's tiny affine/scale drift;
        // include homogeneous row terms under the actual basis translation. The
        // final float storage roundoff is measured separately in real skin tests.
        double linear2 = 0, homogeneous2 = 0;
        for (int c = 0; c < 3; c++) {
            simd_double4 diff = a.columns[c] - r.columns[c];
            linear2 += simd_dot(diff.xyz, diff.xyz);
            homogeneous2 += diff.w * diff.w;
        }
        double influenceError =
            (pos + std::sqrt(linear2) * radius[b]) * scale +
            (std::abs(a.columns[3].w - r.columns[3].w) + std::sqrt(homogeneous2) * radius[b]) *
                basisTranslation;
        bound = std::max(bound, influenceError * 1.000002);
    }
    errors.allProfilesBound.add(bound);
}
static void SkinComparePrepared(SkinError &errors, const SkinProbe &skin, NSData *actual, NSData *rp,
                                NSData *rn) {
    @autoreleasepool {
        NSData *ap = nil, *an = nil;
        REQUIRE([skin.skin evaluate:actual positions:&ap normals:&an],
                "Actual source skin evaluation failed");
        REQUIRE(ap.length == rp.length && an.length == rn.length &&
                    ap.length == skin.count * 3 * sizeof(float),
                "Skin stream length changed");
        const float *a = (const float *)ap.bytes, *b = (const float *)rp.bytes, *na = (const float *)an.bytes,
                    *nb = (const float *)rn.bytes;
        for (size_t i = 0; i < skin.count; i++) {
            simd_double3 p = {a[3 * i], a[3 * i + 1], a[3 * i + 2]},
                         q = {b[3 * i], b[3 * i + 1], b[3 * i + 2]},
                         x = {na[3 * i], na[3 * i + 1], na[3 * i + 2]},
                         y = {nb[3 * i], nb[3 * i + 1], nb[3 * i + 2]};
            double d = simd_distance(p, q);
            errors.position(d);
            errors.normals.add(AngleBetween(x, y));
            if (skin.vertexRegion[i] == 1)
                errors.hands.add(d);
            else if (skin.vertexRegion[i] == 2)
                errors.feet.add(d);
        }
    }
}
static std::vector<int> AdaptiveBits(NSArray<NSData *> *world, NSArray<NSData *> *locals,
                                     SkeletalOffsetRig *rig, const std::vector<double> &radius, double scale,
                                     double budget, const PackedClip *range = nullptr) {
    size_t n = rig.names.count;
    std::vector<double> reach(n), angle(n);
    std::vector<int> bits(n, range ? kRange8 : 8);
    for (size_t b = 0; b < n; b++)
        reach[b] = radius[b] * scale;
    // Bound a parent track's leverage over every descendant's weighted local
    // vertex offsets, then promote only tracks whose own 8-bit angular error
    // can exceed the explicit per-track positional budget. Actual combined
    // endpoint/fractional world and skin errors are still measured afterward.
    for (size_t f = 0; f < world.count; f++) {
        NSData *w = world[f], *l = locals[f], *decoded = range ? DecodeFrame(*range, f) : nil;
        std::vector<simd_double3> positions(n);
        for (size_t i = 0; i < n; i++)
            positions[i] = WorldAt(w, i).columns[3].xyz;
        for (size_t b = 0; b < n; b++) {
            LocalKey key = LocalAt(l, b);
            angle[b] =
                std::max(angle[b], Angular(key.rotation, range ? LocalAt(decoded, b).rotation
                                                               : DecodeQuat(EncodeQuat(key.rotation, 8), 8)));
            NSInteger parent = [rig.parents[b] integerValue];
            while (parent >= 0) {
                reach[parent] = std::max(
                    reach[parent], (simd_distance(positions[b], positions[parent]) + radius[b]) * scale);
                parent = [rig.parents[parent] integerValue];
            }
        }
    }
    for (size_t b = 0; b < n; b++)
        if (2 * std::sin(angle[b] * .5) * reach[b] > budget)
            bits[b] = 16;
    return bits;
}
static NSData *SamplePacked(const PackedClip &clip, SkeletalOffsetRig *rig, SkeletalOffsetClip *timing, double phase) {
    bool loop = timing.looping;
    double key =
        (loop ? (phase - std::floor(phase)) * timing.sampleIntervals : std::clamp(phase, 0., 1.) * (clip.frames - 1));
    size_t i = std::min<size_t>((size_t)std::floor(key), clip.frames - 1);
    double frac = key - i;
    size_t next = (i + 1) % clip.frames;
    if (!loop && i == clip.frames - 1)
        next = i;
    NSData *a = DecodeFrame(clip, i), *b = DecodeFrame(clip, next);
    return [rig interpolateLocals:a toward:b fraction:frac];
}
static NSData *SampleLocalReference(NSArray<NSData *> *locals, SkeletalOffsetRig *rig, bool loop,
                                    double phase) {
    size_t frames = locals.count;
    double key = loop ? (phase - std::floor(phase)) * frames : std::clamp(phase, 0., 1.) * (frames - 1);
    size_t i = std::min<size_t>((size_t)std::floor(key), frames - 1);
    double frac = key - i;
    size_t next = (i + 1) % frames;
    if (!loop && i == frames - 1)
        next = i;
    return [rig interpolateLocals:locals[i] toward:locals[next] fraction:frac];
}
static NSString *SourceFrameDigest(NSArray<NSData *> *source) {
    CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);
    for (NSData *frame in source) {
        uint64_t size = frame.length;
        CC_SHA256_Update(&hash, &size, sizeof(size));
        CC_SHA256_Update(&hash, frame.bytes, (CC_LONG)size);
    }
    unsigned char sha[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(sha, &hash);
    NSMutableString *d = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < 32; i++)
        [d appendFormat:@"%02x", sha[i]];
    return d;
}
static NSDictionary *CookClip(SkeletalOffsetRig *rig, NSString *semantic, NSDictionary *record,
                              const std::vector<SkinProbe> &skins, const std::vector<double> &radius,
                              double scale, double basisTranslation, VariantError &overall,
                              NSData **chosenBytes) {
    SkeletalOffsetClip *reference = [[SkeletalOffsetClip alloc] initWithSemantic:semantic
                                                                             rig:rig
                                                                          record:record];
    REQUIRE(reference, "Invalid original clip");
    NSArray<NSData *> *locals = [reference valueForKey:@"localFrames"],
                      *world = [reference valueForKey:@"frames"];
    REQUIRE(locals.count == world.count && [locals[0] length] == rig.names.count * sizeof(LocalKey),
            "Production local key layout differs");
    size_t n = rig.names.count;
    std::array<PackedClip, 6> packed;
    packed[0] = Encode(locals, n, std::vector<int>(n, 8));
    packed[1] = Encode(locals, n, std::vector<int>(n, 16));
    packed[2] = Encode(locals, n, AdaptiveBits(world, locals, rig, radius, scale, .0005));
    packed[3] = Encode(locals, n, std::vector<int>(n, kRange8));
    packed[4] = Encode(locals, n, AdaptiveBits(world, locals, rig, radius, scale, .0005, &packed[3]));
    packed[5] = Encode(locals, n, AdaptiveBits(world, locals, rig, radius, scale, .00025, &packed[3]));
    NSArray<NSString *> *names = @[
        @"uniform8", @"uniform16", @"adaptive8-16", @"range8", @"adaptiveRange8-16-halfmm",
        @"adaptiveRange8-16-quartermm"
    ];
    std::array<VariantError, 6> errors;
    for (size_t j = 0; j < packed.size(); j++) {
        errors[j].payloadBytes = packed[j].bytes.size();
        errors[j].descriptorBytes = packed[j].tracks.size() * sizeof(Track);
        errors[j].constantRotation = packed[j].constantRotations;
        errors[j].constantTranslation = packed[j].constantTranslationAxes;
        errors[j].dynamic8 = packed[j].dynamic8;
        errors[j].dynamic16 = packed[j].dynamic16;
        errors[j].dynamicRange8 = packed[j].dynamicRange8;
    }
    const size_t intervals = reference.sampleIntervals;
    const bool wrapsToFirst = reference.looping && intervals == world.count;
    // Dense every authored key and quarter/mid/three-quarter intervals,
    // including loop seam and explicit contact phases. Each candidate bound
    // is calculated over all weighted profile offsets; no per-role exception.
    for (size_t i = 0; i < world.count; i++)
        @autoreleasepool {
            size_t next = (i + 1) % world.count;
            if (!wrapsToFirst && i + 1 == world.count)
                next = i;
            NSMutableArray<NSData *> *a = [NSMutableArray array], *b = [NSMutableArray array];
            for (const PackedClip &p : packed) {
                [a addObject:DecodeFrame(p, i)];
                [b addObject:DecodeFrame(p, next)];
            }
            for (int k = 0; k < 4; k++) {
                if (k && !wrapsToFirst && i + 1 == world.count)
                    continue;
                double fraction = k * .25, phase = (i + fraction) / intervals;
                NSData *origin = i == intervals ? world[i] : [reference samplePhase:phase];
                REQUIRE(origin, "Missing original sampled pose");
                for (size_t j = 0; j < packed.size(); j++)
                    WorldErrors(errors[j], [rig interpolateLocals:a[j] toward:b[j] fraction:fraction], origin,
                                rig, radius, scale, basisTranslation, !k, false);
            }
        }
    for (NSNumber *contact in reference.contactPhases)
        @autoreleasepool {
            double phase = contact.doubleValue;
            NSData *origin = [reference samplePhase:phase];
            for (size_t j = 0; j < packed.size(); j++)
                WorldErrors(errors[j], SamplePacked(packed[j], rig, reference, phase), origin, rig,
                            radius, scale, basisTranslation, false, true);
        }
    const double budget = .0005;
    size_t choice = packed.size();
    for (size_t j = 0; j < packed.size(); j++)
        if (errors[j].allProfilesBound.max <= budget &&
            (choice == packed.size() || packed[j].bytes.size() < packed[choice].bytes.size() ||
             (packed[j].bytes.size() == packed[choice].bytes.size() &&
              packed[j].dynamic16 < packed[choice].dynamic16)))
            choice = j;
    REQUIRE(choice < packed.size(),
            "No compact precision satisfies the all-profile bound; keep authored reference");
    VariantError &chosen = errors[choice];
    *chosenBytes = [NSData dataWithBytes:packed[choice].bytes.data() length:packed[choice].bytes.size()];
    NSMutableDictionary *compactRecord = record.mutableCopy;
    [compactRecord removeObjectForKey:@"frames"];
    compactRecord[@"compactPoseBytes"] = *chosenBytes;
    compactRecord[@"authoredWorldSHA256"] = SourceFrameDigest(world);
    SkeletalCompactClipPreparation *runtime = [[SkeletalCompactClipPreparation alloc] initWithRig:rig];
    SkeletalOffsetClip *selected = [runtime clipWithSemantic:semantic record:compactRecord];
    REQUIRE(selected && selected.duration == reference.duration &&
                selected.framesPerSecond == reference.framesPerSecond &&
                selected.looping == reference.looping && selected.sampleIntervals == intervals &&
                selected.distanceMetresPerCycle == reference.distanceMetresPerCycle &&
                selected.stancePhase == reference.stancePhase &&
                selected.stridesPerClip == reference.stridesPerClip &&
                [selected.contactPhases isEqualToArray:reference.contactPhases],
            "Production compact clip metadata differs from authored source");
    NSUInteger runtimeSamples = 0;
    // Independently decode the selected bytes with the production runtime at
    // every qualified key/fraction. No output is installed if the offline
    // writer and shipping parser/sampler disagree, even at a single byte.
    for (size_t i = 0; i < world.count; ++i)
        @autoreleasepool {
            for (int k = 0; k < 4; ++k) {
                if (k && !wrapsToFirst && i + 1 == world.count)
                    continue;
                double phase = (i + k * .25) / intervals;
                REQUIRE([[selected samplePhase:phase]
                            isEqualToData:SamplePacked(packed[choice], rig, reference, phase)],
                        "Production compact sample differs from independently decoded selected bytes");
                ++runtimeSamples;
            }
        }
    std::vector<double> phases = {0, .125, .25, .375, .5, .625, .75, .875, 1};
    for (NSNumber *v in reference.contactPhases)
        phases.push_back(v.doubleValue);
    std::sort(phases.begin(), phases.end());
    phases.erase(std::unique(phases.begin(), phases.end()), phases.end());
    // Source skinning comparison across EVERY profile in this rig. Includes
    // profiles not yet assigned to a gameplay appearance; preserve them.
    for (double phase : phases)
        @autoreleasepool {
            NSData *origin = [reference samplePhase:phase], *actual = [selected samplePhase:phase];
            REQUIRE([actual isEqualToData:SamplePacked(packed[choice], rig, reference, phase)],
                    "Production compact contact sample differs from selected bytes");
            ++runtimeSamples;
            for (const SkinProbe &skin : skins) {
                NSData *rp = nil, *rn = nil;
                REQUIRE([skin.skin evaluate:origin positions:&rp normals:&rn],
                        "Original source skin invalid");
                SkinComparePrepared(chosen.skin, skin, actual, rp, rn);
            }
        }
    REQUIRE(chosen.skin.positions.max <= budget + 1e-6,
            "Actual source skin exceeded intended compact quality budget");
    Merge(overall, chosen);
    NSMutableDictionary *candidates = [NSMutableDictionary dictionary];
    for (size_t j = 0; j < packed.size(); j++)
        candidates[names[j]] = errors[j].json();
    return @{
        @"semantic" : semantic,
        @"frames" : @(world.count),
        @"duration" : @(reference.duration),
        @"fps" : @(reference.framesPerSecond),
        @"looping" : @(reference.looping),
        @"evaluatedSkinProfiles" : @(skins.size()),
        @"exactRuntimeSamples" : @(runtimeSamples),
        @"choice" : names[choice],
        @"chosen" : chosen.json(),
        @"candidateBoundResults" : candidates,
        @"packedSHA256" : PayloadDigest(packed[choice]),
        @"sourceWorldSHA256" : SourceFrameDigest(world)
    };
}
static double AuditNow() {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC_RAW, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}
static NSDictionary *AuditMemory() {
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    REQUIRE(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &n) == KERN_SUCCESS,
            "Missing offline task ledger");
    return @{
        @"physical" : @(vm.phys_footprint),
        @"peakPhysical" : @(vm.ledger_phys_footprint_peak),
        @"resident" : @(vm.resident_size)
    };
}
static NSDictionary *PinnedOutput(NSURL *url, NSDictionary *packet, NSDictionary *old) {
    NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:packet
                                                               format:NSPropertyListBinaryFormat_v1_0
                                                              options:0
                                                                error:NULL];
    REQUIRE(bytes && [bytes writeToURL:url options:NSDataWritingAtomic error:NULL],
            "Compact rig output failed");
    NSMutableDictionary *row = old.mutableCopy;
    row[@"sourceRigSHA256"] = old[@"sha256"];
    row[@"sha256"] = Digest(bytes);
    return row;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        REQUIRE(argc == 4, "Usage MANIFEST RECEIPT ISOLATED_DERIVED_PACK_DIR");
        double started = AuditNow();
        NSDictionary *before = AuditMemory();
        NSURL *manifestURL = [NSURL fileURLWithPath:@(argv[1])],
              *folder = manifestURL.URLByDeletingLastPathComponent,
              *out = [NSURL fileURLWithPath:@(argv[3]) isDirectory:YES];
        NSData *manifestBytes = [NSData dataWithContentsOfURL:manifestURL];
        NSDictionary *m = [NSJSONSerialization JSONObjectWithData:manifestBytes options:0 error:NULL];
        REQUIRE([m isKindOfClass:NSDictionary.class] && [m[@"schema"] isEqual:@2] &&
                    [m[@"privateLocalOnly"] isEqual:@YES] && [m[@"rigs"] count] && [m[@"profiles"] count],
                "Missing full authored schema-2 owner-local manifest");
        REQUIRE(![NSFileManager.defaultManager fileExistsAtPath:out.path] &&
                    [NSFileManager.defaultManager createDirectoryAtURL:out
                                           withIntermediateDirectories:YES
                                                            attributes:nil
                                                                 error:NULL],
                "Derived output must be new disposable directory");
        VariantError overall;
        NSMutableArray *rigRows = [NSMutableArray array];
        NSMutableDictionary *newRigRows = [NSMutableDictionary dictionary],
                            *choices = [NSMutableDictionary dictionary];
        size_t clipCount = 0, frames = 0;
        uint64_t uniqueAll = 0;
        for (NSString *rigKey in [[m[@"rigs"] allKeys] sortedArrayUsingSelector:@selector(compare:)])
            @autoreleasepool {
                NSDictionary *sourceRow = m[@"rigs"][rigKey], *doc = Packet(folder, sourceRow);
                SkeletalOffsetRig *rig = [[SkeletalOffsetRig alloc] initWithNames:doc[@"names"]
                                                                          parents:doc[@"parents"]
                                                                        bindWorld:doc[@"bindWorld"]];
                REQUIRE(rig, "Original rig invalid");
                std::vector<SkinProbe> skins;
                std::vector<double> radius(rig.names.count);
                double scale = 0, basisTranslation = 0;
                ReadSkins(folder, m, rigKey, rig, skins, radius, &scale, &basisTranslation);
                REQUIRE(!skins.empty() && scale > 0, "Actual skin profiles missing");
                NSMutableArray *groups = [NSMutableArray arrayWithObject:@[ @"clips", @"", doc[@"clips"] ]];
                for (NSString *kind in @[ @"actionSets", @"motionSets" ]) {
                    NSDictionary *sets = doc[kind];
                    for (NSString *key in [sets.allKeys sortedArrayUsingSelector:@selector(compare:)])
                        [groups addObject:@[ kind, key, sets[key] ]];
                }
                NSMutableDictionary *cooked = doc.mutableCopy, *base = [NSMutableDictionary dictionary],
                                    *actions = [NSMutableDictionary dictionary],
                                    *motions = [NSMutableDictionary dictionary];
                NSMutableArray *clips = [NSMutableArray array];
                NSMutableDictionary *unique = [NSMutableDictionary dictionary];
                VariantError rigStats;
                for (NSArray *group in groups) {
                    NSDictionary *records = group[2];
                    NSMutableDictionary *output = [NSMutableDictionary dictionary];
                    for (NSString *semantic in [records.allKeys sortedArrayUsingSelector:@selector(compare:)])
                        @autoreleasepool {
                            NSData *encoded = nil;
                            NSMutableDictionary *row =
                                [CookClip(rig, semantic, records[semantic], skins, radius, scale,
                                          basisTranslation, rigStats, &encoded) mutableCopy];
                            row[@"group"] = [group[1] length]
                                                ? [NSString stringWithFormat:@"%@/%@", group[0], group[1]]
                                                : group[0];
                            [clips addObject:row];
                            unique[row[@"packedSHA256"]] = @(encoded.length);
                            choices[row[@"choice"]] = @([choices[row[@"choice"]] unsignedIntegerValue] + 1);
                            NSMutableDictionary *record = [records[semantic] mutableCopy];
                            [record removeObjectForKey:@"frames"];
                            record[@"compactPoseBytes"] = encoded;
                            record[@"authoredWorldSHA256"] = row[@"sourceWorldSHA256"];
                            output[semantic] = record;
                            clipCount++;
                            frames += [row[@"frames"] unsignedIntegerValue];
                            if (clipCount % 25 == 0) {
                                fprintf(stderr,
                                        "Cook progress %zu actual clips %zu frames elapsed %.2fs; cumulative "
                                        "max %.4fmm\n",
                                        clipCount, frames, AuditNow() - started,
                                        rigStats.skin.positions.max * 1000);
                                fflush(stderr);
                            }
                        }
                    if ([group[0] isEqual:@"clips"])
                        base = output;
                    else if ([group[0] isEqual:@"actionSets"])
                        actions[group[1]] = output;
                    else
                        motions[group[1]] = output;
                }
                cooked[@"clips"] = base;
                if (doc[@"actionSets"])
                    cooked[@"actionSets"] = actions;
                if (doc[@"motionSets"])
                    cooked[@"motionSets"] = motions;
                cooked[@"sourceRigSHA256"] = sourceRow[@"sha256"];
                cooked[@"animationCodec"] = @"offset-cpk1";
                newRigRows[rigKey] =
                    PinnedOutput([out URLByAppendingPathComponent:sourceRow[@"file"]], cooked, sourceRow);
                uint64_t uniqueBytes = 0;
                for (NSNumber *v in unique.allValues)
                    uniqueBytes += v.unsignedLongLongValue;
                uniqueAll += uniqueBytes;
                Merge(overall, rigStats);
                [rigRows addObject:@{
                    @"key" : rigKey,
                    @"bones" : @(rig.names.count),
                    @"skinProfiles" : @(skins.size()),
                    @"uniquePayloads" : @(unique.count),
                    @"uniquePayloadBytes" : @(uniqueBytes),
                    @"clips" : clips,
                    @"chosen" : rigStats.json()
                }];
                printf("RIG %s %lu clips, all %zu real profiles: chosen max %.4fmm, contact foot %.4fmm, "
                       "unique payload %llu bytes, 8bit %zu+%zu /16bit %zu dynamic\n",
                       rigKey.UTF8String, (unsigned long)clips.count, skins.size(),
                       rigStats.skin.positions.max * 1000, rigStats.contactFoot.max * 1000,
                       (unsigned long long)uniqueBytes, rigStats.dynamic8, rigStats.dynamicRange8,
                       rigStats.dynamic16);
                fflush(stdout);
            }
        // Preserve every original model/texture byte, including unbound future
        // worker appearances. Only rig animation records change in this pack.
        for (NSString *key in m[@"profiles"])
            @autoreleasepool {
                NSDictionary *row = m[@"profiles"][key];
                NSURL *from = [folder URLByAppendingPathComponent:row[@"file"]],
                      *to = [out URLByAppendingPathComponent:row[@"file"]];
                REQUIRE([NSFileManager.defaultManager copyItemAtURL:from toURL:to error:NULL],
                        "Cannot preserve exact profile source");
                NSData *copy = [NSData dataWithContentsOfURL:to options:NSDataReadingMappedIfSafe error:NULL];
                REQUIRE([Digest(copy) isEqual:row[@"sha256"]], "Derived profile source changed");
            }
        NSMutableDictionary *manifest = m.mutableCopy;
        manifest[@"schema"] = @3;
        manifest[@"animationCodec"] = @"offset-cpk1";
        manifest[@"authoredSourceManifestSHA256"] = Digest(manifestBytes);
        manifest[@"rigs"] = newRigRows;
        NSData *encodedManifest =
            [NSJSONSerialization dataWithJSONObject:manifest
                                            options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                              error:NULL];
        REQUIRE([encodedManifest writeToURL:[out URLByAppendingPathComponent:@"manifest.json"]
                                    options:NSDataWritingAtomic
                                      error:NULL],
                "Derived manifest write failed");
        NSDictionary *receipt = @{
            @"scope" : @"offline actual authored source; isolated derived private pack only",
            @"offlineProcessBefore" : before,
            @"offlineProcessAfter" : AuditMemory(),
            @"elapsedSeconds" : @(AuditNow() - started),
            @"authoredManifestSHA256" : Digest(manifestBytes),
            @"derivedManifestSHA256" : Digest(encodedManifest),
            @"allSkinProfiles" : @YES,
            @"localKeyBytes" : @(sizeof(LocalKey)),
            @"clipRecords" : @(clipCount),
            @"authoredFrames" : @(frames),
            @"allProfileBoundBudgetMm" : @.5,
            @"adaptiveRangePerTrackBudgetsMm" : @[ @.5, @.25 ],
            @"candidateSelections" : choices,
            @"uniqueSelectedPayloadBytes" : @(uniqueAll),
            @"rigs" : rigRows,
            @"chosen" : overall.json()
        };
        NSData *d =
            [NSJSONSerialization dataWithJSONObject:receipt
                                            options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                              error:NULL];
        REQUIRE(d && [d writeToFile:@(argv[2]) atomically:YES], "Receipt save failed");
        printf("PASS %zu real clip records %zu authored frames ALL source skins; chosen unique payload %llu "
               "bytes; max skin %.4fmm RMS %.4fmm; 8bit %zu+%zu /16bit %zu dynamic\n",
               clipCount, frames, (unsigned long long)uniqueAll, overall.skin.positions.max * 1000,
               std::sqrt(overall.skin.positions.square / overall.skin.positions.count) * 1000,
               overall.dynamic8, overall.dynamicRange8, overall.dynamic16);
    }
    return 0;
}
