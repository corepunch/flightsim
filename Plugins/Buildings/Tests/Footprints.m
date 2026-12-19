#import "../src/LCFootprint.h"
#include <assert.h>

/// Exercise the same pitched footprint on level ground and across a slope.
static void CheckLot(float slope, int front) {
    simd_float2 points[] = {{0,0},{0,6},{8,6},{8,0},{0,3},{8,3}};
    LCWall edges[] = {{0,1,4},{1,2,2},{2,3,5},{3,0,0}};
    uint32_t indices[] = {0,4,5,0,5,3,4,1,2,4,2,5};
    LCFootprint plan = {
        .points = [NSData dataWithBytes:points length:sizeof(points)],
        .walls = [NSData dataWithBytes:edges length:sizeof(edges)],
        .roofTriangles = [NSData dataWithBytes:indices length:sizeof(indices)],
        .outlineCount = 4, .front = front, .height = 6, .rise = 2,
        .halfSpan = 3, .ridgeNormal = {0,1}, .ridgeCenter = {4,3}
    };
    LCSurface roof = {0}, walls[LCFinishCount] = {0};
    LCBuildFootprint(plan,100, ^float(simd_float2 p) { return p.x*slope; }, &roof,walls);
    assert(roof.indices.length == sizeof(indices));
    const LCSurfaceVertex *v = roof.vertices.bytes;
    assert(v[1].position.y == 8 && v[0].normal.y > 0);
    for (int i=0; i<LCFinishCount; ++i) {
        assert(walls[i].indices.length && walls[i].indices.length % (3*sizeof(uint32_t)) == 0);
        const LCSurfaceVertex *face = walls[i].vertices.bytes;
        for (size_t j=0; j<walls[i].vertices.length/sizeof(*face); ++j) {
            assert(fabsf(simd_length(face[j].normal)-1) < 0.0001f);
            if (i == LCEntrance) {
                float y = face[j].position.y - (front == 2 ? 8*slope : 0);
                assert(y >= 0 && y <= 2.801f);
            }
        }
    }
}

int main(void) {
    @autoreleasepool {
        CheckLot(0,0);
        CheckLot(0.25f,2);
        puts("PASS: flat and sloped building lots, roof ridges and entrance heights.");
    }
}
