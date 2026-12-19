#import "PackModel.h"
#import "Collision.h"

static const float *VectorAt(SCNGeometrySource *source, NSUInteger index) {
    return (const float *)((const uint8_t *)source.data.bytes + source.dataOffset + index * source.dataStride);
}

static void WriteChannel(NSMutableData *stream, const float *values, NSUInteger count, NSUInteger stride, unsigned bits) {
    PackedChannel channel = { .minimum = values[0], .maximum = values[0] };
    for (NSUInteger i = 1; i < count; i++) {
        channel.minimum = fminf(channel.minimum, values[i * stride]);
        channel.maximum = fmaxf(channel.maximum, values[i * stride]);
    }
    if (channel.minimum == channel.maximum) {
        [stream appendBytes:&channel length:sizeof(channel)];
        return;
    }

    NSUInteger bytesPerValue = bits > 8 ? 2 : 1;
    NSMutableData *absolute = [NSMutableData dataWithLength:count * bytesPerValue];
    NSMutableData *deltas = [NSMutableData dataWithLength:absolute.length];
    uint8_t *ab = absolute.mutableBytes, *db = deltas.mutableBytes;
    unsigned mask = (1u << bits) - 1;
    double scale = mask / ((double)channel.maximum - channel.minimum);
    unsigned previous = 0;
    for (NSUInteger i = 0; i < count; i++) {
        unsigned code = (unsigned)lround(((double)values[i * stride] - channel.minimum) * scale);
        unsigned delta = (code - previous) & mask;
        ab[i] = (uint8_t)code;
        db[i] = (uint8_t)delta;
        if (bytesPerValue == 2) {
            ab[count + i] = (uint8_t)(code >> 8);
            db[count + i] = (uint8_t)(delta >> 8);
        }
        previous = code;
    }
    // Select a predictor cheaply. The final model uses a single LZMA stream.
    NSUInteger rawSize = [absolute compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil].length;
    NSUInteger deltaSize = [deltas compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil].length;
    channel.delta = deltaSize < rawSize;
    [stream appendBytes:&channel length:sizeof(channel)];
    [stream appendData:channel.delta ? deltas : absolute];
}

static BOOL WriteSource(NSMutableData *data, SCNGeometry *geometry, NSUInteger stream, NSUInteger count) {
    SCNGeometrySource *source = [geometry geometrySourcesForSemantic:PackedSemantic(stream)].firstObject;
    NSUInteger components = PackedComponentCount(stream);
    if (source.vectorCount != count || !source.floatComponents || source.bytesPerComponent != sizeof(float) ||
        source.componentsPerVector != components) return NO;
    if (stream < 2) {
        NSUInteger width = components * sizeof(float);
        // Keep positions bit-for-bit for hits and bounds, and UVs for texture seams.
        for (NSUInteger i = 0; i < count; i++) [data appendBytes:VectorAt(source, i) length:width];
        return YES;
    }
    const NSUInteger channels = 3;
    NSMutableData *transformed = [NSMutableData dataWithLength:count * channels * sizeof(float)];
    float *vectors = transformed.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) {
        const float *v = VectorAt(source, i);
        float *out = vectors + i * channels;
        for (NSUInteger c = 0; c < components; c++) if (!isfinite(v[c])) return NO;
        simd_float3 direction = simd_make_float3(v[0], v[1], v[2]);
        simd_float2 oct = PackedOctEncode(direction);
        out[0] = oct.x;
        out[1] = oct.y;
        if (stream == 3) {
            if (fabsf(v[3]) != 1 || simd_length_squared(direction) == 0) return NO;
            out[2] = v[3];
        } else {
            // A few exported hulls contain zero normals. Preserve them.
            out[2] = simd_length_squared(direction) > 0;
        }
    }
    for (NSUInteger i = 0; i < channels; i++)
        WriteChannel(data, vectors + i, count, channels, PackedChannelBits(i));
    return YES;
}

static BOOL VerifySource(SCNGeometry *before, SCNGeometry *after, NSUInteger stream) {
    NSString *semantic = PackedSemantic(stream);
    SCNGeometrySource *a = [before geometrySourcesForSemantic:semantic].firstObject;
    SCNGeometrySource *b = [after geometrySourcesForSemantic:semantic].firstObject;
    if (a.vectorCount != b.vectorCount || a.componentsPerVector != b.componentsPerVector) return NO;
    if (stream < 2) {
        NSUInteger width = a.componentsPerVector * sizeof(float);
        for (NSUInteger i = 0; i < a.vectorCount; i++)
            if (memcmp(VectorAt(a, i), VectorAt(b, i), width)) return NO;
    } else {
        for (NSUInteger i = 0; i < a.vectorCount; i++) {
            const float *u = VectorAt(a, i), *v = VectorAt(b, i);
            simd_float3 lhs = simd_make_float3(u[0], u[1], u[2]);
            simd_float3 rhs = simd_make_float3(v[0], v[1], v[2]);
            BOOL directionMatches = simd_length_squared(lhs) == 0 ? simd_length_squared(rhs) == 0
                : simd_dot(simd_normalize(lhs), rhs) >= cosf(0.5f * (float)M_PI / 180);
            if (!directionMatches || (stream == 3 && u[3] != v[3])) {
                fprintf(stderr, "Packed model: %s differs at vertex %lu\n", semantic.UTF8String, i);
                return NO;
            }
        }
    }
    return YES;
}

NSData *PackModel(NSArray<SCNNode *> *nodes) {
    if (!nodes.count) return nil;
    NSMutableArray<NSArray *> *parts = [NSMutableArray arrayWithCapacity:nodes.count];
    NSMutableArray<NSMutableData *> *streams = [NSMutableArray arrayWithCapacity:PackedStreamCount];
    for (NSUInteger i = 0; i < PackedStreamCount; i++) [streams addObject:[NSMutableData data]];
    for (SCNNode *node in nodes) {
        SCNGeometry *geometry = node.geometry;
        if (!geometry.geometryElementCount || geometry.geometryElementCount != geometry.materials.count) return nil;
        NSMutableArray<NSArray *> *runs = [NSMutableArray arrayWithCapacity:geometry.geometryElementCount];
        NSUInteger count = 0;
        for (NSUInteger i = 0; i < geometry.geometryElementCount; i++) {
            SCNGeometryElement *element = [geometry geometryElementAtIndex:i];
            NSUInteger corners = element.primitiveCount * 3;
            if (element.primitiveType != SCNGeometryPrimitiveTypeTriangles || element.bytesPerIndex != sizeof(uint32_t) ||
                !corners || element.data.length != corners * sizeof(uint32_t)) return nil;
            const uint32_t *indices = element.data.bytes;
            for (NSUInteger j = 0; j < corners; j++) if (indices[j] != count + j) return nil;
            count += corners;
            [runs addObject:@[geometry.materials[i].name ?: @"", @(element.primitiveCount)]];
        }
        [parts addObject:@[node.name ?: @"", runs]];
        for (NSUInteger i = 0; i < PackedStreamCount; i++) {
            if (!WriteSource(streams[i], geometry, i, count)) return nil;
        }
    }
    NSArray *model = @[@(PackedModelVersion), parts, streams];
    NSData *archive = [NSPropertyListSerialization dataWithPropertyList:model format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0 error:nil];
    NSData *file = [archive compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:nil];
    NSArray<SCNNode *> *restored = PackedModelNodes(file);
    if (restored.count != nodes.count) return nil;
    for (NSUInteger i = 0; i < nodes.count; i++) {
        SCNNode *a = nodes[i], *b = restored[i];
        SCNGeometry *ga = a.geometry, *gb = b.geometry;
        if (![a.name isEqual:b.name] || ga.geometryElementCount != gb.geometryElementCount) return nil;
        for (NSUInteger j = 0; j < ga.geometryElementCount; j++) {
            if (![ga.materials[j].name isEqual:gb.materials[j].name] ||
                ![[ga geometryElementAtIndex:j].data isEqual:[gb geometryElementAtIndex:j].data]) return nil;
        }
        for (NSUInteger j = 0; j < PackedStreamCount; j++) if (!VerifySource(ga, gb, j)) return nil;
    }
    return file;
}
