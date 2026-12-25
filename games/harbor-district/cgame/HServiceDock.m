#import "HServiceDock.h"
@implementation HServiceDock {
    NSData *_index,*_stations;
    NSInteger _stop,_rejoin;
    float _elapsed,_yaw,_hold;
}
+ (HPatrol *)branch:(HPatrol *)source bay:(NSDictionary *)bay {
    NSInteger a=[bay[@"enter"] integerValue],b=[bay[@"rejoin"] integerValue];
    NSArray *in=bay[@"arrive"],*out=bay[@"depart"],*lane=source.route;
    if(!source.flow||source.circuit||source.heights||source.journeyDestination||source.serviceDock||
       ![source.flow isEqual:bay[@"flow"]]||a<=source.next||b<=a||b+2>=lane.count||in.count<3||out.count<3)return nil;
    HServiceDock *dock=[HServiceDock new];dock->_hold=4.f;dock->_original=source;dock->_destination=HVec(bay[@"stop"]);dock->_yaw=[bay[@"yaw"] floatValue];
    NSMutableArray *route=[NSMutableArray arrayWithArray:[lane subarrayWithRange:NSMakeRange(0,a)]];
    [route addObjectsFromArray:in];dock->_stop=route.count-1;
    [route addObjectsFromArray:[out subarrayWithRange:NSMakeRange(1,out.count-1)]];dock->_rejoin=route.count-1;
    [route addObjectsFromArray:[lane subarrayWithRange:NSMakeRange(b+1,lane.count-b-1)]];
    NSMutableData *indices=[NSMutableData dataWithLength:(route.count-1)*sizeof(uint32_t)],*stations=[NSMutableData dataWithLength:route.count*sizeof(float)];
    uint32_t *idx=indices.mutableBytes;float *distance=stations.mutableBytes;
    HPatrol *branch=[source copy];branch.route=route;
    NSMutableData *speed=source.speedProfile?[NSMutableData dataWithLength:route.count*sizeof(float)]:nil;
    float *spd=speed.mutableBytes;const float *old=source.speedProfile.bytes;NSMutableIndexSet *yields=[NSMutableIndexSet indexSet];
    NSInteger previous=a;
    for(NSInteger j=0;j+1<route.count;j++){
        NSInteger s=j<a ? j : j>=dock->_rejoin ? b+j-dock->_rejoin : previous;
        if(j>=a&&j<dock->_rejoin){
            // Monotone map, bounded by the two actual source stations.
            simd_float2 q=(HRoutePointAt(route,j)+HRoutePointAt(route,j+1))*.5f;float best=INFINITY;
            for(NSInteger k=previous;k<b;k++){simd_float2 p=HVec(lane[k]),v=HVec(lane[k+1])-p;
                float d=simd_distance_squared(q,p+v*HClamp(simd_dot(q-p,v)/simd_length_squared(v),0,1));
                if(d<best){best=d;s=k;}}
            previous=s;
        }
        idx[j]=(uint32_t)s;distance[j+1]=distance[j]+simd_distance(HRoutePointAt(route,j),HRoutePointAt(route,j+1));
        if(speed)spd[j]=old[s];if([source.yieldSegments containsIndex:s])[yields addIndex:j];
    }
    if(speed)spd[route.count-1]=old[lane.count-1];dock->_stations=stations;dock->_index=indices;
    branch.speedProfile=speed;branch.yieldSegments=yields;branch.serviceDock=dock;return branch;
}
- (BOOL)acceptReportBeforeStopping {
    if(_stopped||_departed||_hold>4.f)return NO;
    // An actual game report changes the routine: the service visit stays to
    // inspect for eight seconds. Already completed stops cannot be relabelled.
    _hold=8.f;return YES;
}
- (NSInteger)sourceSegment:(NSInteger)segment {
    NSParameterAssert(segment>=0&&(NSUInteger)segment<_index.length/sizeof(uint32_t));return ((const uint32_t *)_index.bytes)[segment];
}
- (float)speedLimit:(HPatrol *)path car:(HCar *)car dt:(float)dt {
    if(_departed)return INFINITY;
    if(_stopped){_elapsed+=dt;if(_elapsed>=_hold)_departed=YES;return _departed?INFINITY:0;}
    NSInteger j=path.next;if(j<1||j>=path.route.count)return 0;
    const float *s=_stations.bytes;simd_float2 dir=HForward(car.yaw),rear=car.position-dir*car.model.rearOffset;
    simd_float2 a=HRoutePointAt(path.route,j-1),v=simd_normalize(HRoutePointAt(path.route,j)-a);
    float remain=s[_stop]-s[j-1]-simd_dot(rear-a,v);
    if(remain>55)return INFINITY;
    // At low speed use actual body-center to finish the last fraction, not
    // a route index, animation timer or teleport to a predetermined place.
    if(remain<4)remain=simd_dot(_destination-car.position,HForward(_yaw));
    if(simd_distance(car.position,_destination)<.42f&&fabsf(car.speed)<.10f&&fabsf(HShortAngle(car.yaw-_yaw))<.15f){_stopped=YES;return 0;}
    return sqrtf(2*1.65f*fmaxf(0,remain-.12f));
}
- (BOOL)rejoined:(HPatrol *)path car:(HCar *)car {
    if(!_departed||path.next<_rejoin+2||path.next>=path.route.count)return NO;
    NSInteger seg=[self sourceSegment:path.next-1];simd_float2 a=HRoutePointAt(_original.route,seg),v=HRoutePointAt(_original.route,seg+1)-a;
    simd_float2 rear=car.position-HForward(car.yaw)*car.model.rearOffset;
    float gap=simd_distance(rear,a+v*HClamp(simd_dot(rear-a,v)/simd_length_squared(v),0,1));
    if(gap>.75f)return NO;_original.next=seg+1;return YES;
}
@end
