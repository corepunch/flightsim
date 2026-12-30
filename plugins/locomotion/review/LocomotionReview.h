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

#ifdef __OBJC__
#import <SceneKit/SceneKit.h>

// MARK: - Offline stage

// The caller mounts its own character under root and advances it exactly once
// per simulation tick. Cameras translate with the root without inheriting yaw.
@interface LocomotionReviewStage : NSObject
@property(nonatomic,readonly) SCNScene *scene;
@property(nonatomic,readonly) SCNNode *root;
@property(nonatomic,readonly) SCNNode *camera;
+ (NSArray<NSString *> *)views;
- (void)observe:(NSString *)view;
- (void)showBiped:(LocomotionBipedPose)pose landing:(simd_float3)landing;
@end
#endif
