#include "../Locomotion.h"
#include <math.h>

// Mark conduits before descending. A failed branch (including a loop) can
// fall through to the next edge, with each conduit visited at most once.
static uint8_t Route(const LocomotionFlow *flow, uint8_t current, uint32_t signals,
                     uint64_t *visited) {
    const LocomotionFlowNode node = flow->nodes[current];
    if (node.first + node.count > flow->transitionCount) return UINT8_MAX;
    *visited |= UINT64_C(1) << current;
    for (unsigned i = node.first; i < node.first + node.count; ++i) {
        const LocomotionTransition edge = flow->transitions[i];
        if ((signals & edge.required) != edge.required || (signals & edge.blocked) ||
            edge.target >= flow->nodeCount) continue;
        if (!flow->nodes[edge.target].conduit) return edge.target;
        if (*visited & (UINT64_C(1) << edge.target)) continue;
        const uint8_t result = Route(flow, edge.target, signals, visited);
        if (result != UINT8_MAX) return result;
    }
    return UINT8_MAX;
}

uint8_t LocomotionFlowSelect(const LocomotionFlow *flow, uint8_t current, uint32_t signals) {
    if (!flow || !flow->nodes || !flow->transitions ||
        current >= flow->nodeCount || flow->nodeCount > LocomotionFlowMaxNodes) return current;
    uint64_t visited = 0;
    const uint8_t next = Route(flow, current, signals, &visited);
    return next == UINT8_MAX ? current : next;
}

float LocomotionSyncPhase(float phase, const float *source, const float *target, uint8_t count) {
    if (!(phase >= 0 && phase <= 1) || !source || !target || count < 2 ||
        source[0] != 0 || target[0] != 0 || source[count-1] != 1 || target[count-1] != 1) return NAN;
    unsigned right = 1;
    for (unsigned i = 1; i < count; ++i) {
        if (!(source[i] >= source[i-1] && target[i] >= target[i-1])) return NAN;
        if (source[i] <= phase) right = i + 1;
    }
    if (phase == 0 || phase == 1) return phase;
    // At a coincident boundary take the last marker, skipping empty intervals.
    const float t = (phase - source[right-1]) / (source[right] - source[right-1]);
    return target[right-1] + t * (target[right] - target[right-1]);
}

void LocomotionBlendLayer(float *pose, const float *values, const float *mask,
                          uint16_t count, float weight, LocomotionBlendMode mode) {
    if (weight <= 0) return;
    for (unsigned i = 0; i < count; ++i) {
        if (mask[i] == 0) continue;
        const float delta = mode == LocomotionAdditive ? values[i] : values[i] - pose[i];
        pose[i] += delta * (weight * mask[i]);
    }
}
