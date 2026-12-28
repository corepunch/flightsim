#pragma once
#import <SceneKit/SceneKit.h>
@protocol MTLDevice;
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

// MARK: - Service racks

// Wall origin in metres, local +Z into the room. One fixed-size set of
// receiver frames is shared by the metallic BSP materials in this world.
enum { WorldPipeMountLimit = 4 };
typedef struct { simd_float3 origin; float yaw; } WorldPipeMount;
typedef NS_ENUM(unsigned, WorldPipeFinish) {
    WorldPipeIron, WorldPipeSteel, WorldPipeChrome, WorldPipePaint, WorldPipeLamp
};
@interface WorldPipeEffects : NSObject
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithMounts:(const WorldPipeMount *)mounts count:(NSUInteger)count louvres:(BOOL)louvres;
- (void)bindMaterial:(SCNMaterial *)material finish:(WorldPipeFinish)finish tint:(simd_float3)tint;
- (void)updateAtTime:(double)time;
@end

@interface WorldScene : NSObject
- (instancetype)initWithParent:(SCNNode *)parent;
- (instancetype)initWithParent:(SCNNode *)parent device:(id<MTLDevice>)device;
@property(nonatomic,readonly) id<MTLDevice> device;
@property(nonatomic, strong) id<WorldRenderer> renderer;
// Commit a prepared renderer without leaving the same node installed in two
// owners. A failed transfer leaves both scenes unchanged.
- (BOOL)takeRendererFrom:(WorldScene *)staging;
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
