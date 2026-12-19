#ifndef LCMath_h
#define LCMath_h

#import <SceneKit/SceneKit.h>
#import <math.h>

static inline float lc_clampf(float v, float a, float b) {
    return v < a ? a : (v > b ? b : v);
}

static inline float lc_dot(SCNVector3 a, SCNVector3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline SCNVector3 lc_sub(SCNVector3 a, SCNVector3 b) {
    return SCNVector3Make(a.x - b.x, a.y - b.y, a.z - b.z);
}

static inline SCNVector3 lc_cross(SCNVector3 a, SCNVector3 b) {
    return SCNVector3Make(a.y * b.z - a.z * b.y,
                          a.z * b.x - a.x * b.z,
                          a.x * b.y - a.y * b.x);
}

static inline float lc_length(SCNVector3 a) {
    return sqrtf(lc_dot(a, a));
}

static inline SCNVector3 lc_norm(SCNVector3 a) {
    float m = lc_length(a);
    if (m < 1e-8f) {
        return SCNVector3Make(0, 1, 0);
    }
    return SCNVector3Make(a.x / m, a.y / m, a.z / m);
}

static inline SCNVector3 lc_v(float x, float y, float z) {
    return SCNVector3Make(x, y, z);
}

#endif
