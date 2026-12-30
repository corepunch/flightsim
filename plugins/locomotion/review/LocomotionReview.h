#pragma once
#include "../Locomotion.h"

// MARK: - Fixed test courses

typedef struct {
    simd_float3 position;
    float yaw;
    const char *action;
} LocomotionReviewSample;

// Elapsed seconds, metres, +Y up, +Z forward. Unknown courses have duration zero.
double LocomotionReviewDuration(const char *course);
LocomotionReviewSample LocomotionReviewAt(const char *course, double seconds);

typedef struct {
    float startX, endX;
    float startY, endY;
} LocomotionReviewSurface;

// The stage and support query share the same span and piecewise-linear profile.
#define LOCOMOTION_REVIEW_HALF_WIDTH 1.2f
const LocomotionReviewSurface *LocomotionReviewSurfaces(const char *course, unsigned *count);
// The context is a course name. All patches belong to the same static world.
bool LocomotionReviewSupport(void *context, simd_float3 candidate, float yaw,
                             uint64_t supportID, LocomotionSupport *support);
float LocomotionReviewRootHeight(const char *course, simd_float2 xz);

#ifdef __OBJC__
#import <SceneKit/SceneKit.h>

// MARK: - Review stage

// The caller mounts its own character under root and advances it exactly once
// per simulation tick. Cameras translate with the root without inheriting yaw.
@interface LocomotionReviewStage : NSObject
@property(nonatomic,readonly) SCNScene *scene;
@property(nonatomic,readonly) SCNNode *root;
@property(nonatomic,readonly) SCNNode *camera;
+ (NSArray<NSString *> *)views;
- (void)prepareCourse:(const char *)course;
- (void)observe:(NSString *)view;
- (void)followYaw:(float)yaw pitch:(float)pitch distance:(float)distance;
- (void)hideBiped;
- (void)showBiped:(LocomotionBipedPose)pose landing:(simd_float3)landing;
@end
#endif
