#import "Harbor.h"

@interface HBusStop ()
@property(nonatomic) simd_float2 sign, direction, doorLanePoint;
@property(nonatomic) float metres;
@end

@implementation HBusStop
- (BOOL)reserves:(simd_float3)pose {
    simd_float2 delta = pose.xy - self.sign;
    if (simd_length_squared(delta) >= 17 * 17) return NO;
    simd_float2 curb = HForward(pose.z);
    return fabsf(simd_dot(delta, curb)) < 16 &&
           fabsf(simd_dot(delta, (simd_float2){-curb.y, curb.x})) < 3.5f;
}
@end

static const float HBusDwellDuration = 5;

@implementation HBusRun {
    NSArray<NSNumber *> *_stations;
    float _door;
}

- (instancetype)initWithRoute:(NSArray<NSValue *> *)route signs:(NSArray<NSValue *> *)signs model:(HCarModel *)model error:(NSError **)error {
    if (!(self = [super init])) return nil;
    if (route.count<3 || !signs.count) return nil;
    BOOL closed=simd_distance(HVec(route.firstObject),HVec(route.lastObject))<.015f;
    NSUInteger segments=route.count-(closed?1:0);
    NSMutableArray<NSNumber *> *lengths = [NSMutableArray arrayWithObject:@0];
    for (NSUInteger i = 0; i < segments; ++i) {
        float span = simd_distance(HVec(route[i]), HVec(route[(i + 1) % route.count]));
        if (span <= 0.01f) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
            return nil;
        }
        [lengths addObject:@(lengths.lastObject.floatValue + span)];
    }
    _stations = lengths.copy;
    _door = model.rearOffset - model.hinge.y - 0.5f;
    NSMutableArray<HBusStop *> *stops = [NSMutableArray array];
    for (NSValue *value in signs) {
        simd_float2 sign = HVec(value);
        HBusStop *best = nil;
        float nearest = 6;
        for (NSUInteger i = 0; i < segments; ++i) {
            simd_float2 a = HVec(route[i]), b = HVec(route[(i + 1) % route.count]);
            simd_float2 direction = simd_normalize(b - a);
            float along = HClamp(simd_dot(sign - a, direction), 0, simd_length(b - a));
            simd_float2 delta = sign - (a + direction * along);
            float gap = simd_length(delta);
            if (gap < nearest && simd_dot(delta, (simd_float2){-direction.y, direction.x}) > model.halfSize.x) {
                nearest = gap;
                float station = lengths[i].floatValue + along - _door;
                best = [HBusStop new];
                best.sign = sign;
                best.direction = direction;
                best.doorLanePoint = a + direction * along;
                best.metres = station < 0 ? station + lengths.lastObject.floatValue : station;
            }
        }
        if (!best) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
            return nil;
        }
        [stops addObject:best];
    }
    _stops = [stops sortedArrayUsingComparator:^NSComparisonResult(HBusStop *a, HBusStop *b) {
        return a.metres < b.metres ? NSOrderedAscending : (a.metres > b.metres ? NSOrderedDescending : NSOrderedSame);
    }];
    return self;
}

+ (float)duration { return HBusDwellDuration; }
- (void)startAtIndex:(NSInteger)index {
    NSParameterAssert(index>=0 && index<_stations.count-1);
    float at=_stations[index].floatValue;_next=0;
    for (NSUInteger i=0;i<_stops.count;++i) if (_stops[i].metres>at+5) {_next=i;break;}
}

- (id)copyWithZone:(NSZone *)zone {
    HBusRun *run = [HBusRun new];
    run->_stops = _stops;
    run->_stations = _stations;
    run->_door = _door;
    run->_next = _next;
    run->_dwell = _dwell;
    return run;
}

// Estimate from actual immutable path station and current run state; no
// physical speed, dwell or index is changed. Delays remain possible.
- (float)estimatedArrivalAtStop:(NSInteger)stop path:(HPatrol *)path rear:(simd_float2)rear {
    if(stop<0||stop>=_stops.count||!path||path.route.count<3||!isfinite(path.speed)||path.speed<=0)return INFINITY;
    if(stop==_next&&_dwell>0)return 0;
    NSInteger i=path.next==0?path.route.count:path.next;
    if(i<1||i>_stations.count-1)return INFINITY;
    simd_float2 a=HVec(path.route[i-1]),b=HVec(path.route[path.next]);
    float length=simd_distance(a,b);if(length<.01f)return INFINITY;
    float along=HClamp(simd_dot(rear-a,(b-a)/length),0,length);
    float at=_stations[i-1].floatValue+along,total=_stations.lastObject.floatValue;
    float distance=_stops[stop].metres-at;
    // Current stop alignment (the native controller allows up to 8m of
    // station overshoot before interpreting wrap) is still this arrival.
    if(stop==_next&&distance<0&&distance>=-8.f)distance=0;
    else if(distance<0)distance+=total;
    NSInteger count=(NSInteger)_stops.count,before=(stop-_next+count)%count;
    // When the current stop is already being served its remaining dwell is
    // real; future stops use ordinary dwell. Conservative travel estimate,
    // not a promised timetable or a way to override normal road controls.
    float delay=before*HBusDwellDuration;
    if(_dwell>0&&before>0)delay+=_dwell-HBusDwellDuration;
    return distance/fmaxf(1,path.speed*.68f)+fmaxf(0,delay)+2*before;
}
- (float)opening {
    return HClamp(fminf(_dwell, HBusDwellDuration - _dwell) / 0.65f, 0, 1);
}

- (float)speedLimitFor:(HPatrol *)path rear:(simd_float2)rear nose:(simd_float2)nose speed:(float)speed dt:(float)dt {
    if (_dwell > 0) {
        _dwell = fmaxf(0, _dwell - dt);
        if (_dwell == 0) _next = (_next + 1) % _stops.count;
        return 0;
    }
    NSInteger i = path.next == 0 ? path.route.count : path.next;
    simd_float2 a = HVec(path.route[i - 1]), b = HVec(path.route[path.next]);
    float along = simd_dot(rear - a, simd_normalize(b - a));
    float remaining = _stops[_next].metres - _stations[i - 1].floatValue - along;
    if (remaining < -8) remaining += _stations.lastObject.floatValue;
    // Blend into door alignment where the door follows a wider arc than the rear axle.
    if (remaining < 9) {
        float alignment = simd_dot(_stops[_next].sign - rear, nose) - _door;
        remaining += HClamp((9 - remaining) / 6, 0, 1) * (alignment - remaining);
    }
    if (remaining <= 0.1f && speed == 0) _dwell = HBusDwellDuration;
    return sqrtf(2 * 1.65f * fmaxf(0, remaining - 0.08f));
}
@end
