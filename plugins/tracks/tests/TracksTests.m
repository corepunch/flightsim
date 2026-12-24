#import "../Tracks.h"
#import <assert.h>

// Reference values from the original circuit generator at race sampling density.
static void CheckCircuit(uint64_t seed, float width, float banking, NSInteger steps,
                         float length, simd_float3 position) {
    TrackDefinition *definition = [[TrackDefinition alloc] initWithName:@"Fixture"
                                                                   seed:seed
                                                                  curve:[TrackCurve circuitSeed:seed]
                                                                  theme:TrackThemeNeonNight()
                                                              halfWidth:width
                                                         widthVariation:2
                                                                banking:banking
                                                             enclosures:nil];
    TrackPath *path = [[TrackPath alloc] initWithDefinition:definition spacing:2];
    assert(path.stepCount == steps);
    assert(fabsf(path.totalLength - length) < .02f);
    assert(simd_distance([path frameAt:123.5f].position, position) < .01f);
    NSData *sections = TrackSectionsPlan(path);
    assert(sections.length == (NSUInteger)path.sectionCount * sizeof(TrackSection));
    const TrackSection *plan = sections.bytes;
    assert(plan[3].deck == DeckPatternBoost && plan[3].wall == WallPatternStrip);
    PathSample start = [path sampleAt:0], wrap = [path sampleAt:path.stepCount];
    assert(simd_equal(start.position, wrap.position));
    assert(simd_distance([path frameAt:path.totalLength].position, start.position) < .01f);
}

int main(void) {
    @autoreleasepool {
        CheckCircuit(11, 10, 1, 2272, 4550.676758f, simd_make_float3(450.028656, 10.623793, -165.612473));
        CheckCircuit(211, 9, .8f, 1904, 3808.290283f, simd_make_float3(303.584503, -26.369459, 161.987091));
        CheckCircuit(789, 10, 1, 2160, 4327.304199f, simd_make_float3(-315.352936, 30.165688, 222.781448));
    }
}
