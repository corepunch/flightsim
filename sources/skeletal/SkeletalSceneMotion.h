#import "Skeletal.h"
#import "SkeletalCharacterMotion.h"

NS_ASSUME_NONNULL_BEGIN

// Production human skins (USD and local weighted meshes) are Y-up, +Z
// forward. Games pass a horizontal direction in their own parent frame;
// a vehicle anchor is allowed to be -Z without changing any source clip.
static inline simd_quatf SkeletalModelFacing(simd_float2 forwardXZ) {
    return simd_quaternion(atan2f(forwardXZ.x,forwardXZ.y),(simd_float3){0,1,0});
}

// SceneKit's independently authored USD clips are another implementation of
// the common physical timeline. The game supplies its semantic clip names,
// measured duration/stride/contact metadata and explicit action anchors.
@interface SkeletalSceneTake : NSObject
@property(nonatomic,readonly) NSUInteger slot;
@property(nonatomic,readonly) SkeletalClip *clip;
@property(nonatomic,readonly) SkeletalMotionTiming timing;
@property(nonatomic,readonly) NSArray<NSNumber *> *contacts;
- (nullable instancetype)initWithSlot:(NSUInteger)slot clip:(SkeletalClip *)clip
                                timing:(SkeletalMotionTiming)timing
                         contactPhases:(NSArray<NSNumber *> *)contacts;
@end

@interface SkeletalScenePlayback : NSObject
@property(nonatomic,readonly) NSInteger footContacts;
@property(nonatomic,readonly,nullable) NSString *identity;
- (nullable instancetype)initWithArmature:(nullable SCNNode *)armature
                                 takes:(NSDictionary<NSString *,SkeletalSceneTake *> *)takes
                                 scale:(double)scale;
// Bind a stable logical actor; the armature and its current SceneKit tracks
// remain the same. A temporary construction identity is never a motion clock.
- (BOOL)applyRequest:(SkeletalMotionRequest)request identity:(NSString *)identity deltaTime:(double)dt;
// A transient take keeps its slot until its outgoing track finishes blending.
- (BOOL)setTake:(nullable SkeletalSceneTake *)take forSemantic:(NSString *)semantic;
- (void)setVisible:(BOOL)visible;
// A manual timeline can accept requests without an armature and reinstall
// its exact samples and weights when the presentation is rebound.
- (BOOL)suspendPresentation;
- (BOOL)resumePresentationOnArmature:(SCNNode *)armature;
- (NSDictionary *)animationReceipt;
@end

NS_ASSUME_NONNULL_END
