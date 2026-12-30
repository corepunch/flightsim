#import "Harbor.h"

@implementation HVehicleOccupant
- (instancetype)initWithIdentifier:(NSString *)identifier appearance:(NSString *)appearance {
    if((self=[super init])){_identifier=identifier.copy;_appearance=appearance.copy;}
    return self;
}
@end

// FNV-1a on the logical ID, not NSString hash or renderer arrival order.
static uint32_t HCivilianSeed(NSString *identity) {
    uint32_t value=2166136261u;
    for(const unsigned char *p=(const unsigned char *)identity.UTF8String;*p;++p)
        value=(value^*p)*16777619u;
    return value;
}

@implementation HCar
- (instancetype)initWithID:(NSString *)identifier position:(simd_float2)p yaw:(float)yaw style:(NSInteger)style model:(HCarModel *)model {
    if ((self = [super init])) {
        _identifier = [identifier copy]; _position = p; _yaw = yaw; _style = style; _model = model;
    }
    return self;
}
- (NSNumber *)flow { return _patrol.flow; }
- (void)assignCivilianOccupants {
    if(_civilianDriver)return;
    uint32_t seed=HCivilianSeed(_identifier);
    NSArray<NSString *> *cast=HCivilianCast();
    if(!cast.count)return;
    _civilianDriver=[[HVehicleOccupant alloc]initWithIdentifier:[@"driver-" stringByAppendingString:_identifier]
        appearance:cast[seed%cast.count]];
    // Both families provide all vehicle actions. Keep the two identities distinct.
    NSMutableArray *passengers=[cast mutableCopy];
    [passengers removeObject:_civilianDriver.appearance];
    if(seed%5==1 && passengers.count && ![_model.identifier hasPrefix:@"bus"] &&
       ![@[@"muelle",@"bahia"] containsObject:_model.identifier])
        _civilianPassenger=[[HVehicleOccupant alloc]initWithIdentifier:[@"passenger-" stringByAppendingString:_identifier]
            appearance:passengers[(seed+1)%passengers.count]];
}

- (id)copyWithZone:(NSZone *)zone {
    HCar *car = [[HCar alloc] initWithID:_identifier position:_position yaw:_yaw style:_style model:_model];
    car.speed = _speed; car.steering = _steering; car.travelHeight = _travelHeight;
    car.industrialDelivery=_industrialDelivery; car.patrol = [_patrol copy]; car.bus = [_bus copy]; car.damage = _damage;
    car.civilianDriver=_civilianDriver;car.civilianPassenger=_civilianPassenger;car.cityServiceRole=_cityServiceRole;
    return car;
}
@end

@implementation HPatrol
- (id)copyWithZone:(NSZone *)zone {
    HPatrol *path = [HPatrol new];
    path.route = _route; path.speed = _speed; path.next = _next; path.flow = _flow;path.circuit=_circuit;
    path.serviceSourceFlow=_serviceSourceFlow;path.serviceReturning=_serviceReturning;
    path.heights = _heights;path.speedProfile=_speedProfile;path.yieldSegments=_yieldSegments;path.yieldScopes=_yieldScopes;
    path.crossing = _crossing; path.waiting = _waiting;path.serviceDock=_serviceDock;
    path.journeyOrigin=_journeyOrigin; path.journeyDestination=_journeyDestination;
    path.dwellUntil=_dwellUntil; path.journeyCount=_journeyCount;
    return path;
}
- (float)routeHeightNear:(simd_float2)point {
    if (!_heights || _heights.length!=_route.count*sizeof(float)) return NAN;
    const float *levels=_heights.bytes;
    float best=INFINITY,height=NAN,run=0;
    // Current car centre and the directed approach within stopping distance.
    // Fast expressway traffic must compare elevations of distant leaders
    // before braking. Restrict the search to this nearby itinerary window,
    // never an overlapping deck later in the journey.
    float reach=fmaxf(45,self.postedSpeed*self.postedSpeed/4.5f+14);
    for (NSInteger i=MAX(1,_next-1);i<_route.count && run<reach;++i) {
        simd_float2 a=HRoutePointAt(_route,i-1),v=HRoutePointAt(_route,i)-a;
        float length2=simd_length_squared(v);
        if (length2<1e-6f) continue;
        float t=HClamp(simd_dot(point-a,v)/length2,0,1),d=simd_distance_squared(point,a+v*t);
        if (d<best) {best=d;height=levels[i-1]+t*(levels[i]-levels[i-1]);}
        run+=sqrtf(length2);
    }
    return height;
}
- (BOOL)lastLeg { return _flow && !_circuit && _next == _route.count - 1; }
- (NSInteger)after:(NSInteger)i { return _circuit && i==_route.count-1 ? 1 : (i+1)%_route.count; }
- (void)advance {
    if (_crossing && (_next == 0 || _next == _route.count/2)) _waiting = YES;
    if (!self.lastLeg) _next = [self after:_next];
}
- (float)remainingFrom:(simd_float2)point maximum:(float)maximum {
    if (!_journeyDestination || _next<=0 || _next>=_route.count) return maximum;
    NSInteger i=_next;
    simd_float2 previous=HRoutePointAt(_route,i-1), end=HRoutePointAt(_route,i);
    float length=simd_distance(previous,end);
    float total=length>.001f ? fmaxf(0,simd_dot(end-point,(end-previous))/length) : 0;
    for (;i+1<_route.count && total<maximum;++i) total+=simd_distance(HRoutePointAt(_route,i),HRoutePointAt(_route,i+1));
    return fminf(maximum,total);
}
- (BOOL)yielding { return _next>0 && [_yieldSegments containsIndex:_next-1]; }
- (BOOL)yieldsAt:(simd_float2)point toHeading:(simd_float2)heading {
    if(!self.yielding)return NO;
    NSUInteger segment=(NSUInteger)_next-1, n=_yieldScopes.length/sizeof(LCYieldScope);
    const LCYieldScope *rules=_yieldScopes.bytes;
    for(NSUInteger i=0;i<n;++i){
        LCYieldScope gate=rules[i];if(segment<gate.start||segment>=gate.end)continue;
        simd_float2 d=point-gate.point,cross=(simd_float2){-gate.direction.y,gate.direction.x};
        return simd_dot(heading,gate.direction)>.7071f && fabsf(simd_dot(d,gate.direction))<=gate.along &&
               fabsf(simd_dot(d,cross))<=gate.across;
    }
    return YES; // Unscoped two-index yield remains compatible with every previous map.
}
- (float)postedSpeed {
    if (!_speedProfile || _speedProfile.length!=_route.count*sizeof(float) || _next<=0 || _next>=_route.count) return _speed;
    const float *v=_speedProfile.bytes;
    // Do not accelerate before reaching the next posted speed boundary.
    return fminf(v[_next-1],v[_next]);
}
- (float)remainingTripTimeFrom:(simd_float2)point {
    if (!_speedProfile || _speedProfile.length!=_route.count*sizeof(float) || _next<=0 || _next>=_route.count) return NAN;
    const float *v=_speedProfile.bytes;NSInteger i=_next;
    simd_float2 a=HRoutePointAt(_route,i-1),b=HRoutePointAt(_route,i),direction=b-a;
    float distance=fmaxf(0,simd_dot(b-point,direction)/fmaxf(.001f,simd_length(direction)));
    float time=distance/fmaxf(3,fminf(v[i-1],v[i])*.72f);
    for (;i+1<_route.count;++i) time+=simd_distance(HRoutePointAt(_route,i),HRoutePointAt(_route,i+1))/fmaxf(3,fminf(v[i],v[i+1])*.72f);
    return time;
}
- (float)safeSpeedFrom:(simd_float2)point brake:(float)brake {
    NSInteger count = _route.count, i = _next;
    simd_float2 start = HRoutePointAt(_route,(i+count-1)%count), end = HRoutePointAt(_route,i);
    simd_float2 delta = end - start;
    float run = fmaxf(0, simd_dot(end-point,delta)/fmaxf(.001f,simd_length(delta)));
    float posted=self.postedSpeed,limit=posted*posted;
    const float *speeds=_speedProfile.length==count*sizeof(float) ? _speedProfile.bytes : NULL;
    for (NSInteger n = 0; n < count; n++) {
        if (_flow && !_circuit && i == count-1) break;
        float approach = fmaxf(0,run-2)*2*brake;
        if (approach >= limit) break;
        // Future lower speed limits are braking constraints, just like
        // curve radii. Apply before reaching a sign or merging lane.
        if (speeds) limit=fminf(limit,speeds[i]*speeds[i]+approach);
        simd_float2 a = HRoutePointAt(_route,(i+count-1)%count), b = HRoutePointAt(_route,i);
        i = [self after:i];
        simd_float2 c = HRoutePointAt(_route,i), u = b-a, v = c-b;
        float cross = fabsf(u.x*v.y-u.y*v.x);
        if (cross > .00001f) {
            float radius = simd_length(u)*simd_length(v)*simd_length(c-a)/(2*cross);
            limit = fminf(limit,fmaxf(9,3.25f*radius)+approach);
        }
        run += simd_length(v);
    }
    return sqrtf(limit);
}
- (simd_float2)lookAheadFrom:(simd_float2)point metres:(float)metres {
    return [self lookAheadFrom:point metres:metres cursor:NULL];
}
- (simd_float2)lookAheadFrom:(simd_float2)point metres:(float)metres cursor:(NSInteger *)cursor {
    simd_float2 result;
    [self sampleFrom:point cursor:cursor distances:&metres count:1 points:&result];
    return result;
}
- (void)previewFrom:(simd_float2)point distances:(float *)distances count:(NSUInteger)count points:(simd_float2 *)points {
    NSInteger cursor=_next;
    if (count) [self sampleFrom:point cursor:&cursor distances:distances count:count points:points];
}
- (void)sampleFrom:(simd_float2)point cursor:(NSInteger *)cursor distances:(float *)distances
             count:(NSUInteger)samples points:(simd_float2 *)points {
    NSInteger next=cursor ? *cursor : _next;
    NSInteger count = _route.count;
    simd_float2 origin = point;
    for (NSInteger n = 0; n < count; n++) {
        simd_float2 start = HRoutePointAt(_route,(next+count-1)%count), segment = HRoutePointAt(_route,next)-start;
        float span = simd_length_squared(segment), projection = simd_dot(point-start,segment);
        if (projection < span || (_flow && !_circuit && next==count-1)) {
            origin = start + segment*fmaxf(0,projection/span);
            break;
        }
        if (cursor) next=[self after:next];
        else { [self advance]; next=_next; }
    }
    if (cursor) *cursor=next;
    NSUInteger first = 0;
    NSInteger i = next;
    for (NSInteger n = 0; n < count; n++) {
        simd_float2 end = HRoutePointAt(_route,i), delta = end-origin;
        float span = simd_length(delta);
        while (first<samples && span>=distances[first]) {
            points[first]=origin+delta*(distances[first]/span);
            first++;
        }
        if (first==samples) return;
        origin=end;
        if (_flow && !_circuit && i==count-1) break;
        // Keep the scalar subtraction order at turns and segment boundaries.
        for (NSUInteger j=first;j<samples;j++) distances[j]-=span;
        i=[self after:i];
    }
    while (first<samples) points[first++]=origin;
}
@end

@implementation HGarageGate {
    float _hold;
}
- (simd_float2)across { return (simd_float2){-_inward.y,_inward.x}; }
- (float)clearance { return (_lintel-_floor)*_lift; }
- (BOOL)admits:(HCarModel *)model { return !_restricted && model.height <= _maxHeight; }
- (BOOL)senses:(HCar *)car {
    simd_float2 offset = car.position-_center;
    float depth = simd_dot(offset,_inward);
    if ((depth < 0 && ![self admits:car.model]) || depth < -12 || depth > _depth) return NO;
    float side = fabsf(simd_dot(offset,self.across));
    simd_float2 half = car.model.halfSize;
    float facing = simd_dot(HForward(car.yaw),_inward);
    if (fabsf(depth) <= half.y*fabsf(facing)+half.x+.25f && side < _width/2+half.x) return YES;
    BOOL approaching = fabsf(facing) > .7f && (depth > -5 || facing*car.speed > .1f);
    return side < _width/2 && (depth >= 0 || approaching);
}
- (void)updateCars:(NSArray<HCar *> *)cars pedestrian:(NSValue *)pedestrian dt:(float)dt {
    BOOL occupied = NO;
    if (!_restricted && pedestrian) {
        simd_float2 offset = HVec(pedestrian)-_center;
        float depth = simd_dot(offset,_inward);
        occupied = fabsf(simd_dot(offset,self.across)) < _width/2 && depth >= -1.3f && depth <= _depth;
    }
    if (!occupied) for (HCar *car in cars) if ([self senses:car]) { occupied = YES; break; }
    _hold = occupied ? 1.5f : fmaxf(0,_hold-dt);
    _lift = HClamp(_lift + (_hold > 0 ? dt/1.35f : -dt/2),0,1);
}
- (BOOL)blocks:(simd_float2)point radius:(float)radius {
    simd_float2 offset = point-_center;
    return self.clearance < 1.95f && fabsf(simd_dot(offset,_inward)) < radius+.07f &&
        fabsf(simd_dot(offset,self.across)) < _width/2+radius;
}
@end
