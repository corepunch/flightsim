#include "../review/LocomotionReview.h"
#include <assert.h>
#include <math.h>
#include <string.h>

static void CheckCourse(const char *course, int duration, float maxHeight) {
    assert(LocomotionReviewDuration(course) == duration);
    LocomotionReviewSample previous = LocomotionReviewAt(course, -1);
    for (int tick=1; tick<=60*duration; ++tick) {
        LocomotionReviewSample sample = LocomotionReviewAt(course, tick/60.);
        simd_float3 travel = sample.position - previous.position;
        assert(sample.action && sample.position.y>=0 && sample.position.y<=maxHeight+.0001f);
        assert(simd_length(sample.position)<25);
        assert(simd_length(travel)*60 < 1.61f);
        assert(cosf(sample.yaw-previous.yaw)>.98f);
        if (simd_length(travel.xz)>.0001f) {
            simd_float2 forward = {sinf(sample.yaw),cosf(sample.yaw)};
            assert(simd_dot(simd_normalize(travel.xz),forward)>.99f);
        }
        previous = sample;
    }
    assert(simd_equal(previous.position, LocomotionReviewAt(course,duration+1).position));
}

static LocomotionSupport Support(const char *course, float x, float z) {
    LocomotionSupport support;
    assert(LocomotionReviewSupport((void *)course,(simd_float3){x,.8f,z},0,0,&support));
    assert(support.point.x==x && support.point.z==z && support.id==0);
    assert(fabsf(simd_length(support.normal)-1)<1e-6f);
    return support;
}

int main(void) {
    CheckCourse("patrol",10,0);
    CheckCourse("extended",20,0);
    CheckCourse("stairs",12,.36f);
    CheckCourse("ramp",12,.36f);
    CheckCourse("platforms",12,.26f);
    assert(!LocomotionReviewDuration("unknown"));
    assert(!strcmp(LocomotionReviewAt("patrol",2).action,"walk"));
    assert(!strcmp(LocomotionReviewAt("patrol",4.6).action,"stop"));
    assert(LocomotionReviewAt("patrol",6.05).yaw==0);
    assert(fabsf(LocomotionReviewAt("patrol",9).position.x-2.73f)<.001f);
    assert(simd_distance(LocomotionReviewAt("extended",14).position,
                         LocomotionReviewAt("extended",17).position)<.001f);
    assert(Support("stairs",-2.151f,0).point.y==0);
    assert(Support("stairs",-2.149f,0).point.y==.12f);
    assert(Support("stairs",0,0).point.y==.36f);
    assert(Support("stairs",0,1.21f).point.y==0);
    assert(Support("platforms",.1f,0).point.y==.15f);
    assert(Support("platforms",.4f,0).point.y==.26f);
    const LocomotionSupport uphill = Support("ramp",-1.6f,0), downhill = Support("ramp",1.6f,0);
    assert(fabsf(uphill.point.y-.18f)<1e-6f && fabsf(downhill.point.y-.18f)<1e-6f);
    assert(uphill.normal.x<-.18f && downhill.normal.x>.18f);
    const float h0 = LocomotionReviewRootHeight("stairs",(simd_float2){-2.151f,0});
    const float h1 = LocomotionReviewRootHeight("stairs",(simd_float2){-2.149f,0});
    assert(h0>0 && h1>h0 && h1-h0<.001f);
    assert(LocomotionReviewRootHeight("stairs",(simd_float2){0,1.5f})==0);
    return 0;
}
