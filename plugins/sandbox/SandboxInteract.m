#import "Sandbox.h"

int SandboxNearestHint(const SandboxHint *hints, int count, simd_float3 point) {
    int best = -1;
    float bestDistance = 0;
    int bestPriority = 0;
    for (int i = 0; i < count; i++) {
        float distance = simd_distance(point, hints[i].position);
        if (distance >= hints[i].radius) continue;
        if (best < 0 || hints[i].priority > bestPriority ||
            (hints[i].priority == bestPriority && distance < bestDistance)) {
            best = hints[i].index;
            bestDistance = distance;
            bestPriority = hints[i].priority;
        }
    }
    return best;
}
