#pragma once
#import <SceneKit/SceneKit.h>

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

// Loads the static world model from an IBSP v38 or v46 file, with baked RGB lightmaps.
// The game resolves a texture name and supplies the diffuse image's pixel size.
// Return nil to omit a surface, for instance when richer prop models cover it.
typedef SCNMaterial *(^BSPTextureMaterial)(NSString *name, CGSize *pixelSize);
@interface BSPWorld : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) BOOL hasAuthoredMaterialCoordinates;
@property(nonatomic, readonly) NSInteger bspVersion;
- (instancetype)initWithURL:(NSURL *)url unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve error:(NSError **)error;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end
