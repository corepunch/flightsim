#include "../review/LocomotionReview.h"
#include <assert.h>
#include <math.h>
#include <string.h>

static void CheckCourse(const char *course, int duration) {
    assert(LocomotionReviewDuration(course) == duration);
    LocomotionReviewSample previous = LocomotionReviewAt(course, -1);
    for (int tick=1; tick<=60*duration; ++tick) {
        LocomotionReviewSample sample = LocomotionReviewAt(course, tick/60.);
        simd_float3 travel = sample.position - previous.position;
        assert(sample.action && sample.position.y==0 && simd_length(sample.position)<25);
        assert(simd_length(travel)*60 < 1.61f);
        assert(cosf(sample.yaw-previous.yaw)>.98f);
        if (simd_length(travel)>.0001f) {
            simd_float3 forward = {sinf(sample.yaw),0,cosf(sample.yaw)};
            assert(simd_dot(simd_normalize(travel),forward)>.99f);
        }
        previous = sample;
    }
    assert(simd_equal(previous.position, LocomotionReviewAt(course,duration+1).position));
}

int main(void) {
    CheckCourse("patrol",10);
    CheckCourse("extended",20);
    assert(!LocomotionReviewDuration("unknown"));
    assert(!strcmp(LocomotionReviewAt("patrol",2).action,"walk"));
    assert(!strcmp(LocomotionReviewAt("patrol",4.6).action,"stop"));
    assert(LocomotionReviewAt("patrol",6.05).yaw==0);
    assert(fabsf(LocomotionReviewAt("patrol",9).position.x-2.73f)<.001f);
    assert(simd_distance(LocomotionReviewAt("extended",14).position,
                         LocomotionReviewAt("extended",17).position)<.001f);
    return 0;
}
