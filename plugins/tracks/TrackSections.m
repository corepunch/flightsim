#import "Tracks.h"
#import "../procedural/Procedural.h"

const float TrackSectionsBendCurvature = .0035f;
const float TrackMeshBuilderBarrierOffset = .55f, TrackMeshBuilderKeelDepth = 2.6f,
            TrackMeshBuilderShoulder = 1.7f;
const float TrackRailInnerOffset = .8f, TrackRailOuterOffset = 1.4f, TrackRailHeight = 1.3f;
NSData *TrackSectionsPlan(TrackPath *path) {
    NSInteger n = path.sectionCount, per = TrackPathSectionSamples;
    NSMutableData *curvData = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(float)];
    float *curv = curvData.mutableBytes;
    for (NSInteger s = 0; s < n; s++) {
        float sum = 0;
        for (NSInteger j = 0; j < per; j++) sum += path.samples[s * per + j].curvature;
        curv[s] = sum / (float)per;
    }
    SplitMix64 rng = SplitMix64Make(path.definition.seed + 303);
    DeckPattern accents[] = {DeckPatternChevrons, DeckPatternBarcode, DeckPatternGrate, DeckPatternBands},
                motifs[3][6];
    for (int m = 0; m < 3; m++) {
        motifs[m][0] = DeckPatternPlain;
        motifs[m][1] = DeckPatternChevrons;
        motifs[m][2] = DeckPatternPlain;
        motifs[m][3] = m == 0 ? DeckPatternBoost : accents[SplitMix64Bounded(&rng, 4)];
        motifs[m][4] = DeckPatternPlain;
        motifs[m][5] = accents[SplitMix64Bounded(&rng, 4)];
    }
    NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(TrackSection)];
    TrackSection *sections = out.mutableBytes;
    Enclosure *enclosures = NULL;
    NSInteger ec = 0;
    NSData *enData = path.definition.enclosures ?: EnclosureRandom(path.definition.seed);
    enclosures = (Enclosure *)enData.bytes;
    ec = (NSInteger)(enData.length / sizeof(Enclosure));
    EnclosureKind *kind = calloc((size_t)n, sizeof(*kind));
    BOOL *has = calloc((size_t)n, sizeof(BOOL));
    for (NSInteger e = 0; e < ec; e++) {
        NSInteger first = MAX(2, (NSInteger)floorf(enclosures[e].start * (float)n + .5f));
        NSInteger last = MIN(n - 3, first + MAX(3, (NSInteger)floorf(enclosures[e].length * (float)n + .5f)));
        if (first <= last)
            for (NSInteger i = first; i <= last; i++) {
                has[i] = YES;
                kind[i] = enclosures[e].kind;
            }
    }
    for (NSInteger i = 0; i < n; i++) {
        float here = curv[i], ahead = fmaxf(fabsf(curv[(i + 1) % n]), fabsf(curv[(i + 2) % n]));
        TrackSection s = {.deck = DeckPatternPlain, .wall = WallPatternStrip};
        if (i == 0) {
            s.deck = DeckPatternStart;
        } else if (fabsf(here) < TrackSectionsBendCurvature && ahead >= TrackSectionsBendCurvature) {
            s.deck = DeckPatternBands;
            s.wall = WallPatternHazard;
        } else if (fabsf(here) >= TrackSectionsBendCurvature) {
            s.wall = WallPatternBlocks;
        } else {
            s.deck = motifs[(i / 12) % 3][i % 6];
            s.wall = i % 3 == 1 ? WallPatternLabel : WallPatternStrip;
        }
        s.hasEnclosure = has[i];
        s.enclosure = kind[i];
        s.portalIn = has[i] && !has[(i + n - 1) % n];
        s.portalOut = has[i] && !has[(i + 1) % n];
        sections[i] = s;
    }
    NSData *spans = path.definition.tracksideSpans;
    const TracksideSpan *span = spans.bytes;
    for (NSUInteger j = 0; j < spans.length / sizeof(*span); j++) {
        NSInteger first = MAX(0, lroundf(span[j].start * n));
        NSInteger end = MIN(n, lroundf(span[j].end * n));
        for (NSInteger i = first; i < end; i++) sections[i].trackside = span[j].kind;
    }
    free(kind);
    free(has);
    return out;
}

// MARK: - Race weather

float TrackRainIntensity(uint64_t seed) {
    SplitMix64 rng = SplitMix64Make(seed);
    if (SplitMix64Bounded(&rng, 5) < 3) return 0;
    return SplitMix64Float(&rng, .6f, 1.f);
}

// Cover the chase camera and the next two sections. Anchor the field to
// the circuit, so camera motion and a lap crossing never reseed a band.
unsigned TrackRainBands(TrackPath *path, const TrackSection *sections, float distance, TrackRainBand *bands) {
    NSInteger count = path.sectionCount;
    NSInteger here = (NSInteger)floorf(distance / (path.step * TrackPathSectionSamples));
    unsigned used = 0;
    for (NSInteger i = here - 1; i < here - 1 + MIN(count, TrackRainBandCount); ++i) {
        NSInteger index = (i % count + count) % count;
        if (sections[index].hasEnclosure) continue;
        PathSample a = [path sampleAt:index * TrackPathSectionSamples];
        PathSample b = [path sampleAt:(index + 1) * TrackPathSectionSamples];
        bands[used++] = (TrackRainBand){
            simd_make_float4(a.position, (float)index), simd_make_float4(b.position, 0),
            simd_make_float4(a.right * (a.halfWidth + 2), 0),
            simd_make_float4(b.right * (b.halfWidth + 2), 0)
        };
    }
    return used;
}
