#pragma once
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>

// A material binding is one static source shader/texture variant. Different
// draw batches may share it; per-instance changes require a material copy.
typedef void (^WorldStaticMaterialVisitor)(NSString *sourceName, SCNMaterial *material);

// A renderer supplies static scenery in engine metres (+Y up, -Z forward).
// A scene swaps it on its render thread. Cameras, actors and physics stay owned
// by the host. A streaming renderer receives the current camera after it moves.
@protocol WorldRenderer <NSObject>
@property(nonatomic, readonly) SCNNode *node;
@optional
// Visit each actual world-owned static material binding once, not resolver prototypes.
- (void)enumerateStaticMaterials:(WorldStaticMaterialVisitor)visitor;
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end

// Other scenery providers can use the scene graph fallback without knowing
// how a particular map format binds materials to its draw batches.
void WorldEnumerateStaticMaterials(id<WorldRenderer> renderer, WorldStaticMaterialVisitor visitor);

@protocol WorldRenderLoaderV1;
@interface WorldScene : NSObject
- (instancetype)initWithParent:(SCNNode *)parent;
@property(nonatomic, strong) id<WorldRenderer> renderer;
// Optional host-selected render-only asset provider for compatible streamed
// child sections. The active renderer, collision, and lighting stay separate.
@property(nonatomic, strong, nullable) id<WorldRenderLoaderV1> renderLoader;
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end

// MARK: - World-loader extension point

// All traces use engine coordinates and metres. A movement trace also hits
// player-only barriers; a solid trace ignores them. Fractions are in [0, 1].
typedef NS_ENUM(NSUInteger, WorldTracePurpose) {
    WorldTraceSolid,
    WorldTraceMovement,
};

typedef struct {
    float fraction;
    BOOL hit, startSolid;
    simd_float3 normal;
} WorldTrace;

@protocol WorldCollisionV1 <NSObject>
- (WorldTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                  mins:(simd_float3)mins maxs:(simd_float3)maxs purpose:(WorldTracePurpose)purpose;
@end

// Resolve a source material and report its pixel dimensions. Nil skips a face.
typedef SCNMaterial *(^WorldMaterialResolver)(NSString *name, CGSize *pixelSize);

@protocol WorldAssetV1 <NSObject>
@property(nonatomic, readonly) id<WorldCollisionV1> collision;
- (id<WorldRenderer>)rendererWithMaterials:(WorldMaterialResolver)materials error:(NSError **)error;
@end

@protocol WorldLoaderV1 <NSObject>
- (id<WorldAssetV1>)loadWorldAtURL:(NSURL *)url unitsPerMeter:(float)scale error:(NSError **)error;
@end

// A render-only provider for streamed scenery whose host owns collision and
// lighting. Baked maps retain their own lightmap binding; authored vertex
// worlds keep the resolver's actual shared materials and their live lighting.
// A loader must reject unsupported lighting policies, not silently convert
// baked illumination into a dynamic material.
typedef NS_ENUM(NSUInteger, WorldRenderLighting) {
    WorldRenderLightingBaked,
    WorldRenderLightingAuthoredVertex,
};
@protocol WorldRenderLoaderV1 <NSObject>
- (id<WorldRenderer>)loadRendererAtURL:(NSURL *)url unitsPerMeter:(float)scale
                               lighting:(WorldRenderLighting)lighting
                              materials:(WorldMaterialResolver)materials error:(NSError **)error;
@end
