#include "LocomotionReview.h"
#include <math.h>
#include <string.h>

static LocomotionReviewSample Sample(float x, float z, float yaw, const char *action) {
    return (LocomotionReviewSample){.position = {x, 0, z}, .yaw = yaw, .action = action};
}

double LocomotionReviewDuration(const char *course) {
    if (course && !strcmp(course,"patrol")) return 10;
    if (course && !strcmp(course,"extended")) return 20;
    return 0;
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
