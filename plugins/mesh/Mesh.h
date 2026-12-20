#pragma once

#import <SceneKit/SceneKit.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - Geometry Buffers

static inline SCNGeometrySource *MeshFloatSource(NSData *data, SCNGeometrySourceSemantic semantic,
                                                NSInteger components, NSUInteger offset, NSUInteger stride) {
    return [SCNGeometrySource geometrySourceWithData:data semantic:semantic vectorCount:data.length / stride
                                     floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
                                          dataOffset:offset dataStride:stride];
}

static inline SCNGeometryElement *MeshTriangleElement(NSData *indices) {
    return [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                        primitiveCount:indices.length / (3 * sizeof(uint32_t))
                                         bytesPerIndex:sizeof(uint32_t)];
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
