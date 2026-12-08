#import "Render.h"
#import <ImageIO/ImageIO.h>

typedef struct {
    NSUInteger width, height, stride;
    NSData *pixels;
    BOOL bigEndian;
} TerrainRaster;

typedef struct {
    TerrainRaster elevation, surround;
    NSURL *treeSprite, *buildings;
    NSUInteger treeSpriteRows;
    float width, heightUnit, heightOffset, surroundWidth, surroundHeightOffset;
    float treeSpacing, surroundTreeSpacing;
    NSUInteger cells, step;
} TerrainMapData;

static CGImageRef ReadRaster(NSURL *url) CF_RETURNS_RETAINED {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return NULL;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    return image;
}

static TerrainRaster ReadMask(NSURL *url) {
    CGImageRef image = ReadRaster(url);
    if (!image) return (TerrainRaster){0};
    NSUInteger width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    BOOL decoded = context != NULL;
    if (decoded) {
        CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
        CGContextRelease(context);
    }
    CGImageRelease(image);
    return (TerrainRaster){.width = width, .height = height, .stride = width, .pixels = decoded ? pixels : nil};
}

static TerrainRaster ReadTreeTint(NSURL *url) {
    CGImageRef image = ReadRaster(url);
    if (!image) return (TerrainRaster){0};
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    // Sample a canopy-sized patch and keep the CPU raster small during loading.
    double scale = fmin(1.0, 1024.0 / MAX(width, height));
    width = MAX(1, lround(width * scale));
    height = MAX(1, lround(height * scale));
    size_t stride = width * sizeof(simd_uchar4);
    NSMutableData *pixels = [NSMutableData dataWithLength:stride * height];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, stride, space,
                                                 kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context) {
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
        CGContextRelease(context);
    }
    CGImageRelease(image);
    return (TerrainRaster){.width = width, .height = height, .stride = stride, .pixels = context ? pixels : nil};
}

static TerrainRaster ReadElevation(NSURL *url) {
    CGImageRef image = ReadRaster(url);
    if (!image) return (TerrainRaster){0};
    TerrainRaster raster = {0};
    if (CGImageGetBitsPerPixel(image) == 16 && CGImageGetBitsPerComponent(image) == 16) {
        raster = (TerrainRaster){CGImageGetWidth(image), CGImageGetHeight(image), CGImageGetBytesPerRow(image),
            CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image))),
            (CGImageGetBitmapInfo(image) & kCGBitmapByteOrderMask) == kCGBitmapByteOrder16Big};
    }
    CGImageRelease(image);
    if (raster.pixels.length < raster.stride * raster.height) return (TerrainRaster){0};
    return raster;
}

static TerrainMapData ReadTerrainMapData(NSURL *metadata) {
    NSURL *directory = metadata.URLByDeletingLastPathComponent;
    NSData *json = [NSData dataWithContentsOfURL:metadata];
    NSDictionary *map = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL] : nil;
    NSString *heightmap = JSONString(map, @"heightmap");
    NSString *surround = JSONString(map, @"surroundHeightmap");
    NSString *sprite = JSONString(map, @"treeSprite");
    NSString *buildings = JSONString(map, @"buildings");
    float sampleSpacing = JSONFloat(map, @"elevationSampleSpacingMetres", 0);
    TerrainMapData data = {
        .treeSpriteRows = (NSUInteger)MAX(1, MIN(16, JSONInt(map, @"treeSpriteRows", 1))),
        .treeSprite = sprite.length ? [directory URLByAppendingPathComponent:sprite].URLByStandardizingPath : nil,
        .buildings = buildings.length ? [directory URLByAppendingPathComponent:buildings] : nil,
        .width = JSONFloat(map, @"sideMetres", 0),
        .heightUnit = JSONFloat(map, @"heightUnit", 0),
        .heightOffset = JSONFloat(map, @"heightOffsetMetres", 0),
        .surroundWidth = JSONFloat(map, @"surroundWidthMetres", 0),
        .surroundHeightOffset = JSONFloat(map, @"surroundHeightOffsetMetres", 0),
        .treeSpacing = fmaxf(1, JSONFloat(map, @"treeSpacingMetres", 10)),
        .surroundTreeSpacing = fmaxf(1, JSONFloat(map, @"surroundTreeSpacingMetres", 24)),
    };
    if (!heightmap.length || !(data.width > 0) || !(sampleSpacing > 0) || !(data.heightUnit > 0))
        return (TerrainMapData){0};
    data.elevation = ReadElevation([directory URLByAppendingPathComponent:heightmap]);
    NSUInteger samples = data.elevation.width;
    float cells = roundf(data.width / sampleSpacing);
    if (!(cells >= 1 && cells < samples) || samples != data.elevation.height || (samples - 1) % (NSUInteger)cells)
        return (TerrainMapData){0};
    data.cells = (NSUInteger)cells;
    data.step = (samples - 1) / data.cells;
    if (surround.length && data.surroundWidth > data.width)
        data.surround = ReadElevation([directory URLByAppendingPathComponent:surround]);
    return data;
}

static float Elevation(TerrainMapData map, TerrainRaster raster, NSUInteger x, NSUInteger z) {
    const uint8_t *sample = (const uint8_t *)raster.pixels.bytes + z * raster.stride + x * 2;
    uint16_t value = raster.bigEndian ? (sample[0] << 8) | sample[1] : sample[0] | (sample[1] << 8);
    return map.heightUnit * value;
}

static float GroundHeight(TerrainMapData map, simd_float2 uv) {
    // Match the diagonal used by AddGroundQuad so trees sit on the rendered triangles.
    NSUInteger cells = map.cells, step = map.step;
    simd_float2 grid = uv * cells;
    NSUInteger column = MIN((NSUInteger)grid.x, cells - 1);
    NSUInteger row = MIN((NSUInteger)grid.y, cells - 1);
    simd_float2 f = grid - simd_make_float2(column, row);
    NSUInteger x = column * step, z = row * step;
    float b = Elevation(map, map.elevation, x + step, z), c = Elevation(map, map.elevation, x, z + step);
    if (f.x + f.y <= 1) return map.heightOffset + Elevation(map, map.elevation, x, z) * (1 - f.x - f.y) + b * f.x + c * f.y;
    return map.heightOffset + Elevation(map, map.elevation, x + step, z + step) * (f.x + f.y - 1) + b * (1 - f.y) + c * (1 - f.x);
}

static simd_float2 PerimeterUV(NSUInteger cells, NSUInteger index) {
    float t = (index % cells) / (float)cells;
    simd_float2 edges[] = {{t, 0}, {1, t}, {1 - t, 1}, {0, 1 - t}};
    return edges[index / cells];
}

static float RingHeight(TerrainMapData map, NSUInteger ring, NSUInteger i) {
    if (!ring) return GroundHeight(map, PerimeterUV(map.cells, i));
    return map.surroundHeightOffset + Elevation(map, map.surround, i, ring - 1);
}

static float SurroundHeight(TerrainMapData map, simd_float2 xz) {
    float halfWidth = fmaxf(fabsf(xz.x), fabsf(xz.y));
    NSUInteger rings = map.surround.height, perimeter = 4 * map.cells;
    float radial = (2 * halfWidth - map.width) / (map.surroundWidth - map.width) * rings;
    NSUInteger ring = MIN((NSUInteger)radial, rings - 1);
    float t = radial - ring;
    simd_float2 p = xz / halfWidth;
    float edge;
    if (fabsf(p.y) >= fabsf(p.x))
        edge = p.y < 0 ? (1 + p.x) * 0.5f : 2 + (1 - p.x) * 0.5f;
    else
        edge = p.x > 0 ? 1 + (1 + p.y) * 0.5f : 3 + (1 - p.y) * 0.5f;
    float index = edge * map.cells, along = index - floorf(index);
    NSUInteger i = (NSUInteger)index % perimeter, next = (i + 1) % perimeter;
    float ringSpacing = (map.surroundWidth - map.width) / rings;
    float innerWidth = map.width + ring * ringSpacing, outerWidth = innerWidth + ringSpacing;
    float d = along * (2 * halfWidth);
    float b = RingHeight(map, ring + 1, i), c = RingHeight(map, ring, next);
    // Interpolate across the same diagonal used by SurroundGround.
    if (d <= (1 - t) * innerWidth) {
        float w = d / innerWidth;
        return RingHeight(map, ring, i) * (1 - t - w) + b * t + c * w;
    }
    float w = (d - (1 - t) * innerWidth) / outerWidth;
    return RingHeight(map, ring + 1, next) * w + b * (t - w) + c * (1 - t);
}

static float TreeGroundHeight(TerrainMapData map, simd_float2 xz, BOOL surround) {
    float width = surround ? map.surroundWidth : map.width;
    xz = simd_clamp(xz, -0.5f * width, 0.5f * width);
    if (surround && fmaxf(fabsf(xz.x), fabsf(xz.y)) >= map.width * 0.5f)
        return SurroundHeight(map, xz);
    return GroundHeight(map, xz / map.width + 0.5f);
}

static float TreeSlopeLight(TerrainMapData map, simd_float2 xz, BOOL surround, simd_float3 sun) {
    // The sprites use their own shader, so match the ground's directional shade at the root.
    float step = 0.5f * map.width / map.cells;
    simd_float2 east = {step, 0}, south = {0, step};
    float dx = TreeGroundHeight(map, xz + east, surround) - TreeGroundHeight(map, xz - east, surround);
    float dz = TreeGroundHeight(map, xz + south, surround) - TreeGroundHeight(map, xz - south, surround);
    simd_float3 normal = simd_normalize((simd_float3){-dx, 2 * step, -dz});
    return 0.3f + 0.7f * simd_clamp(simd_dot(normal, sun) / fmaxf(sun.y, 0.1f), 0.0f, 1.0f);
}

static float MaskCover(TerrainRaster mask, simd_float2 uv) {
    simd_float2 extent = simd_make_float2(mask.width, mask.height);
    simd_float2 pixel = simd_clamp(uv * extent - 0.5f, 0.0f, extent - 1.0f);
    simd_uint2 lo = __builtin_convertvector(pixel, simd_uint2), hi = simd_min(lo + 1, __builtin_convertvector(extent - 1.0f, simd_uint2));
    simd_float2 blend = pixel - __builtin_convertvector(lo, simd_float2);
    const uint8_t *values = mask.pixels.bytes;
    float a = values[lo.y * mask.stride + lo.x], b = values[lo.y * mask.stride + hi.x];
    float c = values[hi.y * mask.stride + lo.x], d = values[hi.y * mask.stride + hi.x];
    return ((a * (1 - blend.x) + b * blend.x) * (1 - blend.y) + (c * (1 - blend.x) + d * blend.x) * blend.y) / 255;
}

static float ForestRandom(uint32_t value) {
    value = (value ^ (value >> 16)) * 0x7feb352du;
    value = (value ^ (value >> 15)) * 0x846ca68bu;
    return (value ^ (value >> 16)) / 4294967296.0;
}

static float TreeLinearChannel(float value) {
    return value <= 0.04045f ? value / 12.92f : powf((value + 0.055f) / 1.055f, 2.4f);
}

static simd_float3 TreeTint(TerrainRaster raster, simd_float2 uv) {
    if (!raster.pixels) return (simd_float3){0.025f, 0.038f, 0.019f};
    simd_float2 extent = simd_make_float2(raster.width, raster.height);
    simd_uint2 pixel = __builtin_convertvector(simd_clamp(uv * extent, 0.0f, extent - 1.0f), simd_uint2);
    const uint8_t *row = (const uint8_t *)raster.pixels.bytes + pixel.y * raster.stride;
    const simd_uchar4 *samples = (const simd_uchar4 *)row;
    simd_float3 rgb = __builtin_convertvector(samples[pixel.x].xyz, simd_float3) / 255.0f;
    return (simd_float3){TreeLinearChannel(rgb.x), TreeLinearChannel(rgb.y), TreeLinearChannel(rgb.z)};
}

typedef struct {
    simd_float3 position, normal;
    simd_float2 uv, detailUV;
} GroundVertex;

static SCNNode *TexturedNode(NSData *vertices, NSData *indices, SCNMaterial *material, BOOL roofDetail) {
    NSUInteger count = vertices.length / sizeof(GroundVertex);
    NSArray *sources = @[
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticVertex
            vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(GroundVertex, position) dataStride:sizeof(GroundVertex)],
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticNormal
            vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(GroundVertex, normal) dataStride:sizeof(GroundVertex)],
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticTexcoord
            vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(GroundVertex, uv) dataStride:sizeof(GroundVertex)],
    ];
    if (roofDetail) {
        SCNGeometrySource *detail = [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticTexcoord
            vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(GroundVertex, detailUV) dataStride:sizeof(GroundVertex)];
        sources = [sources arrayByAddingObject:detail];
    }
    SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
        primitiveCount:indices.length / (3 * sizeof(uint32_t)) bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:@[element]];
    geometry.materials = @[material];
    return [SCNNode nodeWithGeometry:geometry];
}

typedef struct {
    simd_float3 position;
    simd_float2 uv;
    simd_float4 color;
} TreeSpriteVertex;

static float TreeSpriteAspect(NSURL *url, NSUInteger rows) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return 0;
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CFRelease(source);
    float width = [properties[(__bridge NSString *)kCGImagePropertyPixelWidth] floatValue];
    float height = [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] floatValue];
    return height > 0 ? width * rows / (4 * height) : 0;
}

static void AddTreeSprite(NSMutableData *vertices, NSMutableData *indices,
                          simd_float3 base, float height, NSUInteger atlasRows, float aspect,
                          simd_float3 tint, simd_float3 sun, uint32_t seed) {
    float turn = ForestRandom(seed ^ 0x78a31d5bu) * (M_PI / 3);
    float halfWidth = height * aspect * 0.5f;
    const NSUInteger columns = 4;
    NSUInteger variants = columns * atlasRows;
    NSUInteger variant = MIN(variants - 1, (NSUInteger)(variants * ForestRandom(seed ^ 0x1635dff1u)));
    NSUInteger column = variant % columns, row = variant / columns;
    float left = column / (float)columns, right = (column + 1) / (float)columns;
    float upper = row / (float)atlasRows, lower = (row + 1) / (float)atlasRows;
    simd_float3 top = base + (simd_float3){0, height, 0};
    float brightness = 0.85f + 0.30f * ForestRandom(seed ^ 0x9e3779b9u);
    const simd_float3 tipColor = tint * brightness;
    const simd_float3 baseColor = tipColor * 0.5f;

    // Three upright planes share the trunk and keep their orientation as the camera moves.
    for (int plane = 0; plane < 3; plane++) {
        float angle = turn + plane * (M_PI / 3);
        simd_float3 across = {cosf(angle), 0, sinf(angle)};
        simd_float3 side = across * halfWidth;
        // Pack side light separately so the crossed cards agree even as their RGB fades vertically.
        float sideLight = 0.5f * simd_dot(across, sun);
        float leftLight = 0.5f - sideLight, rightLight = 0.5f + sideLight;
        uint16_t first = (uint16_t)(vertices.length / sizeof(TreeSpriteVertex));
        TreeSpriteVertex quad[] = {
            {base - side, {left, lower}, simd_make_float4(baseColor, leftLight)},
            {base + side, {right, lower}, simd_make_float4(baseColor, rightLight)},
            {top - side, {left, upper}, simd_make_float4(tipColor, leftLight)},
            {top + side, {right, upper}, simd_make_float4(tipColor, rightLight)},
        };
        uint16_t faces[] = {first, first + 1, first + 2, first + 2, first + 1, first + 3};
        [vertices appendBytes:quad length:sizeof(quad)];
        [indices appendBytes:faces length:sizeof(faces)];
    }
}

static SCNNode *TreeSpritePatch(NSMutableData *vertices, NSData *indices, SCNMaterial *material, float fogEnd) {
    NSUInteger count = vertices.length / sizeof(TreeSpriteVertex);
    TreeSpriteVertex *v = vertices.mutableBytes;
    simd_float3 lo = v[0].position, hi = lo;
    for (NSUInteger i = 1; i < count; i++) {
        lo = simd_min(lo, v[i].position);
        hi = simd_max(hi, v[i].position);
    }
    simd_float3 centre = (lo + hi) * 0.5f;
    for (NSUInteger i = 0; i < count; i++) v[i].position -= centre;
    NSArray *sources = @[
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticVertex
            vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(TreeSpriteVertex, position) dataStride:sizeof(TreeSpriteVertex)],
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticTexcoord
            vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(TreeSpriteVertex, uv) dataStride:sizeof(TreeSpriteVertex)],
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticColor
            vectorCount:count floatComponents:YES componentsPerVector:4 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(TreeSpriteVertex, color) dataStride:sizeof(TreeSpriteVertex)],
    ];
    SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indices
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:indices.length / (3 * sizeof(uint16_t))
        bytesPerIndex:sizeof(uint16_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:@[element]];
    geometry.materials = @[material];
    // Keep the patch until even the nearest corner is fully fogged.
    if (fogEnd > 0) {
        geometry.levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:nil
            worldSpaceDistance:fogEnd + simd_length(hi - centre)]];
    }
    SCNNode *patch = [SCNNode nodeWithGeometry:geometry];
    patch.simdPosition = centre;
    return patch;
}

static SCNNode *TerrainForest(TerrainMapData map, TerrainRaster maskImage, NSURL *groundImage,
                              SCNMaterial *material, BOOL surround, float aspect, simd_float3 sun, float fogEnd) {
    float width = surround ? map.surroundWidth : map.width;
    TerrainRaster tint = ReadTreeTint(groundImage);
    float spacing = surround ? map.surroundTreeSpacing : map.treeSpacing;
    NSUInteger slots = MAX(1, (NSUInteger)ceilf(width / spacing));
    enum { Chunk = 32 };
    SCNNode *forest = [SCNNode node];
    forest.name = @"Satellite forest";
    for (NSUInteger row = 0; row < slots; row += Chunk) {
        for (NSUInteger column = 0; column < slots; column += Chunk) {
            NSMutableData *vertices = [NSMutableData data], *indices = [NSMutableData data];
            for (NSUInteger z = row; z < MIN(row + Chunk, slots); z++) {
                for (NSUInteger x = column; x < MIN(column + Chunk, slots); x++) {
                    uint32_t seed = (uint32_t)(z * slots + x) * 4 + 1;
                    simd_float2 jitter = simd_make_float2(ForestRandom(seed), ForestRandom(seed + 1));
                    simd_float2 uv = (simd_make_float2(x, z) + 0.15f + 0.7f * jitter) / slots;
                    simd_float2 xz = (uv - 0.5f) * width;
                    if (surround && fmaxf(fabsf(xz.x), fabsf(xz.y)) < map.width * 0.5f) continue;
                    float cover = MaskCover(maskImage, uv);
                    if (cover <= 0.08f || ForestRandom(seed + 3) >= 0.68f * cover) continue;
                    float height = (8 + 8 * ForestRandom(seed + 2)) * (0.25f + 0.75f * cover);
                    float ground = surround ? SurroundHeight(map, xz) : GroundHeight(map, uv);
                    // Scale the buried foot with tree height so saplings remain visible.
                    float sink = fminf(1.5f, height * 0.1f);
                    simd_float3 base = {xz.x, ground - sink, xz.y};
                    float cardHeight = (height + sink) * 1.1f;
                    simd_float3 color = TreeTint(tint, uv) * TreeSlopeLight(map, xz, surround, sun);
                    AddTreeSprite(vertices, indices, base, cardHeight, map.treeSpriteRows, aspect, color, sun, seed);
                }
            }
            if (!indices.length) continue;
            SCNNode *chunk = TreeSpritePatch(vertices, indices, material, fogEnd);
            chunk.castsShadow = NO;
            chunk.categoryBitMask = RenderCategoryBackground;
            [forest addChildNode:chunk];
        }
    }
    return forest;
}

static SCNNode *GroundNode(NSMutableData *vertices, NSData *indices, NSURL *image) {
    GroundVertex *v = vertices.mutableBytes;
    const uint32_t *faces = indices.bytes;
    NSUInteger count = vertices.length / sizeof(*v), indexCount = indices.length / sizeof(*faces);
    for (NSUInteger i = 0; i < indexCount; i += 3) {
        GroundVertex *a = v + faces[i], *b = v + faces[i + 1], *c = v + faces[i + 2];
        simd_float3 normal = simd_cross(b->position - a->position, c->position - a->position);
        a->normal += normal;
        b->normal += normal;
        c->normal += normal;
    }
    for (NSUInteger i = 0; i < count; i++) v[i].normal = simd_normalize(v[i].normal);
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelPhysicallyBased;
    material.diffuse.contents = image;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 8;
    material.roughness.contents = @1;
    material.metalness.contents = @0;
    return TexturedNode(vertices, indices, material, NO);
}

static void AddGroundQuad(NSMutableData *indices, uint32_t a, uint32_t b, uint32_t c, uint32_t d) {
    uint32_t faces[] = {a, c, b, b, c, d};
    [indices appendBytes:faces length:sizeof(faces)];
}

static SCNNode *CentralGround(TerrainMapData map, NSURL *image) {
    NSUInteger side = map.cells + 1;
    NSMutableData *vertices = [NSMutableData dataWithLength:side * side * sizeof(GroundVertex)];
    GroundVertex *v = vertices.mutableBytes;
    NSMutableData *indices = [NSMutableData dataWithCapacity:map.cells * map.cells * 6 * sizeof(uint32_t)];
    for (NSUInteger z = 0; z < side; z++) {
        for (NSUInteger x = 0; x < side; x++) {
            simd_float2 uv = simd_make_float2(x, z) / map.cells;
            simd_float2 xz = (uv - 0.5f) * map.width;
            uint32_t i = (uint32_t)(z * side + x);
            v[i] = (GroundVertex){ .position = {xz.x, map.heightOffset + Elevation(map, map.elevation, x * map.step, z * map.step), xz.y}, .uv = uv };
            if (x + 1 < side && z + 1 < side) AddGroundQuad(indices, i, i + 1, (uint32_t)(i + side), (uint32_t)(i + side + 1));
        }
    }
    return GroundNode(vertices, indices, image);
}

static SCNNode *SurroundGround(TerrainMapData map, NSURL *image) {
    NSUInteger perimeter = 4 * map.cells, rings = map.surround.height;
    if (map.surround.width != perimeter || !rings) return nil;
    NSMutableData *vertices = [NSMutableData dataWithLength:(rings + 1) * perimeter * sizeof(GroundVertex)];
    GroundVertex *v = vertices.mutableBytes;
    NSMutableData *indices = [NSMutableData dataWithCapacity:rings * perimeter * 6 * sizeof(uint32_t)];
    for (NSUInteger ring = 0; ring <= rings; ring++) {
        float width = map.width + (map.surroundWidth - map.width) * ring / rings;
        for (NSUInteger i = 0; i < perimeter; i++) {
            simd_float2 xz = (PerimeterUV(map.cells, i) - 0.5f) * width;
            float y = RingHeight(map, ring, i);
            uint32_t inner = (uint32_t)(ring * perimeter + i);
            v[inner] = (GroundVertex){ .position = {xz.x, y, xz.y}, .uv = xz / map.surroundWidth + 0.5f };
            if (ring < rings) {
                uint32_t next = (uint32_t)(ring * perimeter + (i + 1) % perimeter);
                AddGroundQuad(indices, inner, (uint32_t)(inner + perimeter), next, (uint32_t)(next + perimeter));
            }
        }
    }
    return GroundNode(vertices, indices, image);
}

static void SetTerrainTexture(SCNMaterialProperty *slot, NSURL *image, SCNWrapMode wrap) {
    slot.contents = image;
    slot.wrapS = slot.wrapT = wrap;
    slot.mipFilter = SCNFilterModeLinear;
    slot.maxAnisotropy = 8;
}

// MARK: - Terrain buildings

typedef struct {
    uint32_t start, end, ridge;
} BuildingWall;

typedef struct {
    NSData *points, *walls, *roofTriangles;
    NSUInteger outlineCount;
    NSInteger front, tint;
    float height, rise, halfSpan;
    simd_float2 ridgeCenter, ridgeNormal;
} BuildingPlan;

typedef struct {
    NSMutableData *vertices, *indices;
} BuildingMesh;

enum { BuildingPaletteCount = 16 };

typedef NS_ENUM(NSUInteger, BuildingFacade) {
    BuildingFront, BuildingSide, BuildingEntrance, BuildingFacadeCount
};

static float BuildingNumber(NSArray *values, NSUInteger index) {
    id value = index < values.count ? values[index] : nil;
    return [value isKindOfClass:NSNumber.class] ? [value floatValue] : NAN;
}

static BOOL BuildingPoint(id value, simd_float2 *point) {
    if (![value isKindOfClass:NSArray.class] || [value count] != 2) return NO;
    *point = simd_make_float2(BuildingNumber(value, 0), BuildingNumber(value, 1));
    return isfinite(point->x) && isfinite(point->y);
}

static BOOL BuildingIndex(NSArray *values, NSUInteger slot, NSUInteger count, uint32_t *index) {
    float value = BuildingNumber(values, slot);
    if (!(value >= 0 && value < count && value == floorf(value))) return NO;
    *index = (uint32_t)value;
    return YES;
}

static BuildingPlan ReadBuildingPlan(id json, NSUInteger paletteCount) {
    NSArray *points = JSONArray(json, @"points");
    NSArray *walls = JSONArray(json, @"walls");
    NSArray *roof = JSONArray(json, @"roofTriangles");
    int outlineCount = JSONInt(json, @"outlineCount", 0);
    int front = JSONInt(json, @"front", -1);
    int tint = JSONInt(json, @"tint", -1);
    float height = JSONFloat(json, @"height", 0);
    if (points.count < 3 || roof.count < 3 || roof.count % 3 || outlineCount < 3 ||
        (NSUInteger)outlineCount > walls.count || front < -1 || front >= outlineCount ||
        tint < 0 || (NSUInteger)tint >= paletteCount || !(height > 0) || !isfinite(height))
        return (BuildingPlan){0};

    NSMutableData *positions = [NSMutableData dataWithLength:points.count * sizeof(simd_float2)];
    simd_float2 *position = positions.mutableBytes;
    for (id value in points) {
        if (!BuildingPoint(value, position++)) return (BuildingPlan){0};
    }
    NSMutableData *edges = [NSMutableData dataWithLength:walls.count * sizeof(BuildingWall)];
    BuildingWall *wall = edges.mutableBytes;
    for (id edge in walls) {
        if (![edge isKindOfClass:NSArray.class] || ([edge count] != 2 && [edge count] != 3) ||
            !BuildingIndex(edge, 0, points.count, &wall->start) ||
            !BuildingIndex(edge, 1, points.count, &wall->end) || wall->start == wall->end)
            return (BuildingPlan){0};
        wall->ridge = wall->end;
        if ([edge count] == 3 && !BuildingIndex(edge, 2, points.count, &wall->ridge))
            return (BuildingPlan){0};
        wall++;
    }
    NSMutableData *triangles = [NSMutableData dataWithLength:roof.count * sizeof(uint32_t)];
    uint32_t *corner = triangles.mutableBytes;
    for (NSUInteger i = 0; i < roof.count; i++) {
        if (!BuildingIndex(roof, i, points.count, corner + i)) return (BuildingPlan){0};
    }

    BuildingPlan plan = {
        .points = positions, .walls = edges, .roofTriangles = triangles, .outlineCount = outlineCount,
        .front = front, .tint = tint, .height = height,
    };
    NSDictionary *gable = JSONObject(json, @"gable");
    if (gable) {
        plan.rise = JSONFloat(gable, @"rise", 0);
        plan.halfSpan = JSONFloat(gable, @"halfSpan", 0);
        if (!isfinite(plan.rise) || !isfinite(plan.halfSpan) || !(plan.rise > 0 && plan.halfSpan > 0) ||
            !BuildingPoint(JSONArray(gable, @"center"), &plan.ridgeCenter) ||
            !BuildingPoint(JSONArray(gable, @"normal"), &plan.ridgeNormal))
            return (BuildingPlan){0};
    }
    return plan;
}

static void AddBuildingPolygon(BuildingMesh *mesh, const GroundVertex *vertices, NSUInteger count) {
    if (count < 3) return;
    if (!mesh->vertices) {
        mesh->vertices = [NSMutableData data];
        mesh->indices = [NSMutableData data];
    }
    uint32_t base = (uint32_t)(mesh->vertices.length / sizeof(GroundVertex));
    [mesh->vertices appendBytes:vertices length:count * sizeof(*vertices)];
    for (uint32_t i = 1; i + 1 < count; i++) {
        uint32_t triangle[] = {base, base + i, base + i + 1};
        [mesh->indices appendBytes:triangle length:sizeof(triangle)];
    }
}

static simd_float2 BuildingUV(TerrainMapData map, simd_float2 xz) {
    return xz / map.width + 0.5f;
}

static float BuildingGround(TerrainMapData map, simd_float2 xz) {
    return GroundHeight(map, simd_clamp(BuildingUV(map, xz), 0.0f, 1.0f));
}

static simd_float3 BuildingRoofPoint(BuildingPlan plan, simd_float2 xz, float eave) {
    float offset = fabsf(simd_dot(xz - plan.ridgeCenter, plan.ridgeNormal));
    float lift = plan.rise > 0 ? plan.rise * fmaxf(0, 1 - offset / plan.halfSpan) : 0;
    return simd_make_float3(xz.x, eave + lift, xz.y);
}

static GroundVertex BuildingRoofVertex(TerrainMapData map, BuildingPlan plan, simd_float3 p, simd_float3 normal) {
    simd_float2 xz = p.xz;
    simd_float2 across = plan.rise > 0 ? plan.ridgeNormal : simd_make_float2(0, 1);
    simd_float2 along = {across.y, -across.x};
    simd_float2 local = xz - plan.ridgeCenter;
    // The survey sets the roof's color. Each detail repeat covers eight tile courses.
    simd_float2 detail = simd_make_float2(simd_dot(local, along), simd_dot(local, across)) / 3.2f;
    return (GroundVertex){p, normal, BuildingUV(map, xz), detail};
}

typedef struct {
    simd_float2 start;
    simd_float3 normal;
    float length, datum;
} BuildingWallUV;

static const float BuildingFloorHeight = 2.8f;

// Keep the entrance on the ground floor with the same window spacing on
// either side of a roof ridge.
static NSUInteger ClipBuildingWall(const simd_float3 *input, NSUInteger count, float height, BOOL above, simd_float3 *output) {
    NSUInteger written = 0;
    for (NSUInteger i = 0; i < count; i++) {
        simd_float3 a = input[i], b = input[(i + 1) % count];
        BOOL keepA = above ? a.y >= height : a.y <= height;
        BOOL keepB = above ? b.y >= height : b.y <= height;
        if (keepA) output[written++] = a;
        if (keepA == keepB) continue;
        float t = (height - a.y) / (b.y - a.y);
        if (t > 0 && t < 1) output[written++] = simd_mix(a, b, t);
    }
    return written;
}

static void DrawBuildingWall(BuildingMesh *mesh, const simd_float3 *positions, NSUInteger count,
                             BuildingWallUV wall, BuildingFacade facade) {
    GroundVertex vertices[6];
    for (NSUInteger i = 0; i < count; i++) {
        simd_float3 p = positions[i];
        float along = simd_distance(wall.start, p.xz);
        float spacing = facade == BuildingFront ? 5 : 7;
        float u = facade == BuildingEntrance ? along / wall.length : (along - wall.length / 2) / spacing + 0.5f;
        vertices[i] = (GroundVertex){.position = p, .normal = wall.normal, .uv = {u, 1 - (p.y - wall.datum) / BuildingFloorHeight}};
    }
    AddBuildingPolygon(mesh, vertices, count);
}

static void ExtrudeBuilding(TerrainMapData map, BuildingPlan plan, BuildingMesh *roofs, BuildingMesh *walls) {
    const simd_float2 *points = plan.points.bytes;
    const BuildingWall *edges = plan.walls.bytes;
    const uint32_t *triangles = plan.roofTriangles.bytes;
    float low = INFINITY, high = -INFINITY;
    for (NSUInteger i = 0; i < plan.outlineCount; i++) {
        float y = BuildingGround(map, points[edges[i].start]);
        low = fminf(low, y);
        high = fmaxf(high, y);
    }
    float eave = fmaxf(low + plan.height, high + 1.5f);
    NSUInteger triangleCount = plan.roofTriangles.length / (3 * sizeof(*triangles));
    for (NSUInteger i = 0; i < triangleCount; i++, triangles += 3) {
        simd_float2 a = points[triangles[0]], b = points[triangles[1]], c = points[triangles[2]];
        simd_float3 p = BuildingRoofPoint(plan, a, eave), q = BuildingRoofPoint(plan, b, eave), r = BuildingRoofPoint(plan, c, eave);
        simd_float3 normal = simd_cross(q - p, r - p);
        if (normal.y <= 0) continue;
        normal = simd_normalize(normal);
        GroundVertex vertices[] = {
            BuildingRoofVertex(map, plan, p, normal), BuildingRoofVertex(map, plan, q, normal),
            BuildingRoofVertex(map, plan, r, normal),
        };
        AddBuildingPolygon(roofs, vertices, 3);
    }

    NSUInteger wallCount = plan.walls.length / sizeof(*edges);
    for (NSUInteger i = 0; i < wallCount; i++) {
        BuildingWall edge = edges[i];
        simd_float2 start = points[edge.start], end = points[edge.end];
        simd_float2 direction = end - start;
        float length = simd_length(direction);
        if (!(length > 0)) continue;
        BOOL front = (NSInteger)i == plan.front;
        float datum = front ? fmaxf(low, BuildingGround(map, (start + end) / 2)) : low;
        simd_float3 normal = simd_make_float3(-direction.y, 0, direction.x) / length;
        BuildingWallUV uv = {start, normal, length, datum};
        uint32_t ends[] = {edge.start, edge.ridge, edge.end};
        NSUInteger segments = edge.ridge == edge.end ? 1 : 2;
        for (NSUInteger j = 0; j < segments; j++) {
            simd_float2 a = points[ends[j]], b = points[ends[j + 1]];
            simd_float3 quad[] = {
                BuildingRoofPoint(plan, a, eave), {a.x, BuildingGround(map, a) - 0.5f, a.y},
                {b.x, BuildingGround(map, b) - 0.5f, b.y}, BuildingRoofPoint(plan, b, eave),
            };
            if (!front) {
                DrawBuildingWall(&walls[BuildingSide], quad, 4, uv, BuildingSide);
                continue;
            }
            simd_float3 below[6], above[6], entrance[6], upper[6];
            float nextFloor = datum + BuildingFloorHeight;
            NSUInteger lowerCount = ClipBuildingWall(quad, 4, datum, NO, below);
            NSUInteger aboveCount = ClipBuildingWall(quad, 4, datum, YES, above);
            NSUInteger entryCount = ClipBuildingWall(above, aboveCount, nextFloor, NO, entrance);
            NSUInteger upperCount = ClipBuildingWall(above, aboveCount, nextFloor, YES, upper);
            DrawBuildingWall(&walls[BuildingFront], below, lowerCount, uv, BuildingFront);
            DrawBuildingWall(&walls[BuildingEntrance], entrance, entryCount, uv, BuildingEntrance);
            DrawBuildingWall(&walls[BuildingFront], upper, upperCount, uv, BuildingFront);
        }
    }
}

static SCNMaterial *BuildingMaterial(void) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelPhysicallyBased;
    material.roughness.contents = @1;
    material.metalness.contents = @0;
    return material;
}

static SCNNode *TerrainBuildings(TerrainMapData map, NSURL *groundImage, NSURL *buildingTextures) {
    NSData *data = [NSData dataWithContentsOfURL:map.buildings];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSArray *palette = JSONArray(json, @"palette"), *buildings = JSONArray(json, @"buildings");
    if (JSONInt(json, @"version", 0) != 1 || !palette.count || palette.count > BuildingPaletteCount || !buildings.count) {
        NSLog(@"Terrain: invalid building plans at %@", map.buildings.path);
        return nil;
    }
    NSMutableArray<SKColor *> *colors = [NSMutableArray arrayWithCapacity:palette.count];
    for (id color in palette) {
        if (![color isKindOfClass:NSArray.class] || [color count] != 3) return nil;
        float r = BuildingNumber(color, 0), g = BuildingNumber(color, 1), b = BuildingNumber(color, 2);
        if (!(r >= 0 && r <= 255 && g >= 0 && g <= 255 && b >= 0 && b <= 255)) return nil;
        [colors addObject:[SKColor colorWithRed:r / 255 green:g / 255 blue:b / 255 alpha:1]];
    }

    BuildingMesh roofs = {0}, walls[BuildingPaletteCount][BuildingFacadeCount] = {0};
    NSUInteger skipped = 0;
    for (id record in buildings) @autoreleasepool {
        BuildingPlan plan = ReadBuildingPlan(record, colors.count);
        if (plan.points) ExtrudeBuilding(map, plan, &roofs, walls[plan.tint]);
        else skipped++;
    }
    if (skipped) NSLog(@"Terrain: skipped %lu invalid building plans at %@", (unsigned long)skipped, map.buildings.path);

    SCNNode *node = [SCNNode node];
    node.name = @"Terrain buildings";
    if (roofs.indices.length) {
        SCNMaterial *roof = BuildingMaterial();
        SetTerrainTexture(roof.diffuse, groundImage, SCNWrapModeClamp);
        SetTerrainTexture(roof.multiply, [buildingTextures URLByAppendingPathComponent:@"Roof.png"], SCNWrapModeRepeat);
        roof.multiply.mappingChannel = 1;
        [node addChildNode:TexturedNode(roofs.vertices, roofs.indices, roof, YES)];
    }
    NSArray *facades = @[@"Front.png", @"Side.png", @"Entrance.png"];
    for (NSUInteger style = 0; style < BuildingFacadeCount; style++) {
        NSURL *texture = [buildingTextures URLByAppendingPathComponent:facades[style]];
        SCNWrapMode wrap = style == BuildingEntrance ? SCNWrapModeClamp : SCNWrapModeRepeat;
        for (NSUInteger tint = 0; tint < colors.count; tint++) {
            BuildingMesh mesh = walls[tint][style];
            if (!mesh.indices.length) continue;
            SCNMaterial *wall = BuildingMaterial();
            wall.multiply.contents = colors[tint];
            SetTerrainTexture(wall.diffuse, texture, wrap);
            SetTerrainTexture(wall.emission, texture, wrap);
            wall.emission.intensity = 0.08;
            [node addChildNode:TexturedNode(mesh.vertices, mesh.indices, wall, NO)];
        }
    }
    return node;
}

SCNNode *TerrainMapNode(NSURL *metadata, NSURL *buildingTextures, BOOL trees, float fogEnd, simd_float3 sun, id<MTLDevice> device) {
    TerrainMapData map = ReadTerrainMapData(metadata);
    if (!map.cells) {
        NSLog(@"Terrain: invalid heightmap at %@", metadata.path);
        return nil;
    }
    NSURL *directory = metadata.URLByDeletingLastPathComponent;
    NSURL *groundImage = [directory URLByAppendingPathComponent:@"ground.jpg"];
    NSURL *surroundImage = [directory URLByAppendingPathComponent:@"ground-surround.jpg"];
    SCNNode *node = CentralGround(map, groundImage);
    SCNNode *surround = SurroundGround(map, surroundImage);
    if (surround) [node addChildNode:surround];
    if ([map.buildings.pathExtension isEqualToString:@"json"]) {
        SCNNode *buildings = TerrainBuildings(map, groundImage, buildingTextures);
        if (buildings) [node addChildNode:buildings];
    } else if (map.buildings) {
        NSError *error = nil;
        SCNScene *scene = [SCNScene sceneWithURL:map.buildings options:nil error:&error];
        if (scene) {
            SCNNode *buildings = [scene.rootNode clone];
            buildings.name = @"Terrain buildings";
            [buildings enumerateHierarchyUsingBlock:^(SCNNode *child, BOOL *stop) {
                for (SCNMaterial *material in child.geometry.materials) {
                    material.lightingModelName = SCNLightingModelPhysicallyBased;
                    material.roughness.contents = @1;
                    material.metalness.contents = @0;
                    if ([material.name isEqualToString:@"terrain_roof"]) {
                        SetTerrainTexture(material.diffuse, groundImage, SCNWrapModeClamp);
                    } else if ([material.name hasPrefix:@"wall_"]) {
                        NSURL *facade = [directory URLByAppendingPathComponent:[material.name stringByAppendingPathExtension:@"png"]];
                        if (![facade checkResourceIsReachableAndReturnError:NULL]) continue;
                        SCNWrapMode wrap = [material.name hasSuffix:@"_entry"] ? SCNWrapModeClamp : SCNWrapModeRepeat;
                        SetTerrainTexture(material.diffuse, facade, wrap);
                        SetTerrainTexture(material.emission, facade, wrap);
                        material.emission.intensity = 0.08;
                    }
                }
            }];
            [node addChildNode:buildings];
        } else {
            NSLog(@"Terrain: could not load buildings at %@: %@", map.buildings.path, error);
        }
    }
    SCNMaterial *sprites = trees ? TerrainMapTreeMaterial(map.treeSprite, device) : nil;
    float spriteAspect = sprites ? TreeSpriteAspect(map.treeSprite, map.treeSpriteRows) : 0;
    if (spriteAspect > 0) {
        TerrainRaster mask = ReadMask([directory URLByAppendingPathComponent:@"trees.png"]);
        if (mask.pixels) [node addChildNode:TerrainForest(map, mask, groundImage, sprites, NO, spriteAspect, sun, fogEnd)];
        if (surround) {
            TerrainRaster outerMask = ReadMask([directory URLByAppendingPathComponent:@"trees-surround.png"]);
            if (outerMask.pixels) [node addChildNode:TerrainForest(map, outerMask, surroundImage, sprites, YES, spriteAspect, sun, fogEnd)];
        }
    }
    return node;
}
