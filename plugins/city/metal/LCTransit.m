#import "../native/CityNative.h"

static simd_float2 TrackSample(const simd_float2 *points,const float *stations,NSUInteger count,float station) {
    NSUInteger a = 0,b = count-1;
    while (b-a>1) {
        NSUInteger m = (a+b)/2;
        if (stations[m]<=station) a=m;
        else b=m;
    }
    float t = (station-stations[a])/(stations[b]-stations[a]);
    return points[a]+(points[b]-points[a])*t;
}

@implementation LCRailTrack {
    NSData *_heads[2];
    NSUInteger _count;
}

- (instancetype)initWithPoints:(NSArray *)points halfGauge:(float)halfGauge {
    if (!(self = [super init])) return nil;
    _count = points.count;
    NSMutableData *pointData = [NSMutableData dataWithLength:_count*sizeof(simd_float2)];
    NSMutableData *stationData = [NSMutableData dataWithLength:_count*sizeof(float)];
    simd_float2 *p = pointData.mutableBytes;
    float *stations = stationData.mutableBytes;
    for (NSUInteger i=0;i<_count;++i) {
        p[i] = LCJSONRenderPoint(points[i]);
        if (i) stations[i] = stations[i-1]+simd_distance(p[i-1],p[i]);
    }
    _pointsData = pointData;
    _stationData = stationData;
    _length = stations[_count-1];
    for (int side=0;side<2;++side) {
        NSMutableData *heads = [NSMutableData dataWithLength:pointData.length];
        simd_float2 *out = heads.mutableBytes;
        float offset = side ? halfGauge : -halfGauge;
        for (NSUInteger i=0;i<_count;++i) {
            float d = stations[i];
            simd_float2 u = simd_normalize(TrackSample(p,stations,_count,d+.4f)-TrackSample(p,stations,_count,d-.4f));
            out[i] = p[i]+(simd_float2){-u.y,u.x}*offset;
        }
        _heads[side] = heads;
    }
    return self;
}

- (simd_float2)point:(float)station {
    return TrackSample(_pointsData.bytes,_stationData.bytes,_count,station);
}
- (simd_float2)head:(float)station side:(int)side {
    return TrackSample(_heads[side].bytes,_stationData.bytes,_count,station);
}
- (RailTruckPose)truck:(float)station axleSpacing:(float)spacing {
    float a = station-spacing/2,b = station+spacing/2;
    simd_float2 first = ([self head:a side:0]+[self head:a side:1])/2;
    simd_float2 last = ([self head:b side:0]+[self head:b side:1])/2;
    return (RailTruckPose){(first+last)/2,simd_normalize(last-first)};
}
@end

enum { CarsPerTrain = 4 };

LCRailSchedule LCRailScheduleForTrack(NSDictionary *track) {
    float speed = [track[@"speed"] floatValue];
    return (LCRailSchedule){speed,[track[@"phase"] floatValue],speed*[track[@"headway"] floatValue]};
}

NSUInteger LCRailCarCount(LCRailTrack *path,LCRailSchedule schedule) {
    return ((NSUInteger)ceilf(path.length/schedule.spacing)+1)*CarsPerTrain;
}

float LCRailLeadingStation(LCRailSchedule schedule,float time) {
    float phase = schedule.phase+time*schedule.speed;
    return phase-schedule.spacing*floorf(phase/schedule.spacing);
}

BOOL LCRailPose(LCRailTrack *path,LCRailCoachMotion shape,LCRailSchedule schedule,float leading,NSUInteger car,LCRailCarPose *pose) {
    float d = leading+(car/CarsPerTrain)*schedule.spacing-(car%CarsPerTrain)*shape.pitch;
    if (d<-shape.pitch/2 || d>path.length+shape.pitch/2) return NO;
    pose->trucks[0] = [path truck:d-shape.firstBogie axleSpacing:shape.axleSpacing];
    pose->trucks[1] = [path truck:d-shape.lastBogie axleSpacing:shape.axleSpacing];
    simd_float2 first = pose->trucks[0].center,last = pose->trucks[1].center;
    pose->center = (first+last)/2;
    simd_float2 axis = first-last;
    pose->yaw = atan2f(axis.x,-axis.y);
    return YES;
}

BOOL LCGarageVisible(simd_float3 eye,simd_float3 origin) {
    return !(simd_distance_squared(eye,origin)>220*220);
}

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
