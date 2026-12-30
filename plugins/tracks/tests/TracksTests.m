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
    TrackRainBand bands[TrackRainBandCount];
    TrackSection *weather = calloc(path.sectionCount, sizeof(*weather));
    assert(TrackRainBands(path, weather, 0, bands) == TrackRainBandCount);
    assert(bands[0].start.w == path.sectionCount - 1 && bands[1].start.w == 0);
    assert(simd_equal(bands[0].end.xyz, bands[1].start.xyz));
    weather[0].hasEnclosure = YES;
    assert(TrackRainBands(path, weather, 0, bands) == TrackRainBandCount - 1);
    assert(bands[1].start.w == 1);
    for (NSInteger i = 0; i < path.sectionCount; ++i) weather[i].hasEnclosure = YES;
    assert(TrackRainBands(path, weather, -1, bands) == 0);
    free(weather);
    PathSample start = [path sampleAt:0], wrap = [path sampleAt:path.stepCount];
    // A render-only surface choice cannot change the path or its race sections.
    TrackTheme compact = definition.theme;
    compact.compactSurfaces = YES;
    definition = [definition copy];
    definition.theme = compact;
    const TracksideSpan spans[] = {{0, .125f, TracksideStreet}, {.5f, .75f, TracksideBridge}};
    definition.tracksideSpans = [NSData dataWithBytes:spans length:sizeof(spans)];
    definition.facadeImages = @[@"a.png", @"b.png", @"base.png"];
    definition.asphaltImage = @"Road/track.png";
    definition.signDirectory = @"Signs";
    TrackPath *alternate = [[TrackPath alloc] initWithDefinition:[definition copy] spacing:2];
    assert(!path.definition.facadeImages && [alternate.definition.facadeImages isEqual:definition.facadeImages]);
    assert(!path.definition.asphaltImage && [alternate.definition.asphaltImage isEqual:@"Road/track.png"]);
    assert(!path.definition.signDirectory && [alternate.definition.signDirectory isEqual:@"Signs"]);
    assert(alternate.definition.theme.compactSurfaces && !path.definition.theme.compactSurfaces);
    assert(alternate.stepCount == path.stepCount && alternate.totalLength == path.totalLength);
    NSData *other = TrackSectionsPlan(alternate);
    const TrackSection *second = other.bytes;
    for (NSInteger i = 0; i < path.sectionCount; i++) {
        assert(plan[i].deck == second[i].deck && plan[i].wall == second[i].wall);
        assert(TrackDeckSurface(plan[i].deck, NO) == plan[i].deck);
        DeckPattern surface = TrackDeckSurface(second[i].deck, YES);
        if (i == 0) assert(surface == DeckPatternStart);
        else if (plan[i].deck == DeckPatternBoost) assert(surface == DeckPatternBoost);
        else assert(surface == DeckPatternPlain);
        assert(plan[i].hasEnclosure == second[i].hasEnclosure);
        assert(plan[i].trackside == TracksideOpen);
        NSInteger n = path.sectionCount;
        TracksideKind expected = i < lroundf(n * .125f) ? TracksideStreet
            : i >= lroundf(n * .5f) && i < lroundf(n * .75f) ? TracksideBridge : TracksideOpen;
        assert(second[i].trackside == expected);
    }
    for (NSInteger i = 0; i < path.stepCount; i++) {
        PathSample a = path.samples[i], b = alternate.samples[i];
        assert(simd_equal(a.position, b.position) && simd_equal(a.right, b.right));
        assert(simd_equal(a.up, b.up) && a.halfWidth == b.halfWidth);
    }
    assert(simd_equal(start.position, wrap.position));
    assert(simd_distance([path frameAt:path.totalLength].position, start.position) < .01f);
}

int main(void) {
    @autoreleasepool {
        unsigned rainy = 0;
        for (uint64_t seed = 0; seed < 100; ++seed) {
            float rain = TrackRainIntensity(seed);
            assert(rain == TrackRainIntensity(seed));
            assert(rain == 0 || (rain >= .6f && rain <= 1));
            rainy += rain > 0;
        }
        assert(rainy > 0 && rainy < 100);
        CheckCircuit(11, 10, 1, 2272, 4550.676758f, simd_make_float3(450.028656, 10.623793, -165.612473));
        CheckCircuit(211, 9, .8f, 1904, 3808.290283f, simd_make_float3(303.584503, -26.369459, 161.987091));
        CheckCircuit(789, 10, 1, 2160, 4327.304199f, simd_make_float3(-315.352936, 30.165688, 222.781448));
    }
}
