#import "SkeletalCharacterMotion.h"
#import <TargetConditionals.h>

#if TARGET_OS_OSX
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN
// Explicit owner-local preview backend. All data remains outside the game
// bundle; the caller owns the authorized location, appearance family and
// required semantic actions. No source game identity or game-world logic.
@interface SkeletalLocalCharacter : NSObject
@property(nonatomic,readonly,nullable) SCNNode *node;
// Element-aligned draw slots. Equal recipes can reference the same mutable
// material within this actor; no mutable material is shared across actors.
@property(nonatomic,readonly,nullable) NSArray<SCNMaterial *> *materials;
@property(nonatomic,readonly) int footContacts;
// Authored height in metres, including any requested uniform scale.
@property(nonatomic,readonly) double height;
// Retire an obsolete visual while retaining the exact logical pose/timeline.
// A suspended character has neither node nor per-instance materials; it must
// be explicitly rebound before advancing another animation request.
- (BOOL)suspendPresentation;
- (BOOL)resumePresentation;
- (void)setVisible:(BOOL)visible;
- (BOOL)applyRequest:(SkeletalMotionRequest)request deltaTime:(double)dt;
- (NSDictionary *)animationReceipt;
@end

@interface SkeletalLocalPack : NSObject
// Select the scene's queue before mounting any characters. CPU-only clients
// can continue to evaluate a pack without a renderer.
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue;
- (void)commitSkinning;
// Only needed when another queue (e.g. photo capture) consumes the scene.
- (void)waitForSkinning;
@property(nonatomic,readonly) BOOL comparisonOnly;
// Shared immutable skin source only: vertex offset table, influences and any
// per-joint decode ranges. Excludes rendered streams, textures and animations.
@property(nonatomic,readonly) NSUInteger retainedSkinInfluenceBytes;
@property(nonatomic,readonly) NSArray<NSString *> *appearanceKeys;
- (nullable instancetype)initWithURL:(NSURL *)url;
// In addition to ordinary looping locomotion, all required action names
// denote finite non-distance authored clips.
- (BOOL)validateAppearance:(NSString *)appearance family:(nullable NSString *)family
              requiredClips:(NSArray<NSString *> *)required;
- (nullable SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance
                                                     variant:(NSUInteger)variant
                                                    identity:(NSString *)identity
                                                targetHeight:(double)height;
// Keep this profile at its source scale for both geometry and playback.
- (nullable SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance
                                                     variant:(NSUInteger)variant
                                                    identity:(NSString *)identity;
@end
NS_ASSUME_NONNULL_END
#endif
