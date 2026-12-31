#include "../Locomotion.h"
#include <math.h>

double LocomotionContactWeight(double from, bool planted, double blend) {
    return from + blend * (planted - from);
}

float LocomotionSoleHeight(const float *positions, const uint16_t *soles, size_t count) {
    if (!count) return 0;
    float lowest = INFINITY;
    for (size_t i = 0; i < count; ++i) lowest = fminf(lowest, positions[3 * soles[i] + 1]);
    return lowest;
}

float LocomotionSoleOffset(float soleHeight, double contactWeight, double scale) {
    const float support = soleHeight < 0 ? soleHeight : soleHeight * contactWeight;
    return (float)(-support * scale);
}
