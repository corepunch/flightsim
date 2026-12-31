#import "Harbor.h"
#import "HAction.h"
#import "../../../plugins/locomotion/Locomotion.h"

NS_ASSUME_NONNULL_BEGIN
@class SkeletalLocalDirectDrawData;

// Scene ownership and action resolution are independent of skin encoding.
// Every logical actor receives one playback, kept for all supported actions.
@protocol HCharacterVisual <NSObject>
@property(nonatomic,readonly,nullable) SCNNode *node;
@property(nonatomic,readonly,nullable) SkeletalLocalDirectDrawData *directDrawData;
@property(nonatomic,readonly) int footContacts;
- (void)setVisible:(BOOL)visible;
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity
            player:(BOOL)player deltaTime:(float)dt;
- (NSDictionary *)animationReceipt;
- (double)verticalMotionDuration:(NSString *)semantic;
- (BOOL)suspendPresentation;
- (BOOL)resumePresentation;
- (float)presentationHeight;
@property(nonatomic,readonly,nullable) NSArray<SCNMaterial *> *materialInstances;
@optional
// The caller publishes the matching world-space root height. The query and
// context are borrowed until the caller replaces or clears them.
- (void)setGroundHeight:(float)y query:(LocomotionSupportQuery _Nullable)query context:(void * _Nullable)context;
// Read-only inspection of the current solve. No advance or animation sampling.
- (BOOL)readBipedPose:(LocomotionBipedPose *)pose landing:(simd_float3 *)landing;
@end

// Publish only an accepted pose at the caller's current physical anchor.
void HCharacterPresentAction(id<HCharacterVisual> visual, SCNNode *root, HCharacterAction action,
                             NSString *identity, BOOL player, BOOL visible, float dt);

NSURL * _Nullable HCharacterPackURL(void);

// The world renderer needs actor visuals and frame submission, not pack ownership.
@protocol HCharacterVisualSource <NSObject>
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue;
- (void)commitSkinning;
- (nullable id<HCharacterVisual>)characterWithIdentity:(NSString *)identity
                 appearance:(NSString *)appearance clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented;
- (nullable id<HCharacterVisual>)directCharacterWithIdentity:(NSString *)identity
                 appearance:(NSString *)appearance clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented;
@end

@interface HCharacterVisualLibrary : NSObject <HCharacterVisualSource>
- (void)waitForSkinning;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (nullable instancetype)initWithError:(NSError **)error;
// Patrol characters move with the private ground takes when they are installed.
// Clear it to compare against the procedural gait, which needs no takes.
@property(nonatomic) BOOL groundClipsEnabled;
@property(nonatomic,readonly) BOOL groundClipsInstalled;
- (nullable id<HCharacterVisual>)characterWithIdentity:(NSString *)identity
                                    appearance:(NSString *)appearance clothVariant:(NSUInteger)clothVariant;
@end
NS_ASSUME_NONNULL_END
