#pragma once
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>

// A renderer supplies static scenery in engine metres (+Y up, -Z forward).
// A scene swaps it on its render thread. Cameras, actors and physics stay owned
// by the host. A streaming renderer receives the current camera after it moves.
@protocol WorldRenderer <NSObject>
@property(nonatomic, readonly) SCNNode *node;
@optional
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end

@interface WorldScene : NSObject
- (instancetype)initWithParent:(SCNNode *)parent;
@property(nonatomic, strong) id<WorldRenderer> renderer;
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

enum { WorldLoaderVersion1 = 1 };

// Built-in plugins register at startup; games resolve a provider by stable ID
// and exact interface version. Duplicate registrations cannot replace one.
@interface WorldLoaderRegistry : NSObject
@property(class, nonatomic, readonly) WorldLoaderRegistry *shared;
- (BOOL)registerLoader:(id<WorldLoaderV1>)loader identifier:(NSString *)identifier version:(NSUInteger)version;
- (id<WorldLoaderV1>)loaderWithIdentifier:(NSString *)identifier version:(NSUInteger)version error:(NSError **)error;
@end
