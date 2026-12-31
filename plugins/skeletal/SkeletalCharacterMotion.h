#import <Foundation/Foundation.h>
#import <simd/simd.h>
#import "../locomotion/Locomotion.h"

NS_ASSUME_NONNULL_BEGIN

// Game-independent request. Meaningful names (idle, walk, a particular
// authored action), clock and physical coordinate anchor are chosen by the
// game adapter; this layer never interprets a game role, vehicle or actor.
typedef NS_ENUM(NSInteger,SkeletalMotionClock) {
    SkeletalMotionClockTime = LocomotionClockTime,
    SkeletalMotionClockDistance = LocomotionClockDistance,
    SkeletalMotionClockNormalized = LocomotionClockNormalized,
    SkeletalMotionClockHold = LocomotionClockHold
};
typedef struct {
    __unsafe_unretained NSString * _Nullable semantic;
    SkeletalMotionClock clock;
    NSInteger anchor;
    BOOL ground, resting;
    float progress, speed;
} SkeletalMotionRequest;

// Authored column-major double-precision joint matrices. All samples use the
// same explicit hierarchy and original local offsets; no bone-name heuristic
// or joint-count-dependent behavior belongs in the runtime.
@interface SkeletalOffsetRig : NSObject
@property(nonatomic,readonly) NSArray<NSString *> *names;
@property(nonatomic,readonly) NSArray<NSNumber *> *parents;
@property(nonatomic,readonly) NSData *bindWorld;
- (nullable instancetype)initWithNames:(NSArray<NSString *> *)names
                               parents:(NSArray<NSNumber *> *)parents
                             bindWorld:(NSData *)bindWorld;
- (BOOL)validWorldPose:(NSData *)pose;
- (nullable NSData *)interpolate:(NSData *)a toward:(NSData *)b fraction:(double)fraction;
@end

@interface SkeletalOffsetClip : NSObject
@property(nonatomic,readonly) NSString *semantic;
@property(nonatomic,readonly) SkeletalOffsetRig *rig;
@property(nonatomic,readonly) double duration;
@property(nonatomic,readonly) double framesPerSecond;
@property(nonatomic,readonly) NSUInteger frameCount;
// If the author provided the final key of a cycle, it ends the last interval.
@property(nonatomic,readonly) NSUInteger sampleIntervals;
@property(nonatomic,readonly) BOOL looping;
@property(nonatomic,readonly) BOOL verticalRootMotion;
// At least one support point stays planted throughout this cycle.
@property(nonatomic,readonly) BOOL continuousGroundContact;
// Optional authored finite ground-action transition contract. Entry progress
// must end before the actual contact event; exit duration is in seconds.
// Door/seat anchors never blend across coordinate frames.
@property(nonatomic,readonly) double groundBlendInEnd;
@property(nonatomic,readonly) double groundBlendOutSeconds;
// Distance travelled by the authored cycle, at the model's reference scale.
// Zero means this clip must not be used by a distance clock.
@property(nonatomic,readonly) double distanceMetresPerCycle;
// Contact phases are authored/measured metadata in source clip time, [0,1).
@property(nonatomic,readonly) double stancePhase;
@property(nonatomic,readonly) NSUInteger stridesPerClip;
@property(nonatomic,readonly) NSArray<NSNumber *> *contactPhases;
- (nullable instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig
                                  record:(NSDictionary *)record;
- (nullable NSData *)samplePhase:(double)phase;
@end

// One rig's load-scoped compact track registration. Distinct clip metadata
// retains independently validated semantics, but identical cooked bytes share
// a compact frame owner and its bounded two-key decode cache.
@interface SkeletalCompactClipPreparation : NSObject
- (nullable instancetype)initWithRig:(SkeletalOffsetRig *)rig;
- (nullable SkeletalOffsetClip *)clipWithSemantic:(NSString *)semantic record:(NSDictionary *)record;
@end

FOUNDATION_EXPORT const double SkeletalMotionTransitionSeconds;

// Common playback timing; both USD and exact-offset skins use this same
// state machine. A stride is one left/right gait cycle.
typedef LocomotionStrideTiming SkeletalMotionTiming;

// Objective-C view of LocomotionStride. It adds only the clip name that a
// held request has to repeat.
@interface SkeletalMotionTimeline : NSObject
@property(nonatomic,readonly) double sourcePhase;
@property(nonatomic,readonly) double stridePhase;
@property(nonatomic,readonly) NSInteger footContacts;
@property(nonatomic,readonly) BOOL anchorChanged;
@property(nonatomic,readonly) double stationaryRequestSeconds;
- (nullable instancetype)initWithIdentity:(NSString *)identity scale:(double)scale;
// Resolve transient idle requests before choosing the clip. When a sustained
// stop crosses the common window, consume only the remaining time on idle.
// The requested speed is actual root speed; no synthetic distance is added.
- (SkeletalMotionRequest)resolveRequest:(SkeletalMotionRequest)action deltaTime:(double *)dt;
- (BOOL)advance:(SkeletalMotionRequest)action timing:(SkeletalMotionTiming)timing
   contactPhases:(NSArray<NSNumber *> *)contacts deltaTime:(double)dt;
- (double)phaseForTiming:(SkeletalMotionTiming)timing;
@end

// One simulation-driven clock for idle, gait cycles and explicit actions.
// Optional per-instance generator for grounded idle, walk and run. One advance
// consumes the resolved physical transform. Reading the pose is side-effect free.
@protocol SkeletalGroundMotion <NSObject>
@property(nonatomic,readonly) NSData *worldPose;
@property(nonatomic,readonly) double phase; // Unit stride relative to left stance.
@property(nonatomic,readonly) NSInteger footContacts;
- (BOOL)advanceSeconds:(double)seconds restarting:(BOOL)restart;
@optional
// True when the generator also owns the run. It then decides the sole height
// throughout, so a flight phase is not pulled down to the ground.
@property(nonatomic,readonly) BOOL coversRun;
@end

// Gait phase is relative to each clip's stance landmark, so walk/run
// transitions do not restart at a different planted foot. Root placement
// belongs to the calling game simulation and renderer, not to this evaluator.
@interface SkeletalOffsetPlayback : NSObject
@property(nonatomic,readonly) SkeletalOffsetRig *rig;
@property(nonatomic,readonly) NSData *worldPose;
@property(nonatomic,readonly,nullable) NSString *semantic;
@property(nonatomic,readonly) double sourcePhase;
@property(nonatomic,readonly) double blendFraction;
// Presentation metadata only. Never applied to the authored world poses.
@property(nonatomic,readonly) double groundContactWeight;
@property(nonatomic,readonly,nullable) NSString *outgoingSemantic;
@property(nonatomic,readonly) double outgoingPhase;
@property(nonatomic,readonly) NSInteger footContacts;
@property(nonatomic,readonly) BOOL transitioning;
// Zero for missing or externally elevated actions.
- (double)verticalMotionDuration:(NSString *)semantic;
- (nullable instancetype)initWithRig:(SkeletalOffsetRig *)rig
                              clips:(NSDictionary<NSString *, SkeletalOffsetClip *> *)clips
                           identity:(NSString *)identity
                              scale:(double)scale;
- (nullable instancetype)initWithRig:(SkeletalOffsetRig *)rig
                              clips:(NSDictionary<NSString *, SkeletalOffsetClip *> *)clips
                           identity:(NSString *)identity scale:(double)scale
                       groundMotion:(nullable id<SkeletalGroundMotion>)motion;
@property(nonatomic,readonly) BOOL procedural;
- (BOOL)applyRequest:(SkeletalMotionRequest)action deltaTime:(double)dt;
// Deferred sampling is exact: the logical timeline advances, transition
// endpoints are preserved, and worldPose can materialize on demand.
- (BOOL)applyRequest:(SkeletalMotionRequest)action deltaTime:(double)dt evaluatePose:(BOOL)evaluate;
@end

// Exact per-influence local position *and normal* offset encoding. A point
// with several different source offsets cannot be reduced to one bind point.
@interface SkeletalOffsetSkin : NSObject
// Validated immutable streams for transfer to Metal. The presence of ranges
// selects FSSkinInfluence16, otherwise records contain FSSkinInfluence32.
@property(nonatomic,readonly) NSData *starts, *records;
@property(nonatomic,readonly,nullable) NSData *ranges;
@property(nonatomic,readonly) simd_double4x4 basis;
@property(nonatomic,readonly) NSUInteger vertexCount;
- (nullable instancetype)initWithRig:(SkeletalOffsetRig *)rig
                              starts:(NSData *)starts
                             records:(NSData *)records
                               basis:(NSData *)basis
                         vertexCount:(NSUInteger)vertexCount;
// For cooked runtime profiles only. Falls back to the exact source representation
// when packing would cost more memory or exceed the local error budget.
- (nullable instancetype)initCompactWithRig:(SkeletalOffsetRig *)rig
                                     starts:(NSData *)starts
                                    records:(NSData *)records
                                      basis:(NSData *)basis
                                vertexCount:(NSUInteger)vertexCount;
// Index offsets, influence rows and their decode table only (not GPU/RSS).
@property(nonatomic,readonly) NSUInteger retainedInfluenceBytes;
- (BOOL)evaluate:(NSData *)pose positions:(NSData * _Nullable * _Nonnull)positions
          normals:(NSData * _Nullable * _Nonnull)normals;
@end

NS_ASSUME_NONNULL_END
