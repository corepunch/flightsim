#import "CityCook.h"

#ifndef RC_DIRECT
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static void RCWeldInvalid(NSString *reason) {
    [NSException raise:NSInvalidArgumentException format:@"Invalid packed mesh: %@", reason];
}

static void RCWeldAllocationFailure(void) {
    [NSException raise:NSMallocException format:@"Cannot allocate packed mesh weld storage"];
}

static uint64_t RCWeldHash(const uint8_t *bytes, NSUInteger length) {
    uint64_t hash = UINT64_C(1469598103934665603);
    for (NSUInteger i = 0; i < length; ++i) {
        hash ^= bytes[i];
        hash *= UINT64_C(1099511628211);
    }
    hash ^= hash >> 32;
    hash *= UINT64_C(0xd6e8feb86659fd93);
    return hash ^ (hash >> 32);
}

static uint32_t RCWeldReadIndex(const uint8_t *source, uint32_t width) {
    if (width == 2) {
        uint16_t value;
        memcpy(&value, source, sizeof(value));
        return value;
    }
    uint32_t value;
    memcpy(&value, source, sizeof(value));
    return value;
}

NSData *RCWeld(NSData *data) {
    if (data.length < sizeof(RCPMeshHeader)) RCWeldInvalid(@"truncated header");
    const uint8_t *source = data.bytes;
    RCPMeshHeader header;
    memcpy(&header, source, sizeof(header));

    NSUInteger partsBytes = (NSUInteger)header.partCount * sizeof(RCPPart);
    NSUInteger vertexBytes = (NSUInteger)header.vertices * header.stride;
    if (!header.stride || partsBytes / sizeof(RCPPart) != header.partCount ||
        (header.vertices && vertexBytes / header.vertices != header.stride) ||
        partsBytes > data.length - sizeof(header) ||
        vertexBytes > data.length - sizeof(header) - partsBytes) {
        RCWeldInvalid(@"vertex or part range exceeds data");
    }
    NSUInteger verticesOffset = sizeof(header) + partsBytes;
    NSUInteger indicesOffset = (verticesOffset + vertexBytes + 3) & ~(NSUInteger)3;
    if (indicesOffset > data.length || header.indexBytes > data.length - indicesOffset)
        RCWeldInvalid(@"index range exceeds data");

    const RCPPart *parts = (const RCPPart *)(source + sizeof(header));
    const uint8_t *vertices = source + verticesOffset;
    const uint8_t *indices = source + indicesOffset;
    uint64_t totalIndices = 0;
    for (NSUInteger part = 0; part < header.partCount; ++part) {
        const RCPPart *record = &parts[part];
        if (record->width != 2 && record->width != 4) RCWeldInvalid(@"invalid index width");
        uint64_t end = (uint64_t)record->offset + (uint64_t)record->count * record->width;
        if (end > header.indexBytes || totalIndices + record->count > UINT32_MAX)
            RCWeldInvalid(@"part index range exceeds data");
        totalIndices += record->count;
    }

    uint64_t possibleUnique64 = MIN((uint64_t)header.vertices, totalIndices);
    if (possibleUnique64 > SIZE_MAX / header.stride || possibleUnique64 > SIZE_MAX / 2)
        RCWeldInvalid(@"weld storage size overflow");
    NSUInteger tableCapacity = 1;
    NSUInteger wanted = (NSUInteger)possibleUnique64 * 2;
    while (tableCapacity < wanted) {
        if (tableCapacity > SIZE_MAX / 2) RCWeldInvalid(@"hash table size overflow");
        tableCapacity <<= 1;
    }

    uint32_t *table = calloc(tableCapacity, sizeof(*table));
    uint32_t *remap = malloc((NSUInteger)header.vertices * sizeof(*remap));
    NSUInteger scratchBytes = (NSUInteger)possibleUnique64 * header.stride;
    uint8_t *compactVertices = scratchBytes ? malloc(scratchBytes) : NULL;
    if (!table || (header.vertices && !remap) || (scratchBytes && !compactVertices)) {
        free(table);
        free(remap);
        free(compactVertices);
        RCWeldAllocationFailure();
    }
    for (uint32_t i = 0; i < header.vertices; ++i) remap[i] = UINT32_MAX;

    uint32_t uniqueCount = 0;
    for (NSUInteger part = 0; part < header.partCount; ++part) {
        const RCPPart *record = &parts[part];
        const uint8_t *partIndices = indices + record->offset;
        for (uint32_t i = 0; i < record->count; ++i) {
            uint32_t oldIndex = RCWeldReadIndex(partIndices + (NSUInteger)i * record->width,
                                                record->width);
            if (oldIndex >= header.vertices) {
                free(table); free(remap); free(compactVertices);
                RCWeldInvalid(@"vertex index exceeds vertex count");
            }
            if (remap[oldIndex] != UINT32_MAX) continue;
            const uint8_t *row = vertices + (NSUInteger)oldIndex * header.stride;
            NSUInteger slot = (NSUInteger)RCWeldHash(row, header.stride) & (tableCapacity - 1);
            while (table[slot]) {
                uint32_t candidateIndex = table[slot] - 1;
                const uint8_t *candidate = compactVertices + (NSUInteger)candidateIndex * header.stride;
                if (!memcmp(row, candidate, header.stride)) {
                    remap[oldIndex] = candidateIndex;
                    break;
                }
                slot = (slot + 1) & (tableCapacity - 1);
            }
            if (remap[oldIndex] == UINT32_MAX) {
                uint32_t compactIndex = uniqueCount++;
                memcpy(compactVertices + (NSUInteger)compactIndex * header.stride,
                       row, header.stride);
                table[slot] = compactIndex + 1;
                remap[oldIndex] = compactIndex;
            }
        }
    }
    free(table);
    if (uniqueCount == header.vertices) {
        free(remap);
        free(compactVertices);
        return data;
    }

    uint32_t width = uniqueCount <= (uint32_t)UINT16_MAX + 1 ? 2 : 4;
    uint64_t newIndexBytes64 = totalIndices * width;
    uint64_t newVertexBytes64 = (uint64_t)uniqueCount * header.stride;
    uint64_t newIndicesOffset64 = (sizeof(header) + partsBytes + newVertexBytes64 + 3) & ~UINT64_C(3);
    if (newIndexBytes64 > UINT32_MAX || newIndicesOffset64 > SIZE_MAX ||
        newIndexBytes64 > SIZE_MAX - newIndicesOffset64) {
        free(remap); free(compactVertices);
        RCWeldInvalid(@"compacted mesh size overflow");
    }

    NSUInteger newIndicesOffset = (NSUInteger)newIndicesOffset64;
    NSMutableData *result = [NSMutableData dataWithLength:newIndicesOffset + (NSUInteger)newIndexBytes64];
    uint8_t *destination = result.mutableBytes;
    header.vertices = uniqueCount;
    header.indexBytes = (uint32_t)newIndexBytes64;
    memcpy(destination, &header, sizeof(header));
    memcpy(destination + sizeof(header), parts, partsBytes);
    uint8_t *newVertices = destination + sizeof(header) + partsBytes;
    if (newVertexBytes64) memcpy(newVertices, compactVertices, (NSUInteger)newVertexBytes64);

    RCPPart *newParts = (RCPPart *)(destination + sizeof(header));
    NSUInteger outputIndex = 0;
    for (NSUInteger part = 0; part < header.partCount; ++part) {
        RCPPart record = parts[part];
        const uint8_t *partIndices = indices + record.offset;
        newParts[part].offset = (uint32_t)(outputIndex * width);
        newParts[part].width = width;
        for (uint32_t i = 0; i < record.count; ++i) {
            uint32_t oldIndex = RCWeldReadIndex(partIndices + (NSUInteger)i * record.width,
                                                record.width);
            uint32_t compactIndex = remap[oldIndex];
            uint8_t *out = destination + newIndicesOffset + outputIndex * width;
            if (width == 2) {
                uint16_t value = (uint16_t)compactIndex;
                memcpy(out, &value, sizeof(value));
            } else {
                memcpy(out, &compactIndex, sizeof(compactIndex));
            }
            ++outputIndex;
        }
    }
    free(remap);
    free(compactVertices);
    return result;
}
#endif
