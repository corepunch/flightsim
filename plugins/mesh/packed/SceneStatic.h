#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import "StaticPropVertex.h"

// Optional typed static render stream. Authoritative physics/navigation never
// reads a transformed SceneKit node; mesh-specific callers ask this view for
// authored-space values when positioning lights or verifying geometry.
@interface MeshStaticPropStream : NSObject
@property(nonatomic,readonly) id<MTLBuffer> buffer;
@property(nonatomic,readonly) NSUInteger count, byteOffset, byteLength;
@property(nonatomic,readonly) float positionTicks;
@property(nonatomic,readonly) simd_float3 centerTicks;
@property(nonatomic,readonly) simd_float3 authoredLow,authoredHigh;
- (instancetype)initWithBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset vertices:(const void *)src count:(NSUInteger)n
                    visibility:(const uint8_t *)ao frame:(MeshPropFrame)frame;
- (NSArray<SCNGeometrySource *> *)sources;
- (simd_float3)point:(NSUInteger)i;
- (simd_float3)normal:(NSUInteger)i;
- (simd_float2)uv:(NSUInteger)i;
- (float)visibility:(NSUInteger)i;
@end
// SceneKit may return a different SCNGeometrySource wrapper later. The
// geometry (and any intentional per-scene material clone), not a temporary
// source wrapper, owns the typed view into the Metal buffer.
void MeshStaticPropBind(SCNGeometry *geometry,MeshStaticPropStream *stream);
MeshStaticPropStream *MeshStaticPropData(SCNGeometry *geometry);
SCNGeometry *MeshStaticPropCopy(SCNGeometry *geometry);
SCNNode *MeshStaticPropNode(SCNGeometry *geometry);
BOOL MeshStaticPropBounds(SCNGeometry *geometry,SCNVector3 *low,SCNVector3 *high);
void MeshStaticPropApplyUV(SCNMaterialProperty *map);
