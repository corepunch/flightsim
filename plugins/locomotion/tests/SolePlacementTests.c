#include "../Locomotion.h"
#include <assert.h>
#include <math.h>

int main(void) {
    const float positions[] = {0, -1, 0, 0, .05f, 0, 0, .02f, 0};
    const uint16_t soles[] = {1, 2};
    // The lowest vertex is not a sole, so it cannot become a ground anchor.
    assert(LocomotionSoleHeight(positions, soles, 2) == .02f);
    assert(LocomotionSoleHeight(positions, NULL, 0) == 0);

    assert(fabsf(LocomotionSoleOffset(.02f, 1, .8) + .016f) < 1e-7f);
    assert(fabsf(LocomotionSoleOffset(.02f, .5, .8) + .008f) < 1e-7f);
    assert(LocomotionSoleOffset(.02f, 0, .8) == 0);
    // A sole below the plane is always lifted, even in flight.
    assert(fabsf(LocomotionSoleOffset(-.02f, 0, 1) - .02f) < 1e-7f);

    assert(LocomotionContactWeight(1, false, .25) == .75 && LocomotionContactWeight(0, true, 1) == 1);
    return 0;
}
