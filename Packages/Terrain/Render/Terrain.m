#import "TerrainRender.h"
#import <MetalKit/MetalKit.h>

enum { kMaxMapLevels = 10 };

typedef struct {
    simd_float4 camera, sun, fog, misc, trees, map, heights, satellite;
    simd_float4 mapOrigin[kMaxMapLevels];
} TerrainParams;

typedef struct {
    simd_int4 origin;       // xy = world texel index of thread (0, 0), z = level, w = texels per edge
    simd_float4 spacing;    // x = metres per texel, y = detail
    simd_uint2 size;        // texels in the strip
} BakeParams;

typedef struct {
    simd_float4x4 inverseViewProjection;
} SkyBakeParams;

// A rectangle of one level's texels, in world texel indices, waiting to be baked.
typedef struct {
    int level;
    simd_int2 origin, size;
} Strip;

static const float kFinestSpacing = 4;      // metres between vertices of the innermost ring
enum { kLevels = 8 };                       // 4 m to 512 m spacing; the coarsest ring reaches 32 km
enum { kVariants = 5 };                     // 0: full square; 1-4: rings, hole shifted by (dx, dz)
static const float kMinHeight = -60, kMaxHeight = 2600;
static const float kTreeSpacing = 5;        // metres between tree slots in the two innermost tree rings
enum { kTreeLevels = 4 };                   // 5, 5, 10 and 20 m slots; trees reach about 1.9 km at the default grid
enum { kTreeCorners = 8 };                  // vertices per near tree slot: top, a ring of six, bottom
enum { kTriangleCorners = 3 };              // vertices per far tree slot: top and two feet, marked by kTriangleFlag
enum { kTriangleFlag = 16, kCardFlag = 32 };
typedef NS_ENUM(int, TreeMesh) { TreeMeshProxy, TreeMeshTriangle, TreeMeshCard };
static const float kMapSpacing = 1;         // metres per texel of the finest ground map
static const float kFixedMapSpacing = 8;
enum { kTreeAtlasWidth = 64, kTreeAtlasHeight = 96, kTreeAtlasLayers = 2 };
enum { kMaxStrips = 2 * kMaxMapLevels };
static const int kSkyScale = 4;             // the sky texture is the drawable over this, each way

static float Snap(float v, float step) { return floorf(v / step) * step; }

static float LinearChannel(float c) { return c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f); }

static NSUInteger TextureBytes(id<MTLTexture> t) {
    return t ? t.allocatedSize : 0;
}

SCNMaterial *TerrainMapTreeMaterial(NSURL *sprite, id<MTLDevice> device) {
    if (!device || !sprite) return nil;
    NSURL *shaders = [[NSBundle.mainBundle URLForResource:@"Terrain" withExtension:@"metal" subdirectory:@"Packages/Terrain/Shaders"] URLByDeletingLastPathComponent];
    if (!shaders) shaders = [NSURL fileURLWithPath:@"Packages/Terrain/Shaders" isDirectory:YES];
    id<MTLLibrary> library = [ProceduralTerrain libraryWithDevice:device shaderDirectory:shaders];
    if (!library) return nil;
    NSError *error = nil;
    MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:device];
    id<MTLTexture> atlas = [loader newTextureWithContentsOfURL:sprite
        options:@{MTKTextureLoaderOptionSRGB: @YES, MTKTextureLoaderOptionGenerateMipmaps: @YES} error:&error];
    if (!atlas) {
        NSLog(@"Terrain: could not load tree sprites %@: %@", sprite.path, error.localizedDescription);
        return nil;
    }
    SCNProgram *program = [SCNProgram new];
    program.library = library;
    program.vertexFunctionName = @"mapTreeSpriteVertex";
    program.fragmentFunctionName = @"mapTreeSpriteFragment";
    // Use public distances because the packed frame fog parameters vary across renderers.
    [program handleBindingOfBufferNamed:@"fogRange" frequency:SCNBufferFrequencyPerFrame
                            usingBlock:^(id<SCNBufferStream> stream, SCNNode *node, id<SCNShadable> shadable, SCNRenderer *renderer) {
        SCNScene *scene = renderer.scene;
        simd_float3 range = simd_make_float3(scene.fogStartDistance, scene.fogEndDistance, scene.fogDensityExponent);
        [stream writeBytes:&range length:sizeof(range)];
    }];
    program.opaque = YES;
    SCNMaterial *material = [SCNMaterial material];
    material.program = program;
    material.doubleSided = YES;
    [material setValue:[SCNMaterialProperty materialPropertyWithContents:atlas] forKey:@"treeSprites"];
    return material;
}

@implementation ProceduralTerrain {
    int _cells;
    SCNNode *_variants[kLevels][kVariants];
    SCNNode *_treeRings[kTreeLevels];
    int _treeSlots;
    TerrainParams _params;
    NSUInteger _bytes;
    int _finest;
    BOOL _fixedTerrain;

    id<MTLDevice> _device;
    id<MTLComputePipelineState> _groundBake, _skyBake;
    id<MTLTexture> _groundMap, _heightMap, _skyMap;
    id<MTLComputePipelineState> _treeAtlasBake;
    id<MTLTexture> _treeAtlas;
    BOOL _treeAtlasReady;
    SCNMaterial *_skyMaterial;
    SCNMaterial *_terrainMaterial;
    int _mapTexels, _mapLevels;
    simd_int2 _mapOrigin[kMaxMapLevels];
    BOOL _mapFilled;
    Strip _strips[kMaxStrips];
    int _stripCount;
    SkyBakeParams _skyParams;
    BOOL _skyReady;
}

+ (id<MTLLibrary>)libraryWithDevice:(id<MTLDevice>)device shaderDirectory:(NSURL *)directory {
    NSMutableString *source = [NSMutableString string];
    for (NSString *name in @[@"TerrainCommon", @"Terrain"]) {
        NSURL *url = [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"metal"]];
        NSString *part = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL];
        if (!part) { NSLog(@"Terrain: missing %@", url.path); return nil; }
        [source appendFormat:@"%@\n", part];
    }
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
    if (!library) NSLog(@"Terrain: shader compile failed: %@", error);
    return library;
}

// One ring's triangles; with hole, the central n/2 cells shifted by (dx, dz) are left out.
- (SCNGeometryElement *)elementWithHole:(BOOL)hole dx:(int)dx dz:(int)dz {
    int n = _cells, side = n + 1, half = n / 2, quarter = n / 4;
    NSMutableData *data = [NSMutableData dataWithCapacity:(size_t)n * n * 6 * sizeof(uint16_t)];
    for (int cz = -half; cz < half; cz++) {
        for (int cx = -half; cx < half; cx++) {
            if (hole && cx >= -quarter + dx && cx < quarter + dx && cz >= -quarter + dz && cz < quarter + dz) continue;
            uint16_t a = (uint16_t)((cz + half) * side + (cx + half)), b = a + 1, c = a + side, d = c + 1;
            uint16_t tris[6] = { a, c, b, b, c, d };       // counter-clockwise seen from above
            [data appendBytes:tris length:sizeof(tris)];
        }
    }
    _bytes += data.length;
    return [SCNGeometryElement geometryElementWithData:data primitiveType:SCNGeometryPrimitiveTypeTriangles
                                        primitiveCount:data.length / (3 * sizeof(uint16_t)) bytesPerIndex:sizeof(uint16_t)];
}

- (SCNMaterial *)materialWithLibrary:(id<MTLLibrary>)library vertex:(NSString *)vertex fragment:(NSString *)fragment {
    SCNProgram *program = [SCNProgram new];
    program.library = library;
    program.vertexFunctionName = vertex;
    program.fragmentFunctionName = fragment;
    program.opaque = YES;
    __weak ProceduralTerrain *weakSelf = self;
    [program handleBindingOfBufferNamed:@"T" frequency:SCNBufferFrequencyPerFrame
                            usingBlock:^(id<SCNBufferStream> stream, SCNNode *node, id<SCNShadable> shadable, SCNRenderer *renderer) {
        ProceduralTerrain *terrain = weakSelf;
        if (terrain) [stream writeBytes:&terrain->_params length:sizeof(TerrainParams)];
    }];
    SCNMaterial *material = [SCNMaterial material];
    material.program = program;
    // SceneKit binds textures to the shader arguments of the same names.
    [material setValue:[SCNMaterialProperty materialPropertyWithContents:_groundMap] forKey:@"groundMap"];
    [material setValue:[SCNMaterialProperty materialPropertyWithContents:_heightMap] forKey:@"heightMap"];
    return material;
}

// The ground maps: one window per level, each twice the spacing of the last, enough of
// them that the coarsest covers the coarsest ring.
- (void)makeMapsWithLibrary:(id<MTLLibrary>)library texels:(NSUInteger)texels {
    _device = library.device;
    int t = 256;
    while (t < (int)texels && t < 2048) t *= 2;     // the torus needs a power of two
    _mapTexels = t;
    float reach = _cells / 2.0f * kFinestSpacing * (1 << (kLevels - 1));
    float spacing = _fixedTerrain ? kFixedMapSpacing : kMapSpacing;
    // A fixed map needs room beyond the rings when the plane moves away from the origin.
    float extent = _fixedTerrain ? reach + kFixedMapSpacing * _mapTexels / 2.0f : reach;
    _mapLevels = (int)MIN(kMaxMapLevels, 1 + ceilf(log2f(extent / (_mapTexels / 2.0f * spacing))));
    NSError *error = nil;
    _groundBake = [_device newComputePipelineStateWithFunction:[library newFunctionWithName:@"groundBake"] error:&error];
    _skyBake = _groundBake ? [_device newComputePipelineStateWithFunction:[library newFunctionWithName:@"skyBake"] error:&error] : nil;
    if (!_skyBake) { NSLog(@"Terrain: bake pipeline failed: %@", error); return; }
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB
                                                                                width:_mapTexels height:_mapTexels mipmapped:NO];
    d.textureType = MTLTextureType2DArray;
    d.arrayLength = _mapLevels;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = MTLStorageModePrivate;
    _groundMap = [_device newTextureWithDescriptor:d];
    _groundMap.label = @"Terrain ground map";
    d.pixelFormat = MTLPixelFormatRG16Unorm;
    _heightMap = [_device newTextureWithDescriptor:d];
    _heightMap.label = @"Terrain height map";
    _params.map = simd_make_float4(_mapTexels, _mapLevels, spacing, _fixedTerrain ? 1 : 0);
    _params.heights = simd_make_float4(kMinHeight, kMaxHeight - kMinHeight, 0, 0);
}

- (instancetype)initWithLibrary:(id<MTLLibrary>)library cells:(NSUInteger)cells treeCells:(NSUInteger)treeCells
                       mapTexels:(NSUInteger)mapTexels hdr:(BOOL)hdr fixedTerrain:(BOOL)fixedTerrain {
    if (!(self = [super init])) return nil;
    _cells = (int)MAX(16, MIN(252, cells & ~(NSUInteger)3));   // multiples of 4 keep the hole on the coarser grid
    _finest = -1;
    _fixedTerrain = fixedTerrain;
    _sunDirection = simd_normalize(simd_make_float3(-0.4f, 0.7f, -0.5f));
    _params.misc = simd_make_float4(12000, _cells / 2.0f, hdr ? 1 : 0, TARGET_OS_IOS ? 8 : 12);
    _node = [SCNNode node];
    _node.name = @"Terrain";
    _treeSlots = (int)MIN(256, treeCells & ~(NSUInteger)1);
    _skyNode = [SCNNode node];
    _skyNode.name = @"Terrain sky";
    _skyNode.categoryBitMask = RenderCategoryBackground;
    if (!library) return self;
    [self makeMapsWithLibrary:library texels:mapTexels];
    if (!_heightMap) return self;

    // The grid is the only vertex data; the shader reads the ring's place and spacing from
    // its node transform. Two corners carry the height range so culling boxes cover hills.
    int n = _cells, side = n + 1;
    NSMutableData *vertices = [NSMutableData dataWithLength:(size_t)side * side * sizeof(simd_float3)];
    simd_float3 *v = vertices.mutableBytes;
    for (int z = 0; z < side; z++)
        for (int x = 0; x < side; x++)
            v[z * side + x] = simd_make_float3(x - n / 2, 0, z - n / 2);
    v[0].y = kMinHeight;
    v[side * side - 1].y = kMaxHeight;
    _bytes = vertices.length;
    SCNGeometrySource *positions = [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticVertex
                                                                 vectorCount:side * side floatComponents:YES componentsPerVector:3
                                                           bytesPerComponent:sizeof(float) dataOffset:0 dataStride:sizeof(simd_float3)];
    SCNMaterial *material = [self materialWithLibrary:library vertex:@"terrainVertex" fragment:@"terrainFragment"];
    _terrainMaterial = material;
    SCNGeometry *geometries[kVariants];
    for (int i = 0; i < kVariants; i++) {
        SCNGeometryElement *element = i == 0 ? [self elementWithHole:NO dx:0 dz:0]
                                             : [self elementWithHole:YES dx:(i - 1) & 1 dz:(i - 1) >> 1];
        geometries[i] = [SCNGeometry geometryWithSources:@[positions] elements:@[element]];
        geometries[i].materials = @[material];
    }
    for (int level = 0; level < kLevels; level++) {
        SCNNode *ring = [SCNNode node];
        ring.name = [NSString stringWithFormat:@"Ring %d", level];
        for (int i = 0; i < kVariants; i++) {
            SCNNode *part = [SCNNode nodeWithGeometry:geometries[i]];
            part.hidden = YES;
            part.castsShadow = NO;
            part.categoryBitMask = RenderCategoryBackground;   // the undisplaced grid must not answer hit tests
            [ring addChildNode:part];
            _variants[level][i] = part;
        }
        [_node addChildNode:ring];
    }

    if (_treeSlots > 0) [self addTreesWithLibrary:library];

    // The dome is a unit cube around the camera; its fragment shader only needs directions.
    static const simd_float3 corners[8] = {
        { -1, -1, -1 }, { 1, -1, -1 }, { -1, 1, -1 }, { 1, 1, -1 }, { -1, -1, 1 }, { 1, -1, 1 }, { -1, 1, 1 }, { 1, 1, 1 } };
    static const uint16_t faces[36] = { 0, 2, 1, 1, 2, 3,  4, 5, 6, 5, 7, 6,  0, 4, 2, 2, 4, 6,
                                        1, 3, 5, 3, 7, 5,  0, 1, 4, 1, 5, 4,  2, 6, 3, 3, 6, 7 };
    SCNGeometrySource *cube = [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:corners length:sizeof(corners)]
        semantic:SCNGeometrySourceSemanticVertex vectorCount:8 floatComponents:YES componentsPerVector:3
        bytesPerComponent:sizeof(float) dataOffset:0 dataStride:sizeof(simd_float3)];
    SCNGeometryElement *cubeFaces = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:faces length:sizeof(faces)]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:12 bytesPerIndex:sizeof(uint16_t)];
    SCNGeometry *dome = [SCNGeometry geometryWithSources:@[cube] elements:@[cubeFaces]];
    _skyMaterial = [self materialWithLibrary:library vertex:@"terrainSkyVertex" fragment:@"terrainSkyFragment"];
    _skyMaterial.doubleSided = YES;
    _skyMaterial.readsFromDepthBuffer = NO;
    _skyMaterial.writesToDepthBuffer = NO;
    dome.materials = @[_skyMaterial];
    _skyNode.geometry = dome;
    _skyNode.categoryBitMask = RenderCategoryBackground;
    _skyNode.castsShadow = NO;
    _skyNode.renderingOrder = -1000;
    return self;
}

// A grid of tree slots for a ring, drawn by the tree shaders: on the near ring eight
// vertices a slot (a top, a ring of six and a bottom, a bipyramid around the tree whose
// shape the fragment shader ray casts inside it), on the far rings three (one triangle
// stood up to the camera), all at the slot's indices; the shader places them. Indices are
// 32-bit: a near ring of 256 slots per edge has over 500 000 vertices. Two unindexed
// vertices carry the height range so culling boxes cover hills and trees.
- (SCNGeometry *)treeGridWithSlots:(int)n mesh:(TreeMesh)mesh material:(SCNMaterial *)material {
    int corners = mesh == TreeMeshCard ? 4 : mesh == TreeMeshTriangle ? kTriangleCorners : kTreeCorners;
    int trisPerSlot = mesh == TreeMeshCard ? 2 : mesh == TreeMeshTriangle ? 1 : 12;
    int flag = mesh == TreeMeshCard ? kCardFlag : mesh == TreeMeshTriangle ? kTriangleFlag : 0;
    int half = n / 2, count = n * n * corners + 2;
    NSMutableData *vertices = [NSMutableData dataWithLength:(size_t)count * sizeof(simd_float3)];
    NSMutableData *indices = [NSMutableData dataWithCapacity:(size_t)n * n * trisPerSlot * 3 * sizeof(uint32_t)];
    simd_float3 *v = vertices.mutableBytes;
    for (int z = 0; z < n; z++) {
        for (int x = 0; x < n; x++) {
            uint32_t f = (uint32_t)((z * n + x) * corners);
            for (int corner = 0; corner < corners; corner++)
                v[f + corner] = simd_make_float3(x - half, corner + flag, z - half);
            if (mesh == TreeMeshCard) {
                uint32_t tris[6] = { f, f + 1, f + 2, f + 2, f + 1, f + 3 };
                [indices appendBytes:tris length:sizeof(tris)];
                continue;
            }
            if (mesh == TreeMeshTriangle) {
                uint32_t tri[3] = { f, f + 1, f + 2 };
                [indices appendBytes:tri length:sizeof(tri)];
                continue;
            }
            for (uint32_t i = 0; i < 6; i++) {
                uint32_t a = f + 1 + i, b = f + 1 + (i + 1) % 6;
                uint32_t tris[6] = { f, a, b,  f + 7, b, a };
                [indices appendBytes:tris length:sizeof(tris)];
            }
        }
    }
    v[count - 2] = simd_make_float3(-half, kMinHeight, -half);
    v[count - 1] = simd_make_float3(half, kMaxHeight, half);
    _bytes += vertices.length + indices.length;
    SCNGeometrySource *positions = [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticVertex
                                                                 vectorCount:count floatComponents:YES componentsPerVector:3
                                                           bytesPerComponent:sizeof(float) dataOffset:0 dataStride:sizeof(simd_float3)];
    SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                               primitiveCount:n * n * trisPerSlot bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[positions] elements:@[element]];
    geometry.materials = @[material];
    return geometry;
}

// The slot spacing of a tree ring, and the slots along its edge: the far rings are
// cheap triangles, so they get twice the slots of the near ring.
- (float)treeRingSpacing:(int)level {
    return kTreeSpacing * (_fixedTerrain ? 2 : 1) * (level == 0 ? 1 : 1 << (level - 1));
}
- (int)treeRingSlots:(int)level {
    int slots = level == 0 ? _treeSlots : MIN(512, 2 * _treeSlots);
    return _fixedTerrain ? MAX(2, (slots / 2) & ~1) : slots;
}
- (float)treeRingReach:(int)level { return [self treeRingSlots:level] / 2.0f * [self treeRingSpacing:level]; }

- (void)addTreesWithLibrary:(id<MTLLibrary>)library {
    if (_fixedTerrain) {
        NSError *error = nil;
        _treeAtlasBake = [_device newComputePipelineStateWithFunction:[library newFunctionWithName:@"treeAtlasBake"] error:&error];
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm
                                                                                    width:kTreeAtlasWidth height:kTreeAtlasHeight mipmapped:NO];
        d.textureType = MTLTextureType2DArray;
        d.arrayLength = kTreeAtlasLayers;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        d.storageMode = MTLStorageModePrivate;
        _treeAtlas = [_device newTextureWithDescriptor:d];
        if (!_treeAtlasBake || !_treeAtlas) NSLog(@"Terrain: tree atlas unavailable: %@", error);
    }
    BOOL cards = _treeAtlas && _treeAtlasBake;
    SCNMaterial *material = [self materialWithLibrary:library vertex:@"treeVertex" fragment:cards ? @"treeCardFragment" : @"treeFragment"];
    if (cards) {
        [material setValue:[SCNMaterialProperty materialPropertyWithContents:_treeAtlas] forKey:@"treeAtlas"];
        material.doubleSided = YES;
    }
    SCNGeometry *near = [self treeGridWithSlots:[self treeRingSlots:0] mesh:cards ? TreeMeshCard : TreeMeshProxy material:material];
    SCNGeometry *far = [self treeGridWithSlots:[self treeRingSlots:1] mesh:cards ? TreeMeshCard : TreeMeshTriangle material:material];
    for (int level = 0; level < kTreeLevels; level++) {
        SCNNode *ring = [SCNNode nodeWithGeometry:level == 0 ? near : far];
        ring.name = [NSString stringWithFormat:@"Trees %d", level];
        ring.castsShadow = NO;
        ring.categoryBitMask = RenderCategoryBackground;
        [_node addChildNode:ring];
        _treeRings[level] = ring;
    }
    // Thinning starts at half the second ring's reach; nothing stands beyond the last.
    _params.trees = simd_make_float4([self treeRingReach:1] / 2, [self treeRingSpacing:0], [self treeRingReach:kTreeLevels - 1], 0);
}

- (void)setEnvironment:(LevelEnvironment)environment {
    _environment = environment;
    _params.fog = simd_make_float4(LinearChannel(environment.fogColor.x), LinearChannel(environment.fogColor.y),
                                   LinearChannel(environment.fogColor.z), environment.fogStart);
    _params.misc.x = environment.fogEnd;
}

- (void)setSatelliteImage:(NSURL *)image width:(float)width {
    if (!image || !(width > 0) || !_terrainMaterial) return;
    NSError *error = nil;
    MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:_device];
    id<MTLTexture> texture = [loader newTextureWithContentsOfURL:image
        options:@{ MTKTextureLoaderOptionSRGB: @YES, MTKTextureLoaderOptionGenerateMipmaps: @YES } error:&error];
    if (!texture) { NSLog(@"Could not load terrain image %@: %@", image.lastPathComponent, error.localizedDescription); return; }
    [_terrainMaterial setValue:[SCNMaterialProperty materialPropertyWithContents:texture] forKey:@"satelliteImage"];
    _terrainMaterial.program.fragmentFunctionName = @"terrainSatelliteFragment";
    _params.satellite.x = 1.0f / width;
}

- (void)setSunDirection:(simd_float3)sunDirection {
    _sunDirection = sunDirection;
    _mapFilled = NO;    // the maps hold the sun's light
}

- (void)addStrip:(int)level origin:(simd_int2)origin size:(simd_int2)size {
    if (size.x <= 0 || size.y <= 0 || _stripCount >= kMaxStrips) return;
    _strips[_stripCount++] = (Strip){ level, origin, size };
}

// Moves each level's window to the camera and queues the texels that scrolled in: a
// column band and a row band, or the whole window after a jump.
- (void)scrollMapsToCamera:(simd_float3)position {
    if (_fixedTerrain && _mapFilled) return;
    int n = _mapTexels;
    for (int level = 0; level < _mapLevels; level++) {
        float spacing = _params.map.z * (1 << level);
        simd_int2 origin = simd_make_int2((int)floorf(position.x / spacing) - n / 2, (int)floorf(position.z / spacing) - n / 2);
        simd_int2 shift = origin - _mapOrigin[level];
        _mapOrigin[level] = origin;
        _params.mapOrigin[level] = simd_make_float4(origin.x, origin.y, 0, 0);
        if (!_mapFilled || abs(shift.x) >= n || abs(shift.y) >= n) {
            [self addStrip:level origin:origin size:simd_make_int2(n, n)];
            continue;
        }
        if (shift.x > 0) [self addStrip:level origin:simd_make_int2(origin.x + n - shift.x, origin.y) size:simd_make_int2(shift.x, n)];
        if (shift.x < 0) [self addStrip:level origin:origin size:simd_make_int2(-shift.x, n)];
        if (shift.y > 0) [self addStrip:level origin:simd_make_int2(origin.x, origin.y + n - shift.y) size:simd_make_int2(n, shift.y)];
        if (shift.y < 0) [self addStrip:level origin:origin size:simd_make_int2(n, -shift.y)];
    }
    _mapFilled = YES;
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    simd_float3 position = camera.simdWorldPosition;
    _params.camera = simd_make_float4(position, (float)fmod(time, 3600.0));
    _params.sun = simd_make_float4(simd_normalize(_sunDirection), 0);
    _skyNode.simdPosition = position;

    // Rings finer than about half the camera's height only add sub-pixel triangles
    // (Asirvatham and Hoppe), so the finest shown ring is drawn as a full square.
    float height = MAX(position.y, 60.0f);
    int finest = kLevels - 1;
    for (int level = 0; level < kLevels; level++) {
        if (_cells * kFinestSpacing * (1 << level) >= 2.2f * height) { finest = level; break; }
    }
    simd_float2 previous = 0;
    for (int level = 0; level < kLevels; level++) {
        float spacing = kFinestSpacing * (1 << level);
        // Origins sit on the next ring's grid, so this ring's even vertices are its vertices.
        simd_float2 origin = simd_make_float2(Snap(position.x, 2 * spacing), Snap(position.z, 2 * spacing));
        SCNNode *ring = _variants[level][0].parentNode;
        ring.simdPosition = simd_make_float3(origin.x, 0, origin.y);
        ring.simdScale = simd_make_float3(spacing, 1, spacing);
        int variant = -1;
        if (level == finest) variant = 0;
        else if (level > finest) {
            // The finer ring sits 0 or 1 of our cells off centre; the hole follows it.
            simd_float2 shift = (previous - origin) / spacing;
            variant = 1 + (int)lrintf(shift.x) + 2 * (int)lrintf(shift.y);
        }
        for (int i = 0; i < kVariants; i++) _variants[level][i].hidden = i != variant;
        previous = origin;
    }
    _finest = finest;

    // Each tree ring sits on its own slot grid; its node tells the shader the spacing
    // (x scale) and, to leave out what the finer ring draws, that ring's spacing (y
    // scale) and half extent (y position).
    for (int level = 0; level < kTreeLevels; level++) {
        float spacing = [self treeRingSpacing:level];
        float finer = level ? [self treeRingSpacing:level - 1] : 1, hole = level ? [self treeRingReach:level - 1] : 0;
        _treeRings[level].simdPosition = simd_make_float3(Snap(position.x, spacing), hole, Snap(position.z, spacing));
        _treeRings[level].simdScale = simd_make_float3(spacing, finer, spacing);
    }
    if (!_heightMap) return;
    [self scrollMapsToCamera:_fixedTerrain ? simd_make_float3(0, 0, 0) : position];

    // The sky is marched for this frame's view into a texture a quarter of the drawable.
    NSUInteger width = MAX(16, (NSUInteger)ceil(viewport.width / kSkyScale)), heightPx = MAX(16, (NSUInteger)ceil(viewport.height / kSkyScale));
    if (!_skyMap || _skyMap.width != width || _skyMap.height != heightPx) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                                                                    width:width height:heightPx mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        d.storageMode = MTLStorageModePrivate;
        _skyMap = [_device newTextureWithDescriptor:d];
        _skyMap.label = @"Terrain sky";
        [_skyMaterial setValue:[SCNMaterialProperty materialPropertyWithContents:_skyMap] forKey:@"skyMap"];
    }
    simd_float4x4 projection = SCNMatrix4ToMat4([camera.camera projectionTransformWithViewportSize:viewport]);
    _skyParams.inverseViewProjection = simd_inverse(simd_mul(projection, simd_inverse(camera.simdWorldTransform)));
    _skyReady = YES;
}

- (void)bakeWithQueue:(id<MTLCommandQueue>)queue {
    if (!_heightMap || !_skyReady) return;
    TerrainParams params = _params;
    if (_treeAtlas && _treeAtlasBake && !_treeAtlasReady) {
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        cb.label = @"Terrain tree atlas bake";
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:_treeAtlasBake];
        [enc setTexture:_treeAtlas atIndex:0];
        RenderDispatchGrid(enc, MTLSizeMake(kTreeAtlasWidth, kTreeAtlasHeight, kTreeAtlasLayers), MTLSizeMake(8, 8, 1));
        [enc endEncoding];
        [cb commit];
        _treeAtlasReady = YES;
    }
    for (int i = 0; i < _stripCount; i++) {
        // A command buffer per strip keeps a whole level's first fill short of the GPU watchdog.
        Strip s = _strips[i];
        BakeParams b = {
            .origin = simd_make_int4(s.origin.x, s.origin.y, s.level, _mapTexels),
            .spacing = simd_make_float4(params.map.z * (1 << s.level), MAX(0.0f, 1.0f - 0.5f * s.level), 0, 0),
            .size = simd_make_uint2(s.size.x, s.size.y),
        };
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        cb.label = @"Terrain ground bake";
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:_groundBake];
        [enc setTexture:_groundMap atIndex:0];
        [enc setTexture:_heightMap atIndex:1];
        [enc setBytes:&params length:sizeof(params) atIndex:0];
        [enc setBytes:&b length:sizeof(b) atIndex:1];
        RenderDispatchGrid(enc, MTLSizeMake(b.size.x, b.size.y, 1), MTLSizeMake(8, 8, 1));
        [enc endEncoding];
        [cb commit];
    }
    _stripCount = 0;

    id<MTLCommandBuffer> cb = [queue commandBuffer];
    cb.label = @"Terrain sky bake";
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:_skyBake];
    [enc setTexture:_skyMap atIndex:0];
    [enc setBytes:&params length:sizeof(params) atIndex:0];
    [enc setBytes:&_skyParams length:sizeof(_skyParams) atIndex:1];
    RenderDispatchGrid(enc, MTLSizeMake(_skyMap.width, _skyMap.height, 1), MTLSizeMake(8, 8, 1));
    [enc endEncoding];
    [cb commit];
}

- (NSString *)stats {
    NSUInteger textures = TextureBytes(_groundMap) + TextureBytes(_heightMap) + TextureBytes(_skyMap) + TextureBytes(_treeAtlas);
    return [NSString stringWithFormat:@"Terrain: %d rings of %d cells, finest ring %d, %d tree rings of %d and %d slots reaching %g m, %.2f MiB grid and index data; "
            @"%d ground map levels of %d texels (%g m per texel and up), sky %lux%lu, %.1f MiB of textures",
            kLevels, _cells, _finest, kTreeLevels, [self treeRingSlots:0], [self treeRingSlots:1], [self treeRingReach:kTreeLevels - 1], _bytes / 1048576.0,
            _mapLevels, _mapTexels, _params.map.z, (unsigned long)_skyMap.width, (unsigned long)_skyMap.height, textures / 1048576.0];
}

@end
