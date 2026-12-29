#import "Harbor.h"

@interface HBusStop ()
@property(nonatomic) simd_float2 sign, direction, doorLanePoint;
@property(nonatomic,copy,nullable) NSString *roadName;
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
    float _door,_forecastFrontLead;
    __weak id<HCity> _forecastCity;
    NSString *_serviceNumber,*_serviceName,*_frontSignText;
    NSArray<NSString *> *_sideSignTexts;
}

- (instancetype)initWithRoute:(NSArray<NSValue *> *)route signs:(NSArray<NSValue *> *)signs model:(HCarModel *)model error:(NSError **)error {
    if (!(self = [super init])) return nil;
    if (route.count<3 || !signs.count) return nil;
    BOOL closed=simd_distance(HRoutePointAt(route,0),HRoutePointAt(route,route.count-1))<.015f;
    NSUInteger segments=route.count-(closed?1:0);
    NSMutableArray<NSNumber *> *lengths = [NSMutableArray arrayWithObject:@0];
    for (NSUInteger i = 0; i < segments; ++i) {
        float span = simd_distance(HRoutePointAt(route,i), HRoutePointAt(route,(i + 1) % route.count));
        if (span <= 0.01f) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
            return nil;
        }
        [lengths addObject:@(lengths.lastObject.floatValue + span)];
    }
    _stations = lengths.copy;
    _forecastFrontLead=model.rearOffset+model.halfSize.y;
    _door = model.rearOffset - model.hinge.y - 0.5f;
    NSMutableArray<HBusStop *> *stops = [NSMutableArray array];
    for (NSValue *value in signs) {
        simd_float2 sign = HVec(value);
        HBusStop *best = nil;
        float nearest = 6;
        for (NSUInteger i = 0; i < segments; ++i) {
            simd_float2 a = HRoutePointAt(route,i), b = HRoutePointAt(route,(i + 1) % route.count);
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

// The route is circular: show the actual authored service name on the
// end boxes and actual next street on the side. The sign's curb position
// may be outside the road mask; use the existing fitted door lane point.
- (void)configureServiceNumber:(NSString *)number name:(NSString *)name city:(id<HCity>)city {
    _forecastCity=city;
    _serviceNumber=[LCCityServiceNumber(number) copy];_serviceName=name.copy;
    _frontSignText=_serviceNumber.length&&_serviceName.length?[NSString stringWithFormat:@"%@ %@",_serviceNumber,_serviceName.uppercaseString]:nil;
    NSMutableArray *labels=[NSMutableArray arrayWithCapacity:_stops.count];
    for(HBusStop *stop in _stops){
        if([city respondsToSelector:@selector(roadInfoAt:heading:level:)]){
            NSNumber *ground=[city groundSurfaceAt:stop.doorLanePoint];
            NSString *road=ground?[city roadInfoAt:stop.doorLanePoint heading:stop.direction level:ground.floatValue][@"name"]:nil;
            if([road isKindOfClass:NSString.class]&&road.length)stop.roadName=road;
        }
        [labels addObject:_serviceNumber.length&&stop.roadName.length?[NSString stringWithFormat:@"%@  NEXT %@",_serviceNumber,stop.roadName.uppercaseString]:_frontSignText?:@""];
    }
    _sideSignTexts=labels.copy; // immutable labels; no per-frame formatting
}
- (NSString *)serviceNumber {return _serviceNumber;}
- (NSString *)serviceName {return _serviceName;}
- (NSString *)frontSignText {return _frontSignText;}
- (NSString *)sideSignText {return _next>=0&&_next<_sideSignTexts.count?_sideSignTexts[_next]:_frontSignText;}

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
    run->_door = _door;run->_forecastCity=_forecastCity;run->_forecastFrontLead=_forecastFrontLead;
    run->_serviceNumber=_serviceNumber;run->_serviceName=_serviceName;run->_frontSignText=_frontSignText;run->_sideSignTexts=_sideSignTexts;
    run->_next = _next;
    run->_dwell = _dwell;
    return run;
}

// Estimate from actual immutable path station and current run state; no
// physical speed, dwell or index is changed. Delays remain possible.
// Lower-bound timetable only. Turn/signal and actual waiting are still priced
// at departure. Never let a short chord stand in for the long way around a loop.
- (float)rideSecondsFrom:(NSInteger)a to:(NSInteger)b cruise:(float)speed {
    if(a<0||b<0||a>=(NSInteger)_stops.count||b>=(NSInteger)_stops.count||a==b||speed<=0)return INFINITY;
    float metres=_stops[b].metres-_stops[a].metres;
    if(metres<0)metres+=_stations.lastObject.floatValue;
    NSInteger calls=(b-a+(NSInteger)_stops.count)%(NSInteger)_stops.count;
    return metres/fminf(9.f,speed)+HBusDwellDuration*calls;
}
- (float)forecastRideFrom:(NSInteger)a to:(NSInteger)b path:(HPatrol *)path boardingTime:(float)time {
    id<HCity> city=_forecastCity;
    float lower=[self rideSecondsFrom:a to:b cruise:path.speed];
    if(!isfinite(lower)||!path.flow||![city respondsToSelector:@selector(forecastTravelForFlow:fromStation:distance:frontLead:cruise:time:)])return INFINITY;
    // Forecast from the genuine dated pickup, not from where this coach is
    // now, and include every intervening red light / scheduled door dwell.
    NSInteger n=_stops.count,at=a;float lap=_stations.lastObject.floatValue,total=0;
    for(NSInteger steps=0;steps<n-1;steps++) {
        NSInteger next=(at+1)%n;float from=_stops[at].metres,metres=_stops[next].metres-from;if(metres<0)metres+=lap;
        total+=HBusDwellDuration;
        float dt=[city forecastTravelForFlow:path.flow.integerValue fromStation:from distance:metres frontLead:_forecastFrontLead cruise:path.speed time:time+total];
        if(!isfinite(dt)||dt<0)return INFINITY;
        total+=dt;if(next==b)return fmaxf(lower,total);at=next;
    }
    return INFINITY;
}
- (float)estimatedArrivalAtStop:(NSInteger)stop path:(HPatrol *)path rear:(simd_float2)rear {
    if(stop<0||stop>=_stops.count||!path||path.route.count<3||!isfinite(path.speed)||path.speed<=0)return INFINITY;
    if(stop==_next&&_dwell>0)return 0;
    NSInteger i=path.next==0?path.route.count:path.next;
    if(i<1||i>_stations.count-1)return INFINITY;
    simd_float2 a=HRoutePointAt(path.route,i-1),b=HRoutePointAt(path.route,path.next);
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
- (float)predictedArrivalAtStop:(NSInteger)stop path:(HPatrol *)path rear:(simd_float2)rear time:(float)time {
    id<HCity> city=_forecastCity;
    if(!path.flow||![city respondsToSelector:@selector(forecastTravelForFlow:fromStation:distance:frontLead:cruise:time:)])
        return [self estimatedArrivalAtStop:stop path:path rear:rear];
    if(stop<0||stop>=(NSInteger)_stops.count||!path.route.count||!isfinite(path.speed)||path.speed<=0)return INFINITY;
    if(stop==_next&&_dwell>0)return 0;
    NSInteger i=path.next;if(i<0||i>=(NSInteger)path.route.count)return INFINITY;
    NSInteger aIndex=i?i-1:path.route.count-1;
    if(!i&&simd_distance(HRoutePointAt(path.route,0),HRoutePointAt(path.route,path.route.count-1))<.015f)--aIndex;
    if(aIndex<0||aIndex>=(NSInteger)_stations.count)return INFINITY;
    simd_float2 a=HRoutePointAt(path.route,aIndex),seg=HRoutePointAt(path.route,i)-a;float len=simd_length(seg);
    if(len<.01f)return INFINITY;
    float at=_stations[aIndex].floatValue+HClamp(simd_dot(rear-a,seg/len),0,len);
    float lap=_stations.lastObject.floatValue,eta=0;
    for(NSUInteger k=0;k<_stops.count;k++){
        NSInteger j=(_next+(NSInteger)k)%(NSInteger)_stops.count;float dest=_stops[j].metres;
        if(!k&&_dwell>0){eta=_dwell;at=dest;continue;} // will visit a later stop
        float remaining=dest-at;
        if(!k&&remaining<0&&remaining>=-8.f)remaining=0;else if(remaining<0)remaining+=lap;
        float leg=[city forecastTravelForFlow:path.flow.integerValue fromStation:at distance:remaining frontLead:_forecastFrontLead cruise:path.speed time:time+eta];
        if(!isfinite(leg))return [self estimatedArrivalAtStop:stop path:path rear:rear];
        eta+=leg;if(j==stop)return eta;
        eta+=HBusDwellDuration;at=dest;
    }
    return INFINITY;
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
    simd_float2 a = HRoutePointAt(path.route,i - 1), b = HRoutePointAt(path.route,path.next);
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
