#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// Non-owning view of an immutable triangle packet. Its NSData owner must remain
// live for the read. Normal CPU readers use the same bytes SceneKit receives.
typedef struct {
    const void *bytes;
    NSUInteger count;
    uint8_t width;
} MeshIndexSpan;

static inline uint8_t MeshWidthForMaximumIndex(uint32_t maximum) {
    return maximum <= UINT16_MAX ? sizeof(uint16_t) : sizeof(uint32_t);
}

static inline uint32_t MeshIndexAt(MeshIndexSpan span, NSUInteger i) {
    // Loop bounds come from span.count. memcpy also accepts unaligned NSData.
    if (span.width == sizeof(uint16_t)) {
        uint16_t x;
        memcpy(&x, (const uint8_t *)span.bytes + i*sizeof(x), sizeof(x));
        return x;
    }
    uint32_t x;
    memcpy(&x, (const uint8_t *)span.bytes + i*sizeof(x), sizeof(x));
    return x;
}

// Freeze once at the producer boundary. A group in a large mesh can still
// use 16 bits when every actual reference fits. Reject unknown vertices,
// malformed triangles, and empty input before exposing an immutable packet.
static inline NSData * _Nullable MeshFreezeTriangleIndices32(NSData * _Nonnull source,
                                                            NSUInteger vertexCount,
                                                            uint32_t * _Nonnull maximumIndex) {
    NSUInteger bytes = source.length;
    if (!vertexCount || !bytes || bytes % (3*sizeof(uint32_t))) return nil;
    MeshIndexSpan input = {source.bytes, bytes / sizeof(uint32_t), sizeof(uint32_t)};
    uint32_t maximum = 0;
    for (NSUInteger i=0; i<input.count; ++i) {
        uint32_t x = MeshIndexAt(input,i);
        if (x >= vertexCount) return nil;
        if (x > maximum) maximum = x;
    }
    *maximumIndex = maximum;
    if (maximum > UINT16_MAX) return [source copy];
    size_t size = input.count*sizeof(uint16_t);
    uint16_t *compact = malloc(size);
    if (!compact) return nil;
    for (NSUInteger i=0; i<input.count; ++i) compact[i] = (uint16_t)MeshIndexAt(input,i);
    return [NSData dataWithBytesNoCopy:compact length:size freeWhenDone:YES];
}
