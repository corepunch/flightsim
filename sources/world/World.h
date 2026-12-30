#pragma once
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <simd/simd.h>

// MARK: - Static world draws

// A material binding is one static source shader/texture variant. Different
// draw batches may share it; per-instance changes require a material copy.
typedef void (^WorldStaticMaterialVisitor)(NSString *sourceName, SCNMaterial *material);

// A renderer supplies static scenery in engine metres (+Y up, -Z forward).
// A scene swaps it on its render thread. Cameras, actors and physics stay owned
// by the host. A streaming renderer receives the current camera after it moves.
@protocol WorldRenderer <NSObject>
// Renderers that encode a complete backdrop have no scene node.
@property(nonatomic, readonly) SCNNode *node;
@optional
// Encodes all world and actor draws into the supplied colour and depth targets.
// The display or capture owner presents the result and composes any HUD.
- (void)encodeFrame:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass
             bounds:(CGRect)bounds;
- (void)encodeWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass
             camera:(SCNNode *)camera;
// Optional resolve for renderers sampling the completed world and actor attachments.
- (void)resolveWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass;
// Completed GPU time in seconds outside the display command buffer.
- (double)prepassGPUTime;
// Visit each actual world-owned static material binding once, not resolver prototypes.
- (void)enumerateStaticMaterials:(WorldStaticMaterialVisitor)visitor;
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end

// Load-time inputs only. The renderer shares identical maps across surfaces.
@interface WorldSurfaceRecipe : NSObject
@property(nonatomic,copy) NSURL *diffuse, *emission;
@property(nonatomic) BOOL repeatU, repeatV;
@property(nonatomic) float alphaThreshold, emissionScale;
@property(nonatomic) simd_float3 tint, glow;
@end
typedef WorldSurfaceRecipe *(^WorldSurfaceResolver)(NSString *name);
// Inspection only. RGBA8 rows are borrowed for the duration of a batch visit.
typedef void (^WorldVertexColorVisitor)(NSString *name, const uint8_t *rgba, NSUInteger count, NSUInteger stride);

@protocol WorldMetalSurfaceRenderer <WorldRenderer>
- (void)setVisibilityTexture:(id<MTLTexture>)texture bounds:(simd_float4)bounds;
- (void)setEffectPosition:(simd_float4)position color:(simd_float4)color;
- (NSDictionary *)metalGeometryStats;
- (void)enumerateVertexColors:(WorldVertexColorVisitor)visitor;
@end

// Other scenery providers can use the scene graph fallback without knowing
// how a particular map format binds materials to its draw batches.
void WorldEnumerateStaticMaterials(id<WorldRenderer> renderer, WorldStaticMaterialVisitor visitor);

// MARK: - Service racks

// Wall origin in metres, local +Z into the room.
enum { WorldPipeMountLimit = 4 };
typedef struct { simd_float3 origin; float yaw; } WorldPipeMount;
@interface WorldPipeEffects : NSObject
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithMounts:(const WorldPipeMount *)mounts count:(NSUInteger)count louvres:(BOOL)louvres;
- (void)updateAtTime:(double)time;
@end

@interface WorldScene : NSObject
- (instancetype)initWithParent:(SCNNode *)parent;
- (instancetype)initWithParent:(SCNNode *)parent device:(id<MTLDevice>)device;
@property(nonatomic,readonly) id<MTLDevice> device;
// Optional presentation queue for ordered dynamic geometry uploads.
@property(nonatomic,strong) id<MTLCommandQueue> commandQueue;
@property(nonatomic, strong) id<WorldRenderer> renderer;
@property(nonatomic) BOOL supportsWorldPass;
@property(nonatomic,readonly) BOOL rendersCompleteFrame;
@property(nonatomic,weak,readonly) SCNScene *scene;
@property(nonatomic,weak,readonly) SCNNode *camera;
@property(nonatomic,weak,readonly) SCNNode *parent;
// The presentation owner decides when to allocate or retire its scene graph.
- (void)setSceneGraphPreparation:(void (^)(void))prepare release:(void (^)(void))release;
- (void)setSceneGraph:(SCNScene *)scene camera:(SCNNode *)camera parent:(SCNNode *)parent;
- (void)prepareSceneGraph;
- (void)releaseSceneGraph;
// A complete Metal renderer encodes the frame and can receive a nil SceneKit
// renderer. Scene-based worlds use the host renderer instead.
- (void)renderAtTime:(NSTimeInterval)time renderer:(SCNRenderer *)renderer
              bounds:(CGRect)bounds commands:(id<MTLCommandBuffer>)commands
                pass:(MTLRenderPassDescriptor *)pass;
// Split update/render lets physics-driven cameras settle before the native pass.
- (void)renderAtTime:(NSTimeInterval)time renderer:(SCNRenderer *)renderer
              bounds:(CGRect)bounds commands:(id<MTLCommandBuffer>)commands
                pass:(MTLRenderPassDescriptor *)pass sceneUpdated:(BOOL)updated;
// HUD-free capture through the same world and actor passes. The caller
// owns the image. No photo surfaces persist between requests.
- (CGImageRef)newWorldImageAtTime:(NSTimeInterval)time size:(CGSize)size CF_RETURNS_RETAINED;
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
@optional
- (id<WorldMetalSurfaceRenderer>)metalRendererWithDevice:(id<MTLDevice>)device
                                               surfaces:(WorldSurfaceResolver)surfaces error:(NSError **)error;
@end

@protocol WorldLoaderV1 <NSObject>
- (id<WorldAssetV1>)loadWorldAtURL:(NSURL *)url unitsPerMeter:(float)scale error:(NSError **)error;
@end
