#import <Foundation/Foundation.h>
#import "Sandbox.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

static void Check(BOOL ok, const char *message) {
    if (!ok) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(1);
    }
}

@interface SandboxTestCollision : NSObject <WorldCollisionV1>
@property (nonatomic) float wallX;
@end

@implementation SandboxTestCollision
- (WorldTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                  mins:(simd_float3)mins maxs:(simd_float3)maxs purpose:(WorldTracePurpose)purpose {
    (void)mins; (void)maxs; (void)purpose;
    WorldTrace hit = {0};
    if (start.x < self.wallX && end.x >= self.wallX) {
        hit.hit = YES;
        hit.fraction = (self.wallX - start.x) / (end.x - start.x);
        hit.normal = (simd_float3){-1, 0, 0};
    }
    return hit;
}
@end

int main(void) {
    @autoreleasepool {
        SandboxWalk idle = SandboxWalkWish(0, (simd_float2){0, 0}, 2.6f, 5.4f, 0.85f);
        Check(!idle.moving && idle.speed == 0, "idle stick stays still");
        SandboxWalk run = SandboxWalkWish(0, (simd_float2){0, 1}, 2.6f, 5.4f, 0.85f);
        Check(run.moving && fabsf(run.speed - 5.4f) < 0.001f, "full stick runs");

        simd_float3 clamped = SandboxClampBounds((simd_float3){9, 0, 0}, (simd_float3){-2, -1, -2},
                                                 (simd_float3){2, 3, 2}, 0.4f);
        Check(fabsf(clamped.x - 1.6f) < 0.001f, "street bounds clamp the hull");

        SandboxTestCollision *world = [SandboxTestCollision new];
        world.wallX = 1.0f;
        SandboxHull hull = { .mins = {-0.3f, 0, -0.3f}, .maxs = {0.3f, 1.6f, 0.3f}, .stepHeight = 0.38f };
        simd_float3 blocked = SandboxSlideMove(world, (simd_float3){0, 0, 0}, (simd_float3){2, 0, 0}, hull);
        Check(blocked.x < 1.0f, "BSP slide stops before the wall");
        simd_float3 pulled = SandboxPullCamera(world, (simd_float3){0, 1, 0}, (simd_float3){3, 1, 0}, 0.14f);
        Check(pulled.x < 1.0f, "camera pull stays inside the wall");

        SandboxFollowCamera camera = SandboxFollowCameraMake();
        SandboxCameraProfile profile = SandboxHarborCameraProfile();
        SandboxCameraFrame walking = SandboxFollowCameraFrame(camera, (simd_float3){0, 0, 0},
                                                              (simd_float3){1, 0, 0}, 0, profile);
        Check(fabsf(walking.boom.x + 5.2f) < 0.001f, "walk camera keeps the Harbor boom");
        float yaw = 0;
        SandboxFollowCameraEnter(&camera, (simd_float3){0, 0, 0}, (simd_float3){0, 0, 0}, true, &yaw, true,
                                 (float)M_PI_2, profile.duration, profile.duration);
        Check(camera.blend >= 0.999f, "boarding blend reaches the vehicle");
        SandboxFollowCameraWalk(&camera, profile.duration, profile.duration);
        Check(camera.blend <= 0.001f, "exit blend returns to walking");

        SandboxHint hints[] = {
            { .position = {0, 0, 0}, .radius = 2.0f, .priority = 1, .index = 4 },
            { .position = {0.4f, 0, 0}, .radius = 2.0f, .priority = 3, .index = 9 },
        };
        Check(SandboxNearestHint(hints, 2, (simd_float3){0.1f, 0, 0}) == 9, "higher priority prompt wins");
        Check(SandboxNearestHint(hints, 2, (simd_float3){8, 0, 0}) == -1, "out of range hint is ignored");

        SandboxPatrol actor = { .position = {0, 0, 0}, .waypoint = 0 };
        simd_float3 route[] = { {0, 0, 0}, {0, 1.2f, 4} };
        SandboxPatrolAdvance(&actor, route, 2, 1.2f, 0.6f, 0.1f);
        Check(actor.waypoint == 1 && actor.speed == 0, "patrol snaps to the first waypoint");
        SandboxPatrolAdvance(&actor, route, 2, 1.2f, 0.6f, 0.5f);
        Check(actor.position.z > 0.5f && fabsf(actor.position.y - 1.2f) < 0.001f, "patrol walks the next leg");
        Check(SandboxGaitSlot(0.1f, 0.2f, 3.4f) == 0, "idle gait");
        Check(SandboxGaitSlot(4.0f, 0.2f, 3.4f) == 2, "run gait");

        SandboxHeat heat = SandboxHeatMake();
        SandboxHeatRaise(&heat, 2, 80);
        Check(heat.level == 2 && heat.bounty == 80, "heat raise stacks stars and bounty");
        SandboxHeatRaise(&heat, 9, 10);
        Check(heat.level == 5, "heat clamps at five stars");
        Check(!SandboxHeatCool(&heat, 4.0f, 12.0f) && heat.level == 5, "partial cool keeps the tier");
        Check(SandboxHeatCool(&heat, 8.0f, 12.0f) && heat.level == 4, "cool drops one star");
        SandboxHeatClear(&heat);
        Check(heat.level == 0 && heat.bounty == 0, "clearing heat resets the wanted state");
        puts("PASS: sandbox walk, camera, prompts, patrol and heat");
    }
    return 0;
}
