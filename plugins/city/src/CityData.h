#pragma once
#import <Foundation/Foundation.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - Binary records

typedef struct { NSData *__unsafe_unretained data; const uint8_t *bytes; NSUInteger offset, length; BOOL failed; } LCCityReader;
static inline LCCityReader LCCityRead(NSData *data) {
    return (LCCityReader){data, data.bytes, 0, data.length, NO};
}
static inline const void * _Nullable LCCityTake(LCCityReader *r, NSUInteger length) {
    if (r->failed || length > r->length - r->offset) { r->failed = YES; return NULL; }
    const void *bytes = r->bytes + r->offset;
    r->offset += length;
    return bytes;
}
#define LC_CITY_READ(name, type) \
    static inline type LCCity##name(LCCityReader *r) { \
        type value = 0; const void *bytes = LCCityTake(r, sizeof(value)); \
        if (bytes) memcpy(&value, bytes, sizeof(value)); \
        return value; \
    }
LC_CITY_READ(Byte, uint8_t)
LC_CITY_READ(Short, uint16_t)
LC_CITY_READ(Word, uint32_t)
LC_CITY_READ(Float, float)
#undef LC_CITY_READ
static inline simd_float2 LCCityPoint(LCCityReader *r) {
    float x = LCCityFloat(r), z = LCCityFloat(r);
    return (simd_float2){x, z};
}
static inline simd_float2 LCXZ(simd_float3 v) { return (simd_float2){v.x,v.z}; }
static inline float LCCross2(simd_float2 a, simd_float2 b) { return a.x*b.y-a.y*b.x; }
static inline BOOL LCInside(simd_float2 point, simd_float2 low, simd_float2 high) {
    return point.x >= low.x && point.x <= high.x && point.y >= low.y && point.y <= high.y;
}
static inline BOOL LCCityCorrupt(NSError * _Nullable * _Nullable error) {
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
    return NO;
}

// MARK: - JSON records

static inline float LCJSONFloat(id _Nullable value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        ? [value floatValue] : NAN;
}
static inline BOOL LCJSONPoint(id _Nullable value, simd_float2 *point) {
    if (![value isKindOfClass:NSArray.class] || [value count]!=2) return NO;
    *point = (simd_float2){LCJSONFloat(value[0]),LCJSONFloat(value[1])};
    return isfinite(point->x) && isfinite(point->y);
}
id _Nullable LCReadCityJSON(NSURL *directory, NSString *name, NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
