#include "LocomotionReview.h"
#include <math.h>
#include <string.h>

static LocomotionReviewSample Sample(float x, float z, float yaw, const char *action) {
    return (LocomotionReviewSample){.position = {x, 0, z}, .yaw = yaw, .action = action};
}

static const LocomotionReviewSurface Stairs[] = {
    {-2.15f,-1.55f,.12f,.12f}, {-1.55f,-.95f,.24f,.24f},
    {-.95f,.95f,.36f,.36f}, {.95f,1.55f,.24f,.24f}, {1.55f,2.15f,.12f,.12f},
};
static const LocomotionReviewSurface Ramp[] = {
    {-2.55f,-.65f,0,.36f}, {-.65f,.65f,.36f,.36f}, {.65f,2.55f,.36f,0},
};
static const LocomotionReviewSurface Platforms[] = {
    {-2.45f,-1.3f,.12f,.12f}, {-1.3f,-.3f,.22f,.22f}, {-.3f,.3f,.15f,.15f},
    {.3f,1.35f,.26f,.26f}, {1.35f,2.35f,.13f,.13f},
};

const LocomotionReviewSurface *LocomotionReviewSurfaces(const char *course, unsigned *count) {
    if (course && !strcmp(course,"stairs")) {
        *count = sizeof Stairs / sizeof *Stairs;
        return Stairs;
    }
    if (course && !strcmp(course,"ramp")) {
        *count = sizeof Ramp / sizeof *Ramp;
        return Ramp;
    }
    if (course && !strcmp(course,"platforms")) {
        *count = sizeof Platforms / sizeof *Platforms;
        return Platforms;
    }
    *count = 0;
    return NULL;
}

bool LocomotionReviewSupport(void *context, simd_float3 candidate, float yaw,
                             uint64_t supportID, LocomotionSupport *support) {
    (void)yaw;
    *support = (LocomotionSupport){.point = {candidate.x,0,candidate.z}, .normal = {0,1,0}, .id = supportID};
    if (fabsf(candidate.z) > LOCOMOTION_REVIEW_HALF_WIDTH) return true;
    unsigned count;
    const LocomotionReviewSurface *surfaces = LocomotionReviewSurfaces(context,&count);
    for (unsigned i=0; i<count; ++i) {
        const LocomotionReviewSurface surface = surfaces[i];
        if (candidate.x < surface.startX || candidate.x >= surface.endX) continue;
        const float slope = (surface.endY-surface.startY)/(surface.endX-surface.startX);
        support->point.y = surface.startY + slope*(candidate.x-surface.startX);
        support->normal = simd_normalize((simd_float3){-slope,1,0});
        break;
    }
    return true;
}

double LocomotionReviewDuration(const char *course) {
    if (course && !strcmp(course,"patrol")) return 10;
    if (course && !strcmp(course,"extended")) return 20;
    unsigned count;
    return LocomotionReviewSurfaces(course,&count) ? 12 : 0;
}

float LocomotionReviewRootHeight(const char *course, simd_float2 xz) {
    // Average the profile over a half-metre interval for continuous root motion.
    // Integrate each linear segment exactly. Foot queries use the sharp profile.
    const float radius = .25f;
    const float x = xz.x;
    const float lateral = fminf(1, fmaxf(0,(LOCOMOTION_REVIEW_HALF_WIDTH+radius-fabsf(xz.y))/(2*radius)));
    if (!lateral) return 0;
    float result = 0;
    unsigned count;
    const LocomotionReviewSurface *surfaces = LocomotionReviewSurfaces(course,&count);
    for (unsigned i=0; i<count; ++i) {
        const LocomotionReviewSurface surface = surfaces[i];
        const float left = fmaxf(x-radius,surface.startX), right = fminf(x+radius,surface.endX);
        if (right <= left) continue;
        const float slope = (surface.endY-surface.startY)/(surface.endX-surface.startX);
        const float height = surface.startY + slope*((left+right)*.5f-surface.startX);
        result += height*(right-left)/(2*radius);
    }
    return result*lateral;
}

static LocomotionReviewSample Terrain(const char *course, double seconds) {
    const float x = -4 + fmin(8,fmax(0,(seconds-1.5)*.9));
    LocomotionReviewSample sample = Sample(x,0,M_PI_2,seconds < 1.5 ? "idle" : x < 4 ? "walk" : "stop");
    sample.position.y = LocomotionReviewRootHeight(course,sample.position.xz);
    return sample;
}

static LocomotionReviewSample Extended(double t) {
    const float east = M_PI_2;
    if (t < 2) return Sample(-1.75f,0,east,"idle");
    if (t < 5) return Sample(-1.75f + (t-2)*.8,0,east,"walk-slow");
    if (t < 6) return Sample(.65 + (t-5)*1.6,0,east,"walk-fast");
    if (t < 7) return Sample(2.25f,0,east*(1 - .5*(t-6)),"turn-45");
    if (t < 8) return Sample(2.25f,0,east*(.5 + .5*(t-7)),"turn-45");
    if (t < 9) return Sample(2.25f,0,east*(1 - 2*(t-8)),"turn-180");
    if (t < 11) return Sample(2.25 - (t-9)*.9,0,-east,"reverse");
    if (t < 12) return Sample(.45*(12-t)*(12-t),0,-east,"brake");
    if (t < 13) return Sample(0,0,east*(t-13),"turn-90");
    if (t < 14) return Sample(0,0,east*.5*(t-13),"turn-45");
    // Follow the tangent of one complete figure eight in six seconds.
    double a = (t-14)*M_PI/3;
    return Sample(.9*sin(a),.45*sin(2*a),atan2(cos(a),cos(2*a)),"figure-eight");
}

LocomotionReviewSample LocomotionReviewAt(const char *course, double seconds) {
    double duration = LocomotionReviewDuration(course);
    if (!duration) return (LocomotionReviewSample){0};
    double t = fmax(0,fmin(seconds,duration));
    if (!strcmp(course,"extended")) return Extended(t);
    if (strcmp(course,"patrol")) return Terrain(course,t);
    // Two straight segments at 1.4 m/s, separated by a stationary turn and return.
    const float east = M_PI_2;
    if (t < 2) return Sample(-2.73f,0,east,"idle");
    if (t < 4.6) return Sample(-2.73 + (t-2)*1.4,0,east,"walk");
    if (t < 5.9) return Sample(.91f,0,east,"stop");
    if (t < 6.05) return Sample(.91f,0,east*(6.05-t)/.15,"turn");
    if (t < 7) return Sample(.91f,0,0,"hold");
    if (t < 7.15) return Sample(.91f,0,east*(t-7)/.15,"turn");
    if (t < 7.6) return Sample(.91f,0,east,"hold");
    if (t < 8.9) return Sample(.91 + (t-7.6)*1.4,0,east,"walk");
    return Sample(2.73f,0,east,"stop");
}
