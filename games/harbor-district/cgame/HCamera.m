#import "Harbor.h"
#import "Sandbox.h"

HarborFollowCamera HarborFollowCameraMake(void) {
    SandboxFollowCamera camera = SandboxFollowCameraMake();
    return *(HarborFollowCamera *)&camera;
}

void HarborFollowCameraWalk(HarborFollowCamera *camera, float dt) {
    SandboxFollowCameraWalk((SandboxFollowCamera *)camera, dt, SandboxHarborCameraProfile().duration);
}

void HarborFollowCameraFollowCar(HarborFollowCamera *camera, simd_float3 center) {
    SandboxFollowCameraFollowVehicle((SandboxFollowCamera *)camera, center);
}

void HarborFollowCameraEnter(HarborFollowCamera *camera, simd_float3 player, simd_float3 car,
                             bool seated, float *yaw, bool hasHeading, float heading, float dt) {
    SandboxFollowCameraEnter((SandboxFollowCamera *)camera, player, car, seated, yaw, hasHeading, heading, dt,
                             SandboxHarborCameraProfile().duration);
}

HarborCameraFrame HarborFollowCameraFrame(HarborFollowCamera camera, simd_float3 player,
                                           simd_float3 forward, float pitch) {
    SandboxCameraFrame frame = SandboxFollowCameraFrame(*(SandboxFollowCamera *)&camera, player, forward, pitch,
                                                        SandboxHarborCameraProfile());
    return *(HarborCameraFrame *)&frame;
}


float HarborCameraRecoverScale(float current, float allowed, float dt) {
    allowed = HClamp(allowed,0,1);
    current = HClamp(current,0,1);
    if (allowed <= current) return allowed;
    // The safe limit is an upper bound every frame. Exponential recovery
    // remains equivalent at different display rates, unlike a fixed lerp.
    return allowed+(current-allowed)*expf(-8*fmaxf(0,dt));
}
