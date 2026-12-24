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
    float _door;
    NSString *_serviceNumber,*_serviceName,*_frontSignText;
    NSArray<NSString *> *_sideSignTexts;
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

// The route is circular: show the actual authored service name on the
// end boxes and actual next street on the side. The sign's curb position
// may be outside the road mask; use the existing fitted door lane point.
- (void)configureServiceNumber:(NSString *)number name:(NSString *)name city:(id<HCity>)city {
    _serviceNumber=number.copy;_serviceName=name.copy;
    if(number.length==1 && [number rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location==NSNotFound)
        _serviceNumber=[@"0" stringByAppendingString:number];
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
    run->_door = _door;
    run->_serviceNumber=_serviceNumber;run->_serviceName=_serviceName;run->_frontSignText=_frontSignText;run->_sideSignTexts=_sideSignTexts;
    run->_next = _next;
    run->_dwell = _dwell;
    return run;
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
