#pragma once

#import <SceneKit/SceneKit.h>
#import <stdbool.h>
#import <string.h>

// The renderer owns the local transform of its mounted root. A stamp records
// the last submitted input, not a sampled presentation-node transform. It is
// reset with the mount, or explicitly invalidated if another owner changes
// the local transform. Inherited parent motion still updates SceneKit normally.
// Compare exact component bits (not a distance/angle threshold), ignoring only
// float3 padding. Different submitted values always reach the scene graph.
typedef struct {
    simd_float3 position;
    simd_quatf orientation;
    float uniformScale;
    unsigned char valid;
} RenderPoseStamp;

static inline void RenderPoseInvalidate(RenderPoseStamp *stamp) {
    stamp->valid = 0;
}

static inline bool RenderSubmitPosition(SCNNode *node, RenderPoseStamp *stamp, simd_float3 position) {
    if (!node) return false;
    if ((stamp->valid & 1) && !memcmp(&stamp->position, &position, 3*sizeof(float))) return false;
    stamp->position = position;
    stamp->valid |= 1;
    node.simdPosition = position;
    return true;
}

static inline bool RenderSubmitOrientation(SCNNode *node, RenderPoseStamp *stamp, simd_quatf orientation) {
    if (!node) return false;
    if ((stamp->valid & 2) && !memcmp(&stamp->orientation.vector, &orientation.vector, 4*sizeof(float))) return false;
    stamp->orientation = orientation;
    stamp->valid |= 2;
    node.simdOrientation = orientation;
    return true;
}

static inline bool RenderSubmitUniformScale(SCNNode *node, RenderPoseStamp *stamp, float scale) {
    if (!node) return false;
    if ((stamp->valid & 4) && !memcmp(&stamp->uniformScale, &scale, sizeof(float))) return false;
    stamp->uniformScale = scale;
    stamp->valid |= 4;
    node.simdScale = simd_make_float3(scale, scale, scale);
    return true;
}

// Some mounts have many fixed articulated children and a distinct live
// transform provider. Once the authoritative rest pose has been submitted,
// its children need no repeated writes. A changed rest input invalidates the
// stamp; every live provider submission is kept, including the first frame
// after entering it and the exact rest restoration when it disappears.
typedef struct { bool restSubmitted; } RenderArticulationStamp;

static inline void RenderArticulationInvalidate(RenderArticulationStamp *stamp) {
    stamp->restSubmitted = false;
}

static inline bool RenderArticulationNeedsSubmission(RenderArticulationStamp *stamp, bool driven) {
    if (!driven && stamp->restSubmitted) return false;
    stamp->restSubmitted = !driven;
    return true;
}


// Exact renderer-owned uniform blocks. The caller supplies compact, fully
// initialized bytes (no struct padding) and an equally sized last-submitted
// buffer. A material binding/provider change invalidates its independent
// stamp. Sampling/lighting policy stays in the caller, including every
// dynamic query; only identical shader-value submissions are suppressed.
static inline bool RenderUniformBlockNeedsSubmission(void *previous, bool *valid,
                                                     const void *next, size_t byteCount) {
    if (*valid && !memcmp(previous, next, byteCount)) return false;
    memcpy(previous, next, byteCount);
    *valid = true;
    return true;
}
