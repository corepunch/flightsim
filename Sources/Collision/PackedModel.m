#import "Collision.h"

static BOOL ReadChannel(NSData *data, NSUInteger *offset, unsigned bits, NSUInteger count,
                        float *values, NSUInteger stride) {
    if (data.length - *offset < sizeof(PackedChannel)) return NO;
    PackedChannel channel;
    memcpy(&channel, (const uint8_t *)data.bytes + *offset, sizeof(channel));
    *offset += sizeof(channel);
    if (!isfinite(channel.minimum) || !isfinite(channel.maximum) || channel.minimum > channel.maximum || channel.delta > 1)
        return NO;
    if (channel.minimum == channel.maximum) {
        for (NSUInteger i = 0; i < count; i++) values[i * stride] = channel.minimum;
        return YES;
    }

    NSUInteger bytesPerValue = bits > 8 ? 2 : 1;
    if (count > (data.length - *offset) / bytesPerValue) return NO;
    const uint8_t *low = (const uint8_t *)data.bytes + *offset;
    const uint8_t *high = low + count;
    *offset += count * bytesPerValue;
    unsigned mask = (1u << bits) - 1;
    unsigned previous = 0;
    double step = ((double)channel.maximum - channel.minimum) / mask;
    for (NSUInteger i = 0; i < count; i++) {
        unsigned code = low[i] | (bytesPerValue == 2 ? (unsigned)high[i] << 8 : 0);
        if (code > mask) return NO;
        if (channel.delta) code = (code + previous) & mask;
        values[i * stride] = (float)(channel.minimum + step * code);
        previous = code;
    }
    return YES;
}

static SCNGeometrySource *ReadSource(NSData *data, NSUInteger *offset, NSUInteger stream, NSUInteger count) {
    NSUInteger components = PackedComponentCount(stream);
    NSUInteger length = count * components * sizeof(float);
    NSData *vectors;
    if (stream < 2) {
        if (length > data.length - *offset) return nil;
        vectors = [data subdataWithRange:NSMakeRange(*offset, length)];
        *offset += length;
    } else {
        NSMutableData *decoded = [NSMutableData dataWithLength:length];
        float *values = decoded.mutableBytes;
        for (NSUInteger channel = 0; channel < 3; channel++) {
            if (!ReadChannel(data, offset, PackedChannelBits(channel), count, values + channel, components)) return nil;
        }
        for (NSUInteger i = 0; i < count; i++) {
            float *v = values + i * components;
            simd_float3 direction = v[2] ? PackedOctDecode(simd_make_float2(v[0], v[1])) : simd_make_float3(0, 0, 0);
            if (stream == 3) v[3] = v[2];
            v[0] = direction.x;
            v[1] = direction.y;
            v[2] = direction.z;
        }
        vectors = decoded;
    }
    return [SCNGeometrySource geometrySourceWithData:vectors semantic:PackedSemantic(stream) vectorCount:count
                                      floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
                                           dataOffset:0 dataStride:components * sizeof(float)];
}

NSArray<SCNNode *> *PackedModelNodes(NSData *file) {
    NSData *payload = [file decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:nil];
    if (!payload) return @[];
    id model = [NSPropertyListSerialization propertyListWithData:payload options:NSPropertyListImmutable format:nil error:nil];
    if (![model isKindOfClass:NSArray.class] || [model count] != 3 || ![model[0] isEqual:@(PackedModelVersion)]) return @[];
    NSArray *parts = model[1], *streams = model[2];
    if (![parts isKindOfClass:NSArray.class] || ![streams isKindOfClass:NSArray.class] || streams.count != PackedStreamCount)
        return @[];
    for (id stream in streams) if (![stream isKindOfClass:NSData.class]) return @[];

    NSUInteger offsets[PackedStreamCount] = {0};
    NSMutableArray<SCNNode *> *nodes = [NSMutableArray arrayWithCapacity:parts.count];
    for (id part in parts) {
        if (![part isKindOfClass:NSArray.class] || [part count] != 2) return @[];
        NSString *name = part[0];
        NSArray *runs = part[1];
        if (![name isKindOfClass:NSString.class] || ![runs isKindOfClass:NSArray.class] || !runs.count) return @[];
        NSMutableArray<SCNGeometryElement *> *elements = [NSMutableArray arrayWithCapacity:runs.count];
        NSMutableArray<SCNMaterial *> *materials = [NSMutableArray arrayWithCapacity:runs.count];
        NSUInteger count = 0;
        for (id run in runs) {
            if (![run isKindOfClass:NSArray.class] || [run count] != 2 || ![run[0] isKindOfClass:NSString.class] ||
                ![run[1] isKindOfClass:NSNumber.class]) return @[];
            NSUInteger triangles = [run[1] unsignedIntegerValue];
            if (!triangles || triangles > (UINT32_MAX - count) / 3 || triangles > payload.length) return @[];
            NSUInteger corners = triangles * 3;
            NSMutableData *indices = [NSMutableData dataWithLength:corners * sizeof(uint32_t)];
            uint32_t *index = indices.mutableBytes;
            for (NSUInteger i = 0; i < corners; i++) index[i] = (uint32_t)(count + i);
            count += corners;
            [elements addObject:[SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                               primitiveCount:triangles bytesPerIndex:sizeof(uint32_t)]];
            SCNMaterial *material = [SCNMaterial material];
            material.name = run[0];
            [materials addObject:material];
        }
        NSMutableArray<SCNGeometrySource *> *sources = [NSMutableArray arrayWithCapacity:PackedStreamCount];
        for (NSUInteger i = 0; i < PackedStreamCount; i++) {
            SCNGeometrySource *source = ReadSource(streams[i], &offsets[i], i, count);
            if (!source) return @[];
            [sources addObject:source];
        }
        SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
        geometry.materials = materials;
        SCNNode *node = [SCNNode nodeWithGeometry:geometry];
        node.name = name;
        [nodes addObject:node];
    }
    for (NSUInteger i = 0; i < PackedStreamCount; i++) {
        if (offsets[i] != [streams[i] length]) return @[];
    }
    return nodes;
}
