#pragma once

#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - Directional shadows of scene actors

// Vertices are actor-local metres. Only the mounted node owns the attachment.
// A pose provider already owns its node, so keep the back-reference weak.
@protocol MeshShadowPose <NSObject>
@property(nonatomic,readonly) NSArray<NSString *> *posedJointNames;
- (BOOL)copyPosedJointPositions:(simd_float3 *)positions capacity:(NSUInteger)capacity;
@end
static inline void MeshSetShadowPose(SCNNode *node,id _Nullable provider) {
    if (!provider) {
        objc_setAssociatedObject(node,@selector(mesh_shadowPose),nil,OBJC_ASSOCIATION_COPY_NONATOMIC);
        return;
    }
    __weak id weakProvider=provider;
    id (^read)(void)=^{return weakProvider;};
    objc_setAssociatedObject(node,@selector(mesh_shadowPose),read,OBJC_ASSOCIATION_COPY_NONATOMIC);
}
static inline id<MeshShadowPose> _Nullable MeshShadowPoseForNode(SCNNode *node) {
    id (^read)(void)=objc_getAssociatedObject(node,@selector(mesh_shadowPose));
    return read ? read() : nil;
}
// Shared model-space float3 positions and UInt16 triangle triples.
static inline void MeshSetShadowHull(SCNNode *node,NSData * _Nullable positions,NSData * _Nullable faces) {
    objc_setAssociatedObject(node,@selector(mesh_shadowPositions),positions,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(node,@selector(mesh_shadowFaces),faces,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static inline NSData * _Nullable MeshShadowPositions(SCNNode *node) {
    return objc_getAssociatedObject(node,@selector(mesh_shadowPositions));
}
static inline NSData * _Nullable MeshShadowFaces(SCNNode *node) {
    return objc_getAssociatedObject(node,@selector(mesh_shadowFaces));
}

// Shared, public association for immutable or externally updated vertex data
// owned by a geometry producer. Using a selector as the key keeps the key
// identical across plugin images without another linked registry object.
static inline void MeshSetSharedVertexBuffer(SCNGeometry *geometry, id<MTLBuffer> buffer, NSUInteger count, NSUInteger stride,
                                             NSArray<SCNGeometryElement *> *opaqueTriangles) {
    objc_setAssociatedObject(geometry, @selector(mesh_opaqueTriangles), opaqueTriangles, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(geometry, @selector(mesh_sharedVertexBuffer), buffer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(geometry, @selector(mesh_sharedVertexCount), @(count), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(geometry, @selector(mesh_sharedVertexStride), @(stride), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static inline NSArray<SCNGeometryElement *> * _Nullable MeshOpaqueTriangles(SCNGeometry *geometry) {
    return objc_getAssociatedObject(geometry, @selector(mesh_opaqueTriangles));
}
static inline id<MTLBuffer> _Nullable MeshSharedVertexBuffer(SCNGeometry *geometry) {
    return objc_getAssociatedObject(geometry, @selector(mesh_sharedVertexBuffer));
}
static inline NSUInteger MeshSharedVertexCount(SCNGeometry *geometry) {
    return [objc_getAssociatedObject(geometry, @selector(mesh_sharedVertexCount)) unsignedIntegerValue];
}
static inline NSUInteger MeshSharedVertexStride(SCNGeometry *geometry) {
    return [objc_getAssociatedObject(geometry, @selector(mesh_sharedVertexStride)) unsignedIntegerValue];
}

@interface MeshShadow : NSObject
@property(nonatomic,readonly) NSUInteger drawCalls,triangles;
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                   attachments:(MTLRenderPipelineDescriptor *)layout;
- (void)encodeRoot:(SCNNode *)actorRoot encoder:(id<MTLRenderCommandEncoder>)encoder
            camera:(simd_float4x4)camera projection:(simd_float4x4)projection
          coverage:(id<MTLTexture>)coverage sun:(simd_float3)sun sunlight:(simd_float3)sunlight
          distance:(float)distance defaultReceiver:(uint32_t)receiver
             visit:(uint32_t (^)(SCNNode *))visit;
@end

// MARK: - Opaque constant surfaces

// A page shares one material across immutable geometry. Vertex color.xyz
// supplies the baked tint and color.w is an exact row index (float4 only).
// Reserve contiguous rows on the publication thread, then update in place.
enum { MeshSurfaceCapacity = 120 };
typedef struct { simd_float4 base, emission; } MeshSurfaceRecord;
id<MTLLibrary> _Nullable MeshSurfaceLibrary(id<MTLDevice> _Nullable device);
@interface MeshSurfacePalette : NSObject
@property(nonatomic,readonly) SCNMaterial *material;
- (instancetype)initWithLibrary:(id<MTLLibrary>)library;
- (NSUInteger)reserveRows:(NSUInteger)count; // NSNotFound on overflow
- (void)setRows:(const MeshSurfaceRecord *)rows range:(NSRange)range;
- (void)setFogStart:(float)start end:(float)end exponent:(float)exponent;
@end

// MARK: - Geometry Buffers

static inline SCNGeometrySource *MeshFloatSource(NSData *data, SCNGeometrySourceSemantic semantic,
                                                NSInteger components, NSUInteger offset, NSUInteger stride) {
    return [SCNGeometrySource geometrySourceWithData:data semantic:semantic vectorCount:data.length / stride
                                     floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
                                          dataOffset:offset dataStride:stride];
}

// Planar attributes can each cost a full Metal allocation. Publish one
// immutable float stream with CPU-readable offsets for hits and deformation.
// Leave unsupported or already interleaved layouts untouched.
static inline NSArray<SCNGeometrySource *> *MeshInterleaveFloatSources(NSArray<SCNGeometrySource *> *sources) {
    NSInteger count = sources.firstObject.vectorCount;
    if (count <= 0 || sources.count < 2 || sources.count > 4) return sources;
    NSUInteger stride = 0;
    for (SCNGeometrySource *s in sources) {
        if (s.vectorCount != count || !s.floatComponents || s.bytesPerComponent != sizeof(float) ||
            s.componentsPerVector < 1 || s.componentsPerVector > 4 || s.dataOffset != 0) return sources;
        NSUInteger width = s.componentsPerVector * sizeof(float);
        if (s.dataStride != (NSInteger)width || (NSUInteger)count > s.data.length / width) return sources;
        stride += width;
    }
    if ((NSUInteger)count > NSUIntegerMax / stride) return sources;
    uint8_t *bytes = (uint8_t *)malloc(count * stride);
    if (!bytes) return sources;
    NSUInteger offset = 0;
    for (SCNGeometrySource *s in sources) {
        NSUInteger width = s.dataStride;
        __attribute__((objc_precise_lifetime)) NSData *data = s.data;
        const uint8_t *input = data.bytes;
        for (NSInteger i = 0; i < count; ++i)
            memcpy(bytes + i * stride + offset, input + i * width, width);
        offset += width;
    }
    NSData *stream = [NSData dataWithBytesNoCopy:bytes length:count * stride freeWhenDone:YES];
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:sources.count];
    offset = 0;
    for (SCNGeometrySource *s in sources) {
        [result addObject:MeshFloatSource(stream, s.semantic, s.componentsPerVector, offset, stride)];
        offset += s.dataStride;
    }
    return result;
}

static inline SCNGeometryElement *MeshTriangles(NSData *indices, NSUInteger indexSize) {
    return [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                        primitiveCount:indices.length / (3 * indexSize)
                                         bytesPerIndex:indexSize];
}

static inline SCNGeometryElement *MeshTriangleElement16(NSData *indices) {
    return MeshTriangles(indices, sizeof(uint16_t));
}

// A renderer or asset library owns this table and calls it on its geometry-publication
// thread. It never keeps old geometry or index bytes alive. Equality is byte equality,
// not pointer identity. Only small uint16 triangle lists enter this particular pool.
enum { MeshIndex16MaxBytes = 2048, MeshIndex16MaxEntries = 256 };
static inline NSHashTable<NSData *> *MeshCreateIndexPool16(void) {
    return [[NSHashTable alloc] initWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPersonality
                                       capacity:MeshIndex16MaxEntries];
}

static inline NSData *MeshCanonicalIndexData16(NSHashTable<NSData *> *pool, NSData *indices) {
    if (!indices.length || indices.length > MeshIndex16MaxBytes) return [indices copy];
    NSData *canonical = [pool member:indices];
    if (canonical) return canonical;
    // Foundation can leave expired weak buckets in -count until it rehashes.
    // Reclaim them only at the hard limit, not for each geometry.
    if (pool.count >= MeshIndex16MaxEntries) {
        NSArray<NSData *> *live = [pool allObjects];
        if (live.count < MeshIndex16MaxEntries) {
            [pool removeAllObjects];
            for (NSData *bytes in live) [pool addObject:bytes];
        }
    }
    canonical = [indices copy]; // A mutable import must not change after publication.
    if (pool.count < MeshIndex16MaxEntries) [pool addObject:canonical];
    return canonical;
}

static inline SCNGeometryElement *MeshPooledTriangleElement16(NSHashTable<NSData *> *pool, NSData *indices) {
    // Elements carry mutable primitiveRange and must remain independent.
    return MeshTriangleElement16(MeshCanonicalIndexData16(pool, indices));
}

static inline SCNGeometryElement *MeshTriangleElement(NSData *indices) {
    return MeshTriangles(indices, sizeof(uint32_t));
}

// Keep CPU inspection independent of the renderer's selected index width.
static inline BOOL MeshReadIndex(SCNGeometryElement *element, NSUInteger index, uint32_t * _Nullable value) {
    NSUInteger width = element.bytesPerIndex;
    NSData *data = element.data;
    if (!value || (width != 1 && width != 2 && width != 4) || index >= data.length / width) return NO;
    *value = 0;
    memcpy(value, (const uint8_t *)data.bytes + index * width, width);
    return YES;
}

// A producer accumulates ordinary uint32_t indices. Once the final vertex
// count is known, narrow losslessly where all addresses fit. SceneKit owns
// the returned element and never needs the temporary 32-bit stream.
static inline NSData * _Nullable MeshCompactTriangleIndices(NSData *indices, NSUInteger vertexCount, NSUInteger *width) {
    if (!indices.length || indices.length % (3 * sizeof(uint32_t)) || !vertexCount) return nil;
    NSUInteger count = indices.length / sizeof(uint32_t);
    const uint32_t *src = indices.bytes;
    // A large vertex pool can still have low-address material groups.
    // Avoid a second scan on the common small-mesh path.
    BOOL fits = YES;
    if (vertexCount > (NSUInteger)UINT16_MAX + 1) {
        for (NSUInteger i = 0; i < count; i++) {
            if (src[i] > UINT16_MAX) { fits = NO; break; }
        }
    }
    NSMutableData *narrow = fits ? [[NSMutableData alloc] initWithLength:count * sizeof(uint16_t)] : nil;
    uint16_t *dst = narrow.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) {
        if (src[i] >= vertexCount) return nil;
        if (fits) dst[i] = (uint16_t)src[i];
    }
    *width = fits ? sizeof(uint16_t) : sizeof(uint32_t);
    return fits ? narrow : indices;
}

static inline SCNGeometryElement * _Nullable MeshCompactTriangleElementInPool(
        NSData *indices, NSUInteger vertexCount, NSHashTable<NSData *> * _Nullable pool) {
    NSUInteger width;
    NSData *data = MeshCompactTriangleIndices(indices, vertexCount, &width);
    if (!data) return nil;
    if (pool && width==sizeof(uint16_t)) return MeshPooledTriangleElement16(pool,data);
    return MeshTriangles(data,width);
}

static inline SCNGeometryElement * _Nullable MeshCompactTriangleElement(NSData *indices, NSUInteger vertexCount) {
    return MeshCompactTriangleElementInPool(indices,vertexCount,nil);
}

// MARK: - Wheel profiles

// Visit each edge of a closed ring in order, including the seam. The caller
// chooses winding, materials and how to join the two corresponding edges.
static inline void MeshRingStrip(NSUInteger segments, void (NS_NOESCAPE ^edge)(NSUInteger, NSUInteger)) {
    for (NSUInteger i = 0; i < segments; i++) edge(i, (i + 1) % segments);
}

static inline simd_float3 MeshWheelRingDirection(float angle) {
    return (simd_float3){0, cosf(angle), sinf(angle)};
}

static inline simd_float3 MeshWheelRingPoint(float x, float radius, simd_float3 direction) {
    simd_float3 radial = direction * radius;
    return (simd_float3){x, radial.y, radial.z};
}

// MARK: - MeshBuilder
// Accumulates vertices and per-material triangle lists, then emits an SCNGeometry.
@interface MeshBuilder : NSObject<NSCopying>
@property(nonatomic, strong) NSMutableData *positions, *normals, *uvs, *colors, *uvs2;
@property(nonatomic) BOOL useColors, useUV2;
@property(nonatomic, readonly, copy) NSArray<NSData *> *indices;
@property(nonatomic, readonly) BOOL isEmpty;
- (instancetype)initWithMaterialCount:(NSInteger)materialCount colors:(BOOL)colors secondUV:(BOOL)secondUV;
- (uint32_t)vertex:(simd_float3)position
            normal:(simd_float3)normal
                uv:(simd_float2)uv
             color:(simd_float3)color
               uv2:(simd_float2)uv2;
- (void)triangle:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c;
- (void)quad:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c d:(uint32_t)d;
- (void)flatQuad:(NSInteger)slot
               a:(simd_float3)a
               b:(simd_float3)b
               c:(simd_float3)c
               d:(simd_float3)d
        uvOrigin:(simd_float2)uvOrigin
           color:(simd_float3)color;
- (void)box:(NSInteger)slot
     origin:(simd_float3)origin
      basis:(simd_float3x3)basis
       size:(simd_float3)size
      color:(simd_float3)color
        top:(BOOL)top
    topSlot:(nullable NSNumber *)topSlot
    vOffset:(float)vOffset;
- (void)smoothNormalsCreaseCosine:(float)creaseCosine;
- (SCNGeometry *)collisionGeometry;
- (SCNGeometry *)geometryMaterials:(NSArray<SCNMaterial *> *)materials skipping:(NSSet<NSNumber *> *)skipping;
@end

NS_ASSUME_NONNULL_END
