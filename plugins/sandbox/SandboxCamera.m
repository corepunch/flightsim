#import "Sandbox.h"
#include <math.h>

static float SandboxCameraDrive(SandboxFollowCamera camera) {
    float t = camera.blend;
    return t * t * (3.0f - 2.0f * t);
}

static float SandboxCameraShortAngle(float angle) {
    return atan2f(sinf(angle), cosf(angle));
}

SandboxCameraProfile SandboxHarborCameraProfile(void) {
    return (SandboxCameraProfile){
        .duration = 0.45f,
        .walkFocusHeight = 1.44f,
        .vehicleFocusDrop = 0.39f,
        .walkDistance = 5.2f,
        .vehicleDistanceAdd = 3.5f,
        .walkBoomHeight = 2.05f,
        .vehicleBoomAdd = 1.6f,
        .walkLookAhead = 2.3f,
        .vehicleLookAheadAdd = 3.1f,
        .walkFieldOfView = 56.0f,
        .vehicleFieldOfViewAdd = 4.0f,
    };
}

SandboxFollowCamera SandboxFollowCameraMake(void) {
    return (SandboxFollowCamera){ .vehicleCenter = {0, 0, 0} };
}

void SandboxFollowCameraWalk(SandboxFollowCamera *camera, float dt, float duration) {
    camera->hasApproach = false;
    camera->hasApproachYaw = false;
    camera->blend = fmaxf(0.0f, camera->blend - dt / duration);
}

void SandboxFollowCameraFollowVehicle(SandboxFollowCamera *camera, simd_float3 center) {
    camera->vehicleCenter = center;
    camera->hasApproach = false;
    camera->hasApproachYaw = false;
    camera->blend = 1.0f;
}

void SandboxFollowCameraEnter(SandboxFollowCamera *camera, simd_float3 player, simd_float3 vehicle,
                              bool seated, float *yaw, bool hasHeading, float heading, float dt, float duration) {
    camera->vehicleCenter = vehicle;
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
    camera->blend = fminf(1.0f, camera->blend + dt / duration);
    if (camera->hasApproachYaw && hasHeading) {
        *yaw = SandboxCameraShortAngle(camera->approachYaw +
            SandboxCameraShortAngle(heading - camera->approachYaw) * SandboxCameraDrive(*camera));
    }
}

SandboxCameraFrame SandboxFollowCameraFrame(SandboxFollowCamera camera, simd_float3 player,
                                            simd_float3 forward, float pitch, SandboxCameraProfile profile) {
    float drive = SandboxCameraDrive(camera);
    simd_float3 origin = camera.hasApproach ? camera.approachPosition : player;
    simd_float3 center = simd_mix(origin, camera.vehicleCenter, (simd_float3){drive, drive, drive});
    simd_float3 focus = center + (simd_float3){0, profile.walkFocusHeight - profile.vehicleFocusDrop * drive, 0};
    float distance = profile.walkDistance + profile.vehicleDistanceAdd * drive;
    simd_float3 boom = -forward * (distance * cosf(pitch)) +
        (simd_float3){0, profile.walkBoomHeight + profile.vehicleBoomAdd * drive - distance * sinf(pitch), 0};
    return (SandboxCameraFrame){
        .focus = focus,
        .boom = boom,
        .target = focus + forward * (profile.walkLookAhead + profile.vehicleLookAheadAdd * drive),
        .fieldOfView = profile.walkFieldOfView + profile.vehicleFieldOfViewAdd * drive,
    };
}
