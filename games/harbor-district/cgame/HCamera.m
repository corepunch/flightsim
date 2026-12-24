#import "Harbor.h"
#import <math.h>

static const float kHarborCameraDuration = 0.45f;

static float HarborCameraDrive(HarborFollowCamera camera) {
    float t = camera.blend;
    return t*t*(3.0f-2.0f*t);
}

static float HarborCameraShortAngle(float angle) {
    return atan2f(sinf(angle), cosf(angle));
}

HarborFollowCamera HarborFollowCameraMake(void) {
    return (HarborFollowCamera){ .carCenter = {0,0,0} };
}

void HarborFollowCameraWalk(HarborFollowCamera *camera, float dt) {
    camera->hasApproach = false;
    camera->hasApproachYaw = false;
    camera->blend = fmaxf(0.0f, camera->blend-dt/kHarborCameraDuration);
}

void HarborFollowCameraFollowCar(HarborFollowCamera *camera, simd_float3 center) {
    camera->carCenter = center;
    camera->hasApproach = false;
    camera->hasApproachYaw = false;
    camera->blend = 1.0f;
}

void HarborFollowCameraEnter(HarborFollowCamera *camera, simd_float3 player, simd_float3 car,
                             bool seated, float *yaw, bool hasHeading, float heading, float dt) {
    camera->carCenter = car;
    if (camera->blend >= 1.0f) return;
    if (!camera->hasApproach) {
        camera->approachPosition = player;
        camera->hasApproach = true;
        camera->hasApproachYaw = false;
    }
    if (!seated) return;
    if (camera->blend == 0.0f) {
        camera->approachYaw = *yaw;
        camera->hasApproachYaw = true;
    }
    if (!hasHeading) camera->hasApproachYaw = false;
    camera->blend = fminf(1.0f, camera->blend+dt/kHarborCameraDuration);
    if (camera->hasApproachYaw && hasHeading) {
        *yaw = HarborCameraShortAngle(camera->approachYaw +
            HarborCameraShortAngle(heading-camera->approachYaw)*HarborCameraDrive(*camera));
    }
}

HarborCameraFrame HarborFollowCameraFrame(HarborFollowCamera camera, simd_float3 player,
                                           simd_float3 forward, float pitch) {
    float drive = HarborCameraDrive(camera);
    simd_float3 origin = camera.hasApproach ? camera.approachPosition : player;
    simd_float3 center = simd_mix(origin, camera.carCenter, (simd_float3){drive,drive,drive});
    simd_float3 focus = center + (simd_float3){0,1.44f-0.39f*drive,0};
    float distance = 5.2f+3.5f*drive;
    simd_float3 boom = -forward*(distance*cosf(pitch)) +
        (simd_float3){0,2.05f+1.6f*drive-distance*sinf(pitch),0};
    return (HarborCameraFrame){ .focus=focus, .boom=boom,
        .target=focus+forward*(2.3f+3.1f*drive), .fieldOfView=56.0f+4.0f*drive };
}


float HarborCameraRecoverScale(float current, float allowed, float dt) {
    allowed = HClamp(allowed,0,1);
    current = HClamp(current,0,1);
    if (allowed <= current) return allowed;
    // The safe limit is an upper bound every frame. Exponential recovery
    // remains equivalent at different display rates, unlike a fixed lerp.
    return allowed+(current-allowed)*expf(-8*fmaxf(0,dt));
}
