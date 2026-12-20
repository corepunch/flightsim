#pragma once

typedef NS_ENUM(NSInteger, TrackRecordingCamera) {
    TrackCameraChase, TrackCameraLeft, TrackCameraRight, TrackCameraTrackside, TrackCameraDrone
};

static void FollowTrackside(SCNNode *camera, GameScene *game, float side) {
    Car *car = game.cars.firstObject;
    PathSample track = [game.track frameAt:car.s];
    camera.simdPosition = car.worldPosition + track.forward * 7 +
                          track.right * (side * 6) + track.up * 3.4f;
    [camera simdLookAt:car.worldPosition + track.forward * 1.7f + track.up * .65f];
}

static void FollowBroadcast(SCNNode *camera, GameScene *game, TrackRecordingCamera angle, BOOL first) {
    Car *car = game.cars.firstObject;
    PathSample track = [game.track frameAt:car.s];
    if (angle == TrackCameraLeft || angle == TrackCameraRight) {
        FollowTrackside(camera, game, angle == TrackCameraLeft ? -1 : 1);
        return;
    }
    if (angle == TrackCameraTrackside) {
        if (first) {
            PathSample anchor = [game.track frameAt:car.s + fmaxf(24, car.speed * 1.25f)];
            camera.simdPosition = anchor.position + anchor.right * (anchor.halfWidth - .7f) + anchor.up * 5.2f;
        }
        [camera simdLookAt:car.worldPosition + track.forward * 4 + track.up * .5f];
        return;
    }
    simd_float3 position = car.worldPosition - track.forward * 21 - track.right * 14 + track.up * 23;
    if (!first) position = simd_mix(camera.simdPosition, position, (simd_float3){.13f, .13f, .13f});
    camera.simdPosition = position;
    [camera simdLookAt:car.worldPosition + track.forward * 14 + track.right * 1.5f];
}

