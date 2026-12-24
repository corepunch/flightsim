#import "HDelivery.h"
#include "HDeliveryRun.h"

static NSArray<NSValue *> *Points(NSArray *rows){NSMutableArray *out=[NSMutableArray array];for(id r in rows){simd_float2 p;if(!HPoint(r,&p))return nil;[out addObject:HBox(p)];}return out.copy;}
static float Cross(simd_float2 a,simd_float2 b){return a.x*b.y-a.y*b.x;}
static float SegmentDistance(simd_float2 p,simd_float2 a,simd_float2 b){simd_float2 v=b-a;float k=HClamp(simd_dot(p-a,v)/fmaxf(.0001f,simd_length_squared(v)),0,1);return simd_distance(p,a+v*k);}
static BOOL Inside(simd_float2 p,NSArray<NSValue *> *ring){BOOL inside=NO;for(NSUInteger i=0,j=ring.count-1;i<ring.count;j=i++) {simd_float2 a=HVec(ring[i]),b=HVec(ring[j]);if(SegmentDistance(p,a,b)<.00001f)return YES;if((a.y>p.y)!=(b.y>p.y)&&p.x<(b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x)inside=!inside;}return inside;}
static BOOL Segments(simd_float2 a,simd_float2 b,simd_float2 c,simd_float2 d){simd_float2 v=b-a,w=d-c;float den=Cross(v,w);if(fabsf(den)<.0000001f)return SegmentDistance(a,c,d)<.00001f||SegmentDistance(b,c,d)<.00001f||SegmentDistance(c,a,b)<.00001f||SegmentDistance(d,a,b)<.00001f;float x=Cross(c-a,w)/den,y=Cross(c-a,v)/den;return x>=0&&x<=1&&y>=0&&y<=1;}
static void Corners(HCar *c,float m,simd_float2 out[4]){simd_float2 u=HForward(c.yaw),v={-u.y,u.x},h=c.model.halfSize+m;out[0]=c.position-u*h.y-v*h.x;out[1]=c.position-u*h.y+v*h.x;out[2]=c.position+u*h.y+v*h.x;out[3]=c.position+u*h.y-v*h.x;}
static float BodyDistance(HCar *c,simd_float2 p){simd_float2 u=HForward(c.yaw),v={-u.y,u.x},d=p-c.position;simd_float2 q=simd_abs((simd_float2){simd_dot(d,v),simd_dot(d,u)})-c.model.halfSize;return simd_length(simd_max(q,(simd_float2){0}))+fminf(fmaxf(q.x,q.y),0);}
static BOOL BodyIntersects(HCar *c,NSArray<NSValue *> *ring){simd_float2 pts[4];Corners(c,.12f,pts);for(int i=0;i<4;i++){if(Inside(pts[i],ring))return YES;for(NSUInteger j=0;j<ring.count;j++)if(Segments(pts[i],pts[(i+1)%4],HVec(ring[j]),HVec(ring[(j+1)%ring.count])))return YES;}for(NSValue *p in ring)if(BodyDistance(c,HVec(p))<=.12)return YES;return NO;}
static BOOL OccupiesWalk(HPerson *person,NSArray *crossings){if(!person)return NO;simd_float2 future=person.position+HForward(person.yaw)*(person.speed*1.1f);for(NSArray *r in crossings){if(Inside(person.position,r)||Inside(future,r))return YES;for(NSUInteger i=0;i<r.count;i++){simd_float2 a=HVec(r[i]),b=HVec(r[(i+1)%r.count]);if(SegmentDistance(person.position,a,b)<.45f||SegmentDistance(future,a,b)<.45f||Segments(person.position,future,a,b))return YES;}}return NO;}
static BOOL OnWalkContact(HCar *c,NSArray *crossings){for(NSArray *r in crossings)if(BodyIntersects(c,r))return YES;return NO;}
static BOOL AtApron(HCar *c,NSArray *yard,simd_float2 center,float radius){simd_float2 pts[4];Corners(c,.12f,pts);for(int i=0;i<4;i++)if(!Inside(pts[i],yard)||simd_distance(pts[i],center)>radius)return NO;return YES;}

static simd_float2 Rear(HCar *c){return c.position-HForward(c.yaw)*c.model.rearOffset;}
static float Progress(HCar *c,const float *s,float *error){simd_float2 p=Rear(c);[c.patrol lookAheadFrom:p metres:0];NSInteger next=c.patrol.next;if(next<=0||next>=c.patrol.route.count){*error=INFINITY;return NAN;}simd_float2 a=HVec(c.patrol.route[next-1]),v=HVec(c.patrol.route[next])-a;float k=HClamp(simd_dot(p-a,v)/simd_length_squared(v),0,1);simd_float2 closest=a+v*k;*error=simd_distance(p,closest);return s[next-1]+k*(s[next]-s[next-1]);}
static BOOL SameGround(id<HCity> city,HCar *car){NSNumber *ground=[city groundSurfaceAt:car.position];return ground && (!car.travelHeight || fabsf(ground.floatValue-car.travelHeight.floatValue)<.5f);}
static BOOL DownstreamClear(HCar *other,HCar *own,NSArray *route,NSUInteger first,NSUInteger last){
    // Current and approach occupancy, both same-layer checked by caller.
    if(simd_distance(other.position,own.position)>90)return YES;
    simd_float2 future=other.position+HForward(other.yaw)*fmaxf(0,other.speed)*1.1f;
    if(HFootprintsOverlap(own.position,own.yaw,own.model.halfSize,other.position,other.yaw,other.model.halfSize,.6f)||
       HFootprintsOverlap(own.position,own.yaw,own.model.halfSize,future,other.yaw,other.model.halfSize,.6f))return NO;
    simd_float2 end=HVec(route[last]),forward=simd_normalize(end-HVec(route[last-1])),tail=end+forward*own.model.rearOffset;
    if(HFootprintsOverlap(tail,HBearing(forward),own.model.halfSize,other.position,other.yaw,other.model.halfSize,.6f)||
       HFootprintsOverlap(tail,HBearing(forward),own.model.halfSize,future,other.yaw,other.model.halfSize,.6f))return NO;
    for(NSUInteger i=first;i<last;i+=4){simd_float2 p=HVec(route[i]),u=simd_normalize(HVec(route[i+1])-p),center=p+u*own.model.rearOffset;
        if(HFootprintsOverlap(center,HBearing(u),own.model.halfSize,other.position,other.yaw,other.model.halfSize,.6f)||
           HFootprintsOverlap(center,HBearing(u),own.model.halfSize,future,other.yaw,other.model.halfSize,.6f))return NO;}
    return YES;
}
@implementation HDeliveryService {
    NSDictionary *_record;
    HDeliveryPlan _plan;
    HDeliveryRun _run;
    HVehicleOccupant *_driver;
    uint64_t _sequence;
    NSData *_stationData;
    NSArray *_crossings,*_yard,*_route,*_source;
    simd_float2 _turnCenter;
    float _turnRadius,_readyAt;
    NSUInteger _exitFirst,_rejoin;
}
- (instancetype)initWithRecord:(NSDictionary *)record city:(id<HCity>)city model:(HCarModel *)model error:(NSError **)error {
    if(!(self=[super init]))return nil;
    simd_float2 half;
    if(!model || ![model.identifier isEqual:record[@"model"]]||!HPoint(record[@"halfSize"],&half)||simd_distance(half,model.halfSize)>.005f||fabsf(model.wheelbase-[record[@"wheelbase"] floatValue])>.005f||fabsf(model.rearOffset-[record[@"rearOffset"] floatValue])>.005f){HInvalid(error,@"Private delivery model differs from its fitted geometry");return nil;}
    _record=record;_sourceFlow=[record[@"sourceFlow"] integerValue];_sourceBegin=[record[@"sourceBegin"] integerValue];_sourceRejoin=[record[@"sourceRejoin"] integerValue];_flow=[record[@"flow"] integerValue];
    _route=[city flowPoints:_flow];_source=[city flowPoints:_sourceFlow];_rejoin=[record[@"rejoin"] unsignedIntegerValue];NSArray *checks=record[@"checkpoints"];
    NSMutableData *data=[NSMutableData dataWithLength:_route.count*sizeof(float)];float *s=data.mutableBytes;for(NSUInteger i=1;i<_route.count;i++)s[i]=s[i-1]+simd_distance(HVec(_route[i-1]),HVec(_route[i]));_stationData=data.copy;
    _exitFirst=[checks[5] unsignedIntegerValue];_plan=(HDeliveryPlan){(unsigned)_sourceFlow,(unsigned)_sourceBegin,(unsigned)_sourceRejoin,s[[checks[0] unsignedIntegerValue]],s[[checks[1] unsignedIntegerValue]],s[[checks[2] unsignedIntegerValue]],s[[checks[3] unsignedIntegerValue]],s[[checks[4] unsignedIntegerValue]],s[_exitFirst],s[[checks[6] unsignedIntegerValue]],s[_rejoin],[record[@"speed"] floatValue],[record[@"dwell"] floatValue]};
    NSMutableArray *rings=[NSMutableArray array];for(NSArray *ring in record[@"crossingRings"]){NSArray *q=Points(ring);if(!q){HInvalid(error,@"Invalid private sidewalk reserve");return nil;}[rings addObject:q];}_crossings=rings.copy;_yard=Points(record[@"yardRing"]);_turnRadius=[record[@"clearTurnRadius"] floatValue];
    if(!HDeliveryPlanValid(_plan)||!_yard||!HPoint(record[@"clearTurnCenter"],&_turnCenter)){HInvalid(error,@"Invalid private service checkpoints");return nil;}
    return self;
}
- (BOOL)consider:(HCar *)car city:(id<HCity>)city path:(HPatrol *)path time:(float)time {
    if(_owner || time<_readyAt || !car.industrialDelivery || !car.civilianDriver || car.civilianPassenger || car.bus || car.damage || car.patrol.journeyDestination || car.flow.integerValue!=_sourceFlow || !car.flow || car.patrol.heights || ![car.model.identifier isEqual:_record[@"model"]] || car.speed<0 || car.patrol.next<_sourceBegin || car.patrol.next>_sourceBegin+1)return NO;
    simd_float2 p=Rear(car),a=HVec(_source[_sourceBegin]),u=simd_normalize(HVec(_source[_sourceBegin+1])-a);float offset=simd_dot(p-a,u),lat=simd_length(p-a-u*offset),heading=simd_dot(HForward(car.yaw),u);
    if(fabsf(offset)>.45f || lat>.5f || heading<.995f || !SameGround(city,car))return NO;
    if(!HDeliveryBegin(&_run,_plan,(HDeliveryCandidate){++_sequence,(unsigned)_sourceFlow,offset,lat,heading,true,true}))return NO;
    _owner=car;_driver=car.civilianDriver;path.serviceSourceFlow=@(_sourceFlow);car.patrol=path;return YES;
}
- (float)speedCapIn:(id<HCity>)city cars:(NSArray<HCar *> *)cars people:(NSArray<HPerson *> *)people player:(HPerson *)player playerLevel:(float)playerLevel dt:(float)dt {
    HCar *car=_owner;if(!car)return INFINITY;
    if(car.civilianDriver!=_driver||car.flow.integerValue!=_flow||!car.flow||![cars containsObject:car]||car.damage)return 0;
    float error,progress=Progress(car,_stationData.bytes,&error);BOOL ground=SameGround(city,car),sidewalk=YES,downstream=YES;
    if(_run.phase<=HDeliveryInbound || (_run.phase>=HDeliveryOutbound && _run.phase<=HDeliveryRejoining)){
        // Ambient walkers always occupy true ground, while player can be on a crossing deck.
        for(HPerson *person in people)if(person.activity==HActivityOnFoot&&simd_distance(person.position,car.position)<50&&OccupiesWalk(person,_crossings)){sidewalk=NO;break;}
        NSNumber *surface=[city groundSurfaceAt:player.position];
        if(player.activity==HActivityOnFoot&&surface&&fabsf(surface.floatValue-playerLevel)<.5f&&simd_distance(player.position,car.position)<50&&OccupiesWalk(player,_crossings))sidewalk=NO;
    }
    // Once the rear axle passed an exit sample it is no longer a future
    // receiving lane. Keep the actual current vehicle envelope plus every
    // remaining fitted sample; a public follower in the vacated tail is
    // not a reason to brake the front of a physically departing van.
    NSUInteger futureFirst=_exitFirst;
    if(_run.phase==HDeliveryRejoining&&car.patrol.next>0)
        futureFirst=MIN(_rejoin,MAX(_exitFirst,(NSUInteger)car.patrol.next-1));
    if(_run.phase>=HDeliveryOutbound)for(HCar *other in cars)if(other!=car&&simd_distance(other.position,car.position)<90&&SameGround(city,other)&&!DownstreamClear(other,car,_route,futureFirst,_rejoin)){downstream=NO;break;}
    BOOL checkpoint=NO;if(_run.phase==HDeliveryApproach||_run.phase==HDeliveryEntryWait||_run.phase==HDeliveryOutbound||_run.phase==HDeliveryExitWait)checkpoint=!OnWalkContact(car,_crossings);else if(_run.phase==HDeliveryInbound||_run.phase==HDeliveryDwell)checkpoint=AtApron(car,_yard,_turnCenter,_turnRadius);
    simd_float2 p=Rear(car),target=HVec(_source[_sourceRejoin]),u=simd_normalize(HVec(_source[_sourceRejoin+1])-target);float lane=simd_length(p-target-u*simd_dot(p-target,u));BOOL movingRejoin=progress>=_plan.rejoin-.14f&&simd_distance(p,target)<.24f&&lane<.15f&&simd_dot(HForward(car.yaw),u)>.995f;
    float cap=HDeliveryStep(&_run,_plan,(HDeliveryObservation){_sequence,progress,fmaxf(0,car.speed),error,error<.65f,ground,checkpoint,sidewalk,downstream,movingRejoin},dt);
    car.patrol.serviceReturning=_run.phase>=HDeliveryOutbound;return cap;
}
// Read-only witness for a review executable. Reuses the actual footprint
// and sidewalk tests; does not call lookAhead, tick, or change any driver.
- (NSDictionary *)reviewStateIn:(id<HCity>)city traffic:(NSArray<HCar *> *)cars people:(NSArray<HPerson *> *)people player:(HPerson *)player {
    HCar *car=_owner;if(!car)return @{};
    NSUInteger from=_exitFirst;if(_run.phase==HDeliveryRejoining&&car.patrol.next>0)from=MIN(_rejoin,MAX(_exitFirst,(NSUInteger)car.patrol.next-1));
    NSMutableArray *holds=[NSMutableArray array],*feet=[NSMutableArray array];
    for(HCar *other in cars)if(other!=car&&simd_distance(car.position,other.position)<90&&SameGround(city,other)){
        BOOL full=!DownstreamClear(other,car,_route,_exitFirst,_rejoin),ahead=!DownstreamClear(other,car,_route,from,_rejoin);
        if(full||ahead){[holds addObject:@{@"id":other.identifier,@"flow":other.flow?:NSNull.null,@"next":@(other.patrol.next),@"speed":@(other.speed),@"x":@(other.position.x),@"z":@(other.position.y),@"yaw":@(other.yaw),@"full":@(full),@"ahead":@(ahead)}];}
    }
    for(HPerson *person in [people arrayByAddingObject:player])if(person.activity==HActivityOnFoot&&simd_distance(person.position,car.position)<50&&OccupiesWalk(person,_crossings)){
        [feet addObject:@{@"id":person.identifier,@"x":@(person.position.x),@"z":@(person.position.y),@"speed":@(person.speed),@"dist":@(simd_distance(person.position,car.position))}];
    }
    return @{@"phase":@(_run.phase),@"progress":@(_run.progress),@"next":@(car.patrol.next),@"from":@(from),@"rejoin":@(_rejoin),@"speed":@(car.speed),@"rear":[NSArray arrayWithObjects:@(Rear(car).x),@(Rear(car).y),nil],@"exitHold":@(_plan.exitHold),@"exitLast":@(_plan.exitLast),@"workStop":@(_plan.apronStop),@"receiving":holds,@"feet":feet};
}

- (BOOL)readyToResume { return _run.phase==HDeliveryReadyResume; }
- (BOOL)resumeIfReady:(HPatrol *)original time:(float)time {
    if(_run.phase!=HDeliveryReadyResume || !_owner || _owner.civilianDriver!=_driver || original.flow.integerValue!=_sourceFlow || original.next!=_sourceRejoin+1)return NO;
    // Called in the same fixed tick, before physics. This changes only the
    // immutable route owner/next index; current pose, speed and driver remain.
    _owner.patrol=original;
    if(!HDeliveryComplete(&_run,_sequence,true))return NO;
    _owner=nil;_driver=nil;_readyAt=time+90;return YES;
}
@end
