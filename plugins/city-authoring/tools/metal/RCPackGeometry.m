#import "CityCook.h"
#include <math.h>
#include <string.h>

static RCPackChannel RCPackReadChannel(SCNGeometry *geometry, NSString *semantic,
                                       NSUInteger vertices, NSUInteger required) {
    SCNGeometrySource *source = [geometry geometrySourcesForSemantic:semantic].firstObject;
    if (!source) return (RCPackChannel){0};
    NSUInteger length = 0, width = source.bytesPerComponent;
    const uint8_t *bytes = MeshAttributeBytes(geometry, source, &length);
    NSUInteger count = MIN(required, source.componentsPerVector);
    NSUInteger stride = source.dataStride ?: width * source.componentsPerVector;
    if (!bytes || !count || vertices > source.vectorCount || !stride ||
        !(width == 1 || ((width == 2 || width == 4) && source.floatComponents)) ||
        source.dataOffset > length || length - source.dataOffset < count * width ||
        (vertices && vertices - 1 > (length - source.dataOffset - count * width) / stride) ||
        (count < required && ![semantic isEqualToString:SCNGeometrySourceSemanticColor]))
        [NSException raise:@"RCPackChannel" format:@"Invalid %@ source in %@", semantic, geometry.name];
    return (RCPackChannel){bytes + source.dataOffset, stride, width, count, source.floatComponents};
}

static uint32_t RCPackIndex(const uint8_t *bytes, NSUInteger width, NSUInteger index) {
    if (width == 2) { uint16_t value; memcpy(&value, bytes + index * 2, sizeof(value)); return value; }
    uint32_t value; memcpy(&value, bytes + index * 4, sizeof(value)); return value;
}

static void RCPackFail(SCNGeometry *geometry, NSString *reason) {
    [NSException raise:@"RCPackGeometry" format:@"%@ in %@", reason, geometry.name];
}

NSData *RCPackGeometry(SCNGeometry *geometry, uint32_t (^materialID)(SCNMaterial *)) {
    if (!geometry || !materialID || geometry.geometryElements.count > UINT16_MAX)
        RCPackFail(geometry, @"Invalid geometry or material resolver");
    SCNGeometrySource *positionSource = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    if (!positionSource || !positionSource.vectorCount || positionSource.vectorCount > UINT32_MAX)
        RCPackFail(geometry, @"Missing or oversized vertex stream");
    NSUInteger vertexCount = positionSource.vectorCount;
    RCPackChannel position = RCPackReadChannel(geometry, SCNGeometrySourceSemanticVertex, vertexCount, 3);
    RCPackChannel normal = RCPackReadChannel(geometry, SCNGeometrySourceSemanticNormal, vertexCount, 3);
    RCPackChannel uv = RCPackReadChannel(geometry, SCNGeometrySourceSemanticTexcoord, vertexCount, 2);
    RCPackChannel color = RCPackReadChannel(geometry, SCNGeometrySourceSemanticColor, vertexCount, 4);
    if (!position.base) RCPackFail(geometry, @"Positions are required");

    RCPMeshHeader header=RCVertexLayout(position,normal,uv,color,(uint32_t)vertexCount,
                                        simd_make_float3(INFINITY),simd_make_float3(-INFINITY));
    for (int axis=0;axis<3;axis++) if (!isfinite(header.extent[axis])) RCPackFail(geometry,@"Position bounds exceed float range");
    for (int axis=0;axis<2;axis++) if (!isfinite(header.uvExtent[axis])) RCPackFail(geometry,@"UV bounds exceed float range");
    NSUInteger vertexStride=header.stride;
    NSArray<SCNMaterial *> *materials = geometry.materials;
    if (!materials.count) RCPackFail(geometry, @"Missing material slots");
    header.partCount = (uint16_t)geometry.geometryElements.count;
    RCPPart *parts = calloc(header.partCount ?: 1, sizeof(*parts));
    if (!parts) RCPackFail(geometry, @"Cannot allocate parts");
    NSUInteger totalIndices = 0;
    BOOL smallIndices = YES;
    for (NSUInteger partIndex = 0; partIndex < header.partCount; ++partIndex) {
        SCNGeometryElement *element = geometry.geometryElements[partIndex];
        if (element.primitiveType != SCNGeometryPrimitiveTypeTriangles || element.primitiveCount <= 0 ||
            (element.bytesPerIndex != 2 && element.bytesPerIndex != 4) ||
            (NSUInteger)element.primitiveCount > UINT32_MAX / 3)
            RCPackFail(geometry, @"Unsupported triangle element");
        NSUInteger count = (NSUInteger)element.primitiveCount * 3;
        if (count > UINT32_MAX || totalIndices > UINT32_MAX - count)
            RCPackFail(geometry, @"Index stream is oversized");
        NSUInteger sourceBytes = count * element.bytesPerIndex;
        if (sourceBytes > element.data.length) RCPackFail(geometry, @"Truncated index data");
        const uint8_t *source = element.data.bytes;
        for (NSUInteger i = 0; i < count; ++i) {
            uint32_t index = RCPackIndex(source, element.bytesPerIndex, i);
            if (index >= vertexCount) RCPackFail(geometry, @"Index exceeds vertex count");
            if (index > UINT16_MAX) smallIndices = NO;
        }
        parts[partIndex] = (RCPPart){materialID(materials[partIndex % materials.count]), (uint32_t)totalIndices,
                                     (uint32_t)count, smallIndices ? 2u : 4u};
        totalIndices += count;
    }
    // Index widths are shared by the concatenated stream; promote every part if any index needs 32 bits.
    for (NSUInteger i = 0; i < header.partCount; ++i) {
        parts[i].width = smallIndices ? 2u : 4u;
        if (parts[i].offset > UINT32_MAX / parts[i].width) RCPackFail(geometry, @"Part offset is oversized");
        parts[i].offset *= parts[i].width; // Metal's indexBufferOffset is measured in bytes.
    }
    NSUInteger indexBytes = totalIndices * (smallIndices ? 2 : 4);
    if (indexBytes > UINT32_MAX) RCPackFail(geometry, @"Cooked index data is oversized");
    header.indexBytes = (uint32_t)indexBytes;
    NSUInteger vertexBytes = vertexCount * vertexStride;
    NSUInteger indexStart = (sizeof(header) + (NSUInteger)header.partCount * sizeof(RCPPart) + vertexBytes + 3) & ~(NSUInteger)3;
    if (vertexCount && vertexBytes / vertexCount != vertexStride) RCPackFail(geometry, @"Vertex data size overflow");
    NSMutableData *data = [NSMutableData dataWithLength:indexStart + indexBytes];
    uint8_t *bytes = data.mutableBytes;
    memcpy(bytes, &header, sizeof(header));
    memcpy(bytes + sizeof(header), parts, (NSUInteger)header.partCount * sizeof(RCPPart));
    free(parts);
    uint8_t *vertices = bytes + sizeof(header) + (NSUInteger)header.partCount * sizeof(RCPPart);
    RCWriteVertices(vertices,&header,position,normal,uv,color,NULL);
    uint8_t *indices = bytes + indexStart;
    NSUInteger cursor = 0;
    for (SCNGeometryElement *element in geometry.geometryElements) {
        const uint8_t *source = element.data.bytes;
        NSUInteger count = (NSUInteger)element.primitiveCount * 3;
        for (NSUInteger i = 0; i < count; ++i) {
            uint32_t index = RCPackIndex(source, element.bytesPerIndex, i);
            if (smallIndices) { uint16_t packed = (uint16_t)index; memcpy(indices + cursor, &packed, sizeof(packed)); cursor += sizeof(packed); }
            else { memcpy(indices + cursor, &index, sizeof(index)); cursor += sizeof(index); }
        }
    }
    return data;
}
