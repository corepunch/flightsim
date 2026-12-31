#import "CityRoutes.h"

BOOL LCTrafficFindConflict(const simd_float2 *a, NSUInteger aCount,
                           const simd_float2 *b, NSUInteger bCount, float distance,
                           float separationWeight, BOOL preferEarlierA, LCTrafficConflict *conflict) {
    return LCTrafficFindConflictAtGrade(a,NULL,aCount,b,NULL,bCount,distance,separationWeight,preferEarlierA,conflict);
}
BOOL LCTrafficFindConflictAtGrade(const simd_float2 *a, const float *ay, NSUInteger aCount,
                                  const simd_float2 *b, const float *by, NSUInteger bCount, float distance,
                                  float separationWeight, BOOL preferEarlierA, LCTrafficConflict *conflict) {
    float best = INFINITY;
    float distanceSquared = distance * distance;
    NSUInteger rank = NSUIntegerMax;
    for (NSUInteger j = 0; j < aCount; ++j) {
        for (NSUInteger k = 0; k < bCount; ++k) {
            float separation = simd_distance_squared(a[j], b[k]);
            if (separation >= distanceSquared || (ay && by && fabsf(ay[j]-by[k])>2.25f)) continue;
            float score = j + k + separation * separationWeight;
            NSUInteger tie = preferEarlierA ? j : k;
            if (score < best || (score == best && tie < rank)) {
                best = score;
                rank = tie;
                *conflict = (LCTrafficConflict){j, k};
            }
        }
    }
    return isfinite(best);
}

static NSValue *TrafficCell(int x, int z) { return HBox((simd_float2){x,z}); }
@implementation LCTrafficRules {
    NSDictionary<NSValue *, NSData *> *_grid;
    NSArray<NSString *> *_names;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
    if (!(self = [super init])) return nil;
    LCCityReader r = LCCityRead(data);
    uint32_t magic=LCCityWord(&r);BOOL graded=magic==0x33465254;
    if (!graded && magic!=0x32465254) { LCCityCorrupt(error); return nil; }
    uint32_t count = LCCityWord(&r), namesCount = LCCityWord(&r);
    if (r.failed || !count || !namesCount || namesCount>65536 || count>(r.length-r.offset)/(graded?30:26)) {
        LCCityCorrupt(error);
        return nil;
    }
    NSMutableDictionary<NSValue *, NSMutableData *> *grid = [NSMutableDictionary dictionary];
    for (uint32_t i = 0; i < count; ++i) {
        LCTrafficSample sample;
        sample.center = LCCityPoint(&r);
        sample.tangent = LCCityPoint(&r);
        sample.halfWidth = LCCityFloat(&r);
        sample.direction = (int8_t)LCCityByte(&r);
        sample.limit = LCCityByte(&r);
        sample.lanes = LCCityByte(&r);
        sample.restricted = LCCityByte(&r)==1;
        sample.nameIndex = LCCityShort(&r);
        sample.level=graded ? LCCityFloat(&r) : NAN;
        if ((graded&&(!isfinite(sample.level)||fabsf(sample.level)>1000)) || sample.nameIndex>=namesCount || !(simd_length(sample.center)<10000) ||
            !(fabsf(simd_length(sample.tangent)-1)<0.01f) || !(sample.halfWidth>=0.5f && sample.halfWidth<=10) ||
            sample.direction < -1 || sample.direction > 1 || sample.lanes < 1 || sample.lanes > 6) {
            LCCityCorrupt(error);
            return nil;
        }
        NSValue *key = TrafficCell((int)floorf(sample.center.x/24),(int)floorf(sample.center.y/24));
        NSMutableData *rules = grid[key];
        if (!rules) grid[key] = rules = [NSMutableData data];
        [rules appendBytes:&sample length:sizeof(sample)];
    }
    NSMutableArray *names = [NSMutableArray arrayWithCapacity:namesCount];
    for (uint32_t i = 0; i < namesCount; ++i) {
        uint16_t size = LCCityShort(&r);
        const void *bytes = LCCityTake(&r,size);
        NSString *name = bytes ? [[NSString alloc] initWithBytes:bytes length:size encoding:NSUTF8StringEncoding] : nil;
        if (!name) { LCCityCorrupt(error); return nil; }
        [names addObject:name];
    }
    if (r.failed || r.offset!=r.length) { LCCityCorrupt(error); return nil; }
    _grid = grid;
    _names = names;
    return self;
}
- (NSString *)nameForSample:(LCTrafficSample)sample { return _names[sample.nameIndex]; }
- (BOOL)roadAt:(simd_float2)point heading:(simd_float2)heading sample:(LCTrafficSample *)sample {
    return [self roadAt:point heading:heading level:NAN sample:sample];
}
- (BOOL)roadAt:(simd_float2)point heading:(simd_float2)heading level:(float)level sample:(LCTrafficSample *)sample {
    int col = (int)floorf(point.x/24), row = (int)floorf(point.y/24);
    float best = INFINITY;
    for (int x = col-1; x <= col+1; ++x) {
        for (int z = row-1; z <= row+1; ++z) {
            NSData *rules = _grid[TrafficCell(x,z)];
            const LCTrafficSample *rows = rules.bytes;
            for (NSUInteger i = 0; i < rules.length/sizeof(*rows); ++i) {
                LCTrafficSample candidate = rows[i];
                simd_float2 delta = point-candidate.center, tangent = candidate.tangent;
                float along = fabsf(simd_dot(delta,tangent)), side = fabsf(simd_dot(delta,(simd_float2){-tangent.y,tangent.x}));
                float vertical=isfinite(level)&&isfinite(candidate.level) ? fabsf(level-candidate.level) : 0;
                if (along>6 || side>candidate.halfWidth || vertical>2.25f) continue;
                float score = side+0.15f*along+3*(1-fabsf(simd_dot(heading,tangent)))+2*vertical;
                if (score<best) { best = score; *sample = candidate; }
            }
        }
    }
    return isfinite(best);
}
@end
