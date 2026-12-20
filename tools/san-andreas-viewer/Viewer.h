#import <Cocoa/Cocoa.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>

// MARK: - Prepared world

@interface SAPlacement : NSObject
@property(copy) NSString *model, *dictionary;
@property simd_float3 position, scale;
@property simd_quatf rotation;
@end

@interface SAWorld : NSObject
@property(readonly) NSURL *directory;
@property(readonly) NSString *city;
@property(readonly) NSArray<SAPlacement *> *placements;
@property(readonly) simd_float3 spawn;
@property(nonatomic) BOOL wireframe;
- (instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error;
- (SCNNode *)modelForPlacement:(SAPlacement *)placement;
- (void)trimModelsToIndexes:(NSIndexSet *)indexes;
@end

// MARK: - Scene and inspector

@interface SAViewer : SCNView
@property(readonly) SAWorld *world;
- (instancetype)initWithWorld:(SAWorld *)world;
- (void)inspectAtPoint:(NSPoint)point;
- (void)dismissInspector;
- (NSData *)capture;
- (void)screenshot;
@end

@interface SAInspector : NSView
- (instancetype)initWithPlacement:(SAPlacement *)placement root:(SCNNode *)root hit:(SCNHitTestResult *)hit;
- (void)clearHighlight;
@end
