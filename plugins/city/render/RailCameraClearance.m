#import "CityRender.h"

static NSNumber *RailCellKey(int x,int z) {
    return @((int64_t)z*INT64_C(0x100000000)+(uint32_t)x);
}

static simd_float2 RailCoverExtent(LCRailCover cover) {
    simd_float2 across = {cover.along.y,-cover.along.x};
    return simd_abs(cover.along)*cover.half.y+simd_abs(across)*cover.half.x;
}

@implementation LCRailClearance {
    NSDictionary<NSNumber *,NSData *> *_cells;
}

- (instancetype)initWithCovers:(NSData *)covers {
    if (!(self = [super init])) return nil;
    NSMutableDictionary<NSNumber *,NSMutableData *> *bins = [NSMutableDictionary dictionary];
    const LCRailCover *cover = covers.bytes;
    for (NSUInteger i=0;i<covers.length/sizeof(*cover);++i,++cover) {
        simd_float2 extent = RailCoverExtent(*cover)+3.38f;
        simd_float2 low = LCFloor2((cover->center-extent)/24);
        simd_float2 high = LCFloor2((cover->center+extent)/24);
        for (int x=low.x;x<=high.x;++x) {
            for (int z=low.y;z<=high.y;++z) {
                NSNumber *key = RailCellKey(x,z);
                NSMutableData *bin = bins[key];
                if (!bin) bins[key] = bin = [NSMutableData data];
                [bin appendBytes:cover length:sizeof(*cover)];
            }
        }
    }
    _cells = bins;
    return self;
}

- (simd_float3)fit:(simd_float3)focus boom:(simd_float3)boom {
    if (boom.y<=0) return boom;
    int steps = MAX(1,(int)ceilf(simd_length(boom.xz)*2.5f));
    float rise = boom.y;
    simd_float2 last = {INFINITY,INFINITY};
    NSData *bin;
    for (int i=1;i<=steps;++i) {
        float t = (float)i/steps;
        simd_float2 p = focus.xz+boom.xz*t;
        simd_float2 cell = LCFloor2(p/24);
        if (!simd_equal(cell,last)) {
            bin = _cells[RailCellKey(cell.x,cell.y)];
            last = cell;
        }
        const LCRailCover *cover = bin.bytes;
        for (NSUInteger j=0;j<bin.length/sizeof(*cover);++j,++cover) {
            if (cover->underside<=focus.y) continue;
            float limit = fmaxf(0,(cover->underside-.38f-focus.y)/t);
            if (limit>=rise) continue;
            simd_float2 d = p-cover->center;
            simd_float2 local = {simd_dot(d,(simd_float2){cover->along.y,-cover->along.x}),
                                 simd_dot(d,cover->along)};
            float outside = simd_length(simd_max((simd_float2){0},simd_abs(local)-cover->half));
            float edge = simd_clamp((outside-.38f)/3,0.f,1.f);
            rise = fminf(rise,limit+(boom.y-limit)*edge*edge*(3-2*edge));
        }
    }
    boom.y = rise;
    return boom;
}
@end
