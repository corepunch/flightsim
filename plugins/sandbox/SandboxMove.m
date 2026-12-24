#import "Sandbox.h"
#include <math.h>

static const float kSandboxSlideSkin = 0.02f;
// Metres on the already clear downward floor probe (not a wider collision volume).
// Brush closed half-spaces classify points exactly on a support plane as solid.
static const float kGroundSeparation = 0.0005f;

SandboxWalk SandboxWalkWish(float lookYaw, simd_float2 move, float walkSpeed, float runSpeed, float runAt) {
    simd_float3 forward = {sinf(lookYaw), 0, cosf(lookYaw)};
    simd_float3 right = {forward.z, 0, -forward.x};
    simd_float3 wish = forward * move.y + right * move.x;
    float mag = simd_length(wish);
    SandboxWalk walk = {0};
    if (mag <= 0.08f) return walk;
    walk.wish = wish / mag;
    walk.speed = mag > runAt ? runSpeed : walkSpeed;
    walk.yaw = atan2f(walk.wish.x, walk.wish.z);
    walk.moving = true;
    return walk;
}

simd_float3 SandboxClampBounds(simd_float3 point, simd_float3 mins, simd_float3 maxs, float radius) {
    point.x = fminf(maxs.x - radius, fmaxf(mins.x + radius, point.x));
    point.y = fminf(maxs.y - radius, fmaxf(mins.y + radius, point.y));
    point.z = fminf(maxs.z - radius, fmaxf(mins.z + radius, point.z));
    return point;
}

simd_float3 SandboxSlideMove(id<WorldCollisionV1> collision, simd_float3 start, simd_float3 end, SandboxHull hull) {
    if (!collision) return end;
    WorldTrace hit = [collision traceFrom:start to:end mins:hull.mins maxs:hull.maxs purpose:WorldTraceMovement];
    if (!hit.hit) return end;
    simd_float3 stopped = start + (end - start) * fmaxf(0, hit.fraction - kSandboxSlideSkin);
    simd_float3 remain = end - stopped;
    simd_float3 slide = remain - hit.normal * simd_dot(remain, hit.normal);
    WorldTrace second = [collision traceFrom:stopped to:stopped + slide mins:hull.mins maxs:hull.maxs
                                    purpose:WorldTraceMovement];
    simd_float3 moved = second.hit ? stopped + slide * fmaxf(0, second.fraction - kSandboxSlideSkin) : stopped + slide;
    float step = hull.stepHeight > 0 ? hull.stepHeight : 0.38f;
    simd_float3 raised = start + (simd_float3){0, step, 0};
    WorldTrace up = [collision traceFrom:start to:raised mins:hull.mins maxs:hull.maxs purpose:WorldTraceMovement];
    if (!up.hit) {
        simd_float3 stepped = raised + (simd_float3){end.x - start.x, 0, end.z - start.z};
        WorldTrace across = [collision traceFrom:raised to:stepped mins:hull.mins maxs:hull.maxs
                                        purpose:WorldTraceMovement];
        if (!across.hit) {
            WorldTrace down = [collision traceFrom:stepped to:stepped + (simd_float3){0, -step - 0.12f, 0}
                                             mins:hull.mins maxs:hull.maxs purpose:WorldTraceMovement];
            return down.hit ? stepped + (simd_float3){0, -step - 0.12f, 0} * down.fraction : stepped;
        }
    }
    return moved;
}

simd_float3 SandboxStickToFloor(id<WorldCollisionV1> collision, simd_float3 position,
                                SandboxHull hull, float probeUp, float probeDown) {
    if (!collision) return position;
    float up=probeUp;
    simd_float3 end=position-(simd_float3){0,probeDown,0};
    WorldTrace floor=[collision traceFrom:position+(simd_float3){0,up,0} to:end
                                      mins:hull.mins maxs:hull.maxs purpose:WorldTraceMovement];
    // A geometrically clear actor can be standing beneath a low lintel. An
    // obstructed raised probe is no authority to pop the body into that roof.
    if (floor.startSolid && up>0) {
        up=0;
        floor=[collision traceFrom:position to:end mins:hull.mins maxs:hull.maxs purpose:WorldTraceMovement];
    }
    if (!floor.hit || floor.startSolid || !(floor.normal.y>0)) return position;
    float toContact=(up+probeDown)*floor.fraction;
    position.y += up-fmaxf(0.f,toContact-kGroundSeparation);
    return position;
}

simd_float3 SandboxPullCamera(id<WorldCollisionV1> collision, simd_float3 focus, simd_float3 desired, float radius) {
    if (!collision) return desired;
    simd_float3 mins = {-radius, -radius, -radius};
    simd_float3 maxs = {radius, radius, radius};
    WorldTrace hit = [collision traceFrom:focus to:desired mins:mins maxs:maxs purpose:WorldTraceSolid];
    if (hit.startSolid) return focus; // no certified clear segment
    if (!hit.hit) return desired;
    return focus + (desired - focus) * fmaxf(0.f, hit.fraction - 0.08f);
}
