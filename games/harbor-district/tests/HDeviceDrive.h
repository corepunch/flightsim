// QA branch only; activation requires the dedicated non-shipping bundle identifier.
// A real game HSession and real display callbacks: never teleport after initial setup.
#import <mach/mach.h>
#import <sys/sysctl.h>
#include <string.h>
#include <unistd.h>
#import <QuartzCore/QuartzCore.h>
#import <os/signpost.h>
#import <Metal/Metal.h>
#if TARGET_OS_IOS || TARGET_OS_TV
#import <UIKit/UIKit.h>
#endif
static int HPDoubleOrder(const void *a,const void *b) {
    double x=*(const double *)a,y=*(const double *)b;return (x>y)-(x<y);
}
static double HPMem(void) {
    task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS ? vm.phys_footprint/1048576.: -1;
}
// Fixed geographic anchors should identify the same actual directed lane
// even if a civil correction changes its distance resampling elsewhere.
// This projects only onto the caller's exact named/numbered lane, rejects
// lateral displacement and ambiguous revisits, and never searches another
// route. A point interpolated on an actual lane segment is not a teleport.
typedef struct {
    NSUInteger segment;
    float fraction, error;
    double station;
    simd_float2 point;
} HPFixedAnchor;
static BOOL HPFindFixedAnchor(NSArray<NSValue *> *path,simd_float2 target,float tolerance,HPFixedAnchor *out) {
    if(path.count<2)return NO;
    HPFixedAnchor best={.error=INFINITY};
    double at=0;
    for(NSUInteger i=0;i+1<path.count;i++){
        simd_float2 a=HVec(path[i]),v=HVec(path[i+1])-a;
        float len=simd_length(v);if(!isfinite(len)||len<.0001f)return NO;
        float t=HClamp(simd_dot(target-a,v)/(len*len),0,1);
        simd_float2 q=a+t*v;float err=simd_distance(q,target);
        if(err<best.error)best=(HPFixedAnchor){i,t,err,at+t*len,q};
        at+=len;
    }
    *out=best;
    if(!isfinite(best.error)||best.error>tolerance)return NO;
    // A looping itinerary can pass the same geographic point twice. No
    // implicit choice between widely-separated occurrences is allowed.
    at=0;
    for(NSUInteger i=0;i+1<path.count;i++){
        simd_float2 a=HVec(path[i]),v=HVec(path[i+1])-a;
        float len=simd_length(v),t=HClamp(simd_dot(target-a,v)/(len*len),0,1);
        if(simd_distance(a+t*v,target)<=tolerance&&fabs(at+t*len-best.station)>.5)return NO;
        at+=len;
    }
    *out=best;return YES;
}
static void HPAppendRoutePoint(NSMutableArray<NSValue *> *points,simd_float2 p) {
    if(!points.count || simd_distance(HVec(points.lastObject),p)>.001f)[points addObject:HBox(p)];
}
static NSArray<NSValue *> *HPFixedLaneSlice(NSArray<NSValue *> *path,HPFixedAnchor first,HPFixedAnchor last) {
    if(last.station<=first.station)return nil;
    NSMutableArray *out=[NSMutableArray array];
    HPAppendRoutePoint(out,first.point);
    for(NSUInteger i=first.segment+1;i<=last.segment;i++)HPAppendRoutePoint(out,HVec(path[i]));
    HPAppendRoutePoint(out,last.point);
    return out.count>=2?out:nil;
}
#include "HDeviceHazard.h"

enum {HPForecastCapacity=24};
static const float HPForecastInterval=.20f;
typedef struct {
    HPForecastPose v[HPForecastCapacity];
    simd_float2 low,high;
    int count;
} HPForecastTrace;

// Follow the *current* directed patrol without advancing the real patrol.
// Keep the observed chassis position/rotation at t=0; carry its transverse
// tracking offset into the future and gradually converge over its actual
// wheelbase. A stopped car stays at its real pose. For a rolling vehicle
// without a route, only its current observed heading/speed is extrapolated.
static HPForecastTrace HPBuildForecast(HWorld *world,HCar *car,HPatrol *path,
                                       float pace,float level,int count) {
    HPForecastTrace trace={.count=count,.low=car.position,.high=car.position};
    simd_float2 nose=HForward(car.yaw),start=car.position,offset=0;
    HPatrol *shadow=path.route.count>1&&path.next>=0&&path.next<path.route.count&&pace>.15f?[path copy]:nil;
    if(shadow){
        // Update only the copied cursor. Project explicitly because a
        // zero-distance lookahead at the exact final vertex may be 0/0.
        [shadow lookAheadFrom:start metres:.001f];
        NSInteger n=shadow.route.count,j=shadow.next;
        simd_float2 a=HVec(shadow.route[(j+n-1)%n]),v=HVec(shadow.route[j])-a;
        float len=simd_length_squared(v);
        if(len>.000001f)offset=start-(a+v*HClamp(simd_dot(start-a,v)/len,0,1));
        else shadow=nil;
    }
    const float settle=fmaxf(2,car.model.wheelbase*1.5f);
    trace.v[0]=(HPForecastPose){start,nose,level,0};
    for(int i=1;i<count;i++){
        float distance=pace*HPForecastInterval*i;
        simd_float2 q=shadow?[shadow lookAheadFrom:start metres:distance]+offset*expf(-distance/settle):start+nose*distance;
        HPForecastPose prior=trace.v[i-1];
        float moved=simd_distance(q,prior.center);
        float reference=prior.level;
        if(moved>.001f){
            // Preserve actual layer continuity and any authoritative route
            // elevations. This does not select a convenient overlapping deck.
            float authored=shadow.heights?[shadow routeHeightNear:q]:NAN;
            reference=[world.city surface:q from:@(isfinite(authored)?authored:prior.level)];
        }
        trace.v[i]=(HPForecastPose){q,nose,reference,prior.travelled+moved};
        trace.low=simd_min(trace.low,q);trace.high=simd_max(trace.high,q);
    }
    for(int i=1;i<count;i++){
        simd_float2 v=trace.v[MIN(count-1,i+1)].center-trace.v[i-1].center;
        if(simd_length_squared(v)>.0001f)trace.v[i].forward=simd_normalize(v);
        else trace.v[i].forward=trace.v[i-1].forward;
    }
    return trace;
}

// Current-input hazard guard. It supplements (never removes) the original
// driver following/stop cone. Search overlapping actual hull forecasts
// on the same road level within the normal braking sight, instead of
// judging moving cross-traffic from its current center only. A 0.4s relative
// phase window accounts for ordinary acceleration/braking; body support is
// the real model halfSize and the speed limit uses the existing 3.1m/s²
// cautionary brake and 1.6m comfort margin. This is not a game traffic rule.
static float HPForecastDriveLimit(HWorld *world,HCar *player,HPatrol *route,float ordinaryGoal,
                                  NSString **responsible,NSUInteger *tested) {
    *responsible=nil;*tested=0;
    if(ordinaryGoal<.25f)return ordinaryGoal;
    float pace=fmaxf(1.f,fmaxf(player.speed,ordinaryGoal));
    // The projected sight covers the true constant-speed distance to the
    // normal stopping-distance frontier, plus ordinary reaction time.
    float horizon=fmaxf(2.5f,pace/(2.f*3.1f)+.9f);
    int count=MIN(HPForecastCapacity,1+(int)ceilf(horizon/HPForecastInterval));
    horizon=(count-1)*HPForecastInterval;
    HPForecastTrace driverTrace=HPBuildForecast(world,player,route,pace,world.playerBase,count);
    float best=ordinaryGoal,ownRadius=simd_length(player.model.halfSize);
    for(HCar *car in world.cars){
        if(car==player)continue;
        float otherPace=fabsf(car.speed)<.15f?0:car.speed;
        float reach=fabsf(otherPace)*horizon+ownRadius+simd_length(car.model.halfSize);
        // Guaranteed broad phase around the predicted own path. It does
        // not inspect any actor outside its physically reachable envelope.
        simd_float2 nearest=simd_clamp(car.position,driverTrace.low,driverTrace.high);
        if(simd_distance_squared(nearest,car.position)>reach*reach)continue;
        float level=[world.city surface:car.position from:car.travelHeight];
        HPForecastTrace other=HPBuildForecast(world,car,car.patrol,otherPace,level,count);
        (*tested)++;
        if(other.low.x>driverTrace.high.x+ownRadius+simd_length(car.model.halfSize)||
           other.high.x<driverTrace.low.x-ownRadius-simd_length(car.model.halfSize)||
           other.low.y>driverTrace.high.y+ownRadius+simd_length(car.model.halfSize)||
           other.high.y<driverTrace.low.y-ownRadius-simd_length(car.model.halfSize))continue;
        for(int i=0;i+1<count;i++){
            // Stop testing once this time sample is beyond the candidate
            // brake bound; subsequent samples cannot make it stricter.
            if(driverTrace.v[i].travelled-1.6f>=best*best/(2.f*3.1f))break;
            float earliest=INFINITY;
            for(int j=MAX(0,i-2);j<=MIN(count-2,i+2);j++){
                float t=HPSweptHullContact(driverTrace.v[i],driverTrace.v[i+1],player.model.halfSize,
                                          other.v[j],other.v[j+1],car.model.halfSize);
                earliest=fminf(earliest,t);
            }
            if(!isfinite(earliest))continue;
            float entry=driverTrace.v[i].travelled+earliest*(driverTrace.v[i+1].travelled-driverTrace.v[i].travelled);
            float limit=sqrtf(2.f*3.1f*fmaxf(0,entry-1.6f));
            if(limit<best){best=limit;*responsible=car.identifier;}
            break;
        }
    }
    return best;
}

@interface HRenderer (HPDeviceDiagnostic)
- (NSDictionary *)hpSelectedLODCounts;
@end
@interface HDeviceRoute:NSObject
+ (BOOL)requested;
+ (instancetype)open:(HWorld *)world;
- (BOOL)configure:(HWorld *)world;
@property(nonatomic,weak) HRenderer *renderView;
@property(nonatomic,readonly) NSInteger checkpointCount;
@property(nonatomic,readonly) double drivenMetres;
@property(nonatomic,readonly) BOOL arrived, finished;
- (HarborInput)controls;
- (void)frame;
@end
@implementation HDeviceRoute {
    HWorld *_world; HCar *_car; HPatrol *_route;
    NSTimeInterval _previous,_start,_lastSample;
    double _driven;simd_float2 _last;NSMutableData *_all,*_window;
    NSInteger _markers[4];int _reached;BOOL _done;double _progressSim;simd_float2 _progressAt;
    NSURL *_log;id<MTLDevice> _gpu;os_log_t _points;
    NSInteger _drawCaptureCheckpoint,_drawCaptureFrames;
    BOOL _drawCaptureAttempted,_drawCaptureActive;
    NSURL *_drawCaptureURL;
    NSUInteger _forecastCalls,_forecastLimited,_forecastActors; double _forecastMillis;
    NSString *_forecastActor;
}
- (void)write:(NSDictionary *)record {
    NSData *line=[NSJSONSerialization dataWithJSONObject:record options:0 error:NULL];
    if(!line)return;
    FILE *f=fopen(_log.fileSystemRepresentation,"ab");if(f){fwrite(line.bytes,1,line.length,f);fputc('\n',f);fclose(f);}
}
// Dedicated non-shipping bundle guard. CLI configure is only an explicit host fixture.
+ (BOOL)requested {
#if TARGET_OS_SIMULATOR || TARGET_OS_OSX
    return NO;
#else
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.corepunch.harbor.perfcheck"] &&
      [NSProcessInfo.processInfo.environment[@"HARBOR_DEVICE_DRIVE"] isEqualToString:@"1"];
#endif
}
+ (instancetype)open:(HWorld *)world {
    if(![self requested])return nil;
    NSBundle *bundle=NSBundle.mainBundle;
    NSString *revision=[bundle objectForInfoDictionaryKey:@"HarborProfileBuild"];
    NSString *mapReceipt=[bundle objectForInfoDictionaryKey:@"HarborProfileMapReceipt"];
    NSCharacterSet *invalid=[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
    if(revision.length!=40||mapReceipt.length!=64||[revision rangeOfCharacterFromSet:invalid].location!=NSNotFound||
       [mapReceipt rangeOfCharacterFromSet:invalid].location!=NSNotFound){
        NSLog(@"Harbor physical drive rejected missing exact reviewed build/map receipt.");return nil;
    }
    BOOL drawMode=NSProcessInfo.processInfo.environment[@"HARBOR_DEVICE_DRAW_CAPTURE"]!=nil;
    BOOL captureEnabled=[[bundle objectForInfoDictionaryKey:@"MetalCaptureEnabled"] boolValue];
    if(drawMode!=captureEnabled){NSLog(@"Harbor draw capture flag does not match signed QA bundle mode; refuse mixed timing/capture.");return nil;}
    HDeviceRoute *probe=[self new];
    if(![probe configure:world]){NSLog(@"Harbor physical drive rejected the route, spawn, or start parameters. No test running.");return nil;}
    return probe;
}
- (BOOL)configure:(HWorld *)w {
    if(!HPForecastGeometrySelfCheck())return NO;
    _world=w;_gpu=MTLCreateSystemDefaultDevice();if(!_gpu)return NO;_points=os_log_create("com.corepunch.harbor.perfcheck",OS_LOG_CATEGORY_POINTS_OF_INTEREST);
    NSString *hour=NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_HOUR"];
    if(![@[@"12",@"22"] containsObject:hour])return NO;
    _drawCaptureCheckpoint=-1;
    NSString *draw=NSProcessInfo.processInfo.environment[@"HARBOR_DEVICE_DRAW_CAPTURE"];
    if(draw){
        // Never run GPU capture inside the sustained timing pass or on a host fixture.
        if(![HDeviceRoute requested]||![@[@"0",@"1",@"2",@"3"] containsObject:draw])return NO;
        _drawCaptureCheckpoint=draw.integerValue;
    }
    // Select only forward stretches of actual through/journey trajectories. Anchor and seam
    // guards reject an incompatible map rather than silently profiling a different street.
    struct Span{NSInteger flow,lo,hi;simd_float2 start,end;} spans[]={
        {21,187,327,{-61.191,1.875},{638.666,1.857}},
        {127,133,175,{639.44,1.86},{654.63,-23.74}},
        {115,1,31,{654.69,-26.37},{652.05,-40.24}},
        {25,345,1268,{651.9,-41.018},{828.25,660.976}}
    };
    NSMutableArray *route=[NSMutableArray array];
    BOOL changedTransportSampling=NO;
    for(int k=0;k<4;k++){
        struct Span s=spans[k];if(s.flow>=w.city.flowCount)return NO;
        NSArray<NSValue *> *p=[w.city flowPoints:s.flow];
        float oldA=s.lo<p.count?simd_distance(HVec(p[s.lo]),s.start):INFINITY;
        float oldB=s.hi<p.count?simd_distance(HVec(p[s.hi]),s.end):INFINITY;
        BOOL oldSamples=oldA<=.15f && oldB<=.15f;
        printf("Original fixed geographic span %d flow %ld original samples %ld/%ld actual geographic errors %.4f/%.4fm.\n",k,(long)s.flow,(long)s.lo,(long)s.hi,oldA,oldB);fflush(stdout);
        NSArray<NSValue *> *slice=nil;
        if(oldSamples)slice=[p subarrayWithRange:NSMakeRange(s.lo,s.hi-s.lo+1)];
        else {
            // Only the specifically preserved East Local → Atlantic
            // itinerary is physically realigned. The three unrelated
            // original indexed spans remain strict byte-station fixtures.
            if(k!=3 || s.flow!=25)return NO;
            HPFixedAnchor a={.error=INFINITY},b={.error=INFINITY};
            BOOL anchoredStart=HPFindFixedAnchor(p,s.start,.15f,&a),anchoredEnd=HPFindFixedAnchor(p,s.end,.15f,&b);
            if(!anchoredStart||!anchoredEnd) {
                fprintf(stderr,"Reject fixed flow25 geographic anchors: old sampled errors %.4f/%.4f, continuous %.4f/%.4fm.\n",oldA,oldB,a.error,b.error);return NO;
            }
            if(fabs((b.station-a.station)-(s.hi-s.lo)*3.0)>35.)return NO;
            slice=HPFixedLaneSlice(p,a,b);
            if(!slice)return NO;
            changedTransportSampling=YES;
            printf("Fixed SAME flow25 geography: obsolete index deltas %.4f/%.4fm, actual segment %lu+%.4f/%lu+%.4f, cross-track %.4f/%.4fm, ordered length %.3fm.\n",oldA,oldB,(unsigned long)a.segment,a.fraction,(unsigned long)b.segment,b.fraction,a.error,b.error,b.station-a.station);
            fflush(stdout);
        }
        if(!slice || slice.count<2)return NO;
        if(route.count) {
            simd_float2 a=HVec(route.lastObject),b=HVec(slice.firstObject),f=simd_normalize(a-HVec(route[route.count-2])),n=simd_normalize(HVec(slice[1])-b);
            float run=simd_dot(b-a,f);if(run<.5f||run>4.5f||fabsf((b.x-a.x)*f.y-(b.y-a.y)*f.x)>.16f||simd_dot(n,f)<.99f)return NO;
        }
        [route addObjectsFromArray:slice];
    }
    // Same physical Ocean Drive lane change, starting at the same recorded
    // geographic station and using the same port-bound row/point identities.
    NSArray<NSValue *> *port=[w.city flowPoints:31]; if(port.count<=1067)return NO;
    if(simd_distance(HVec(port[721]),(simd_float2){824.75f,-377.285f})>.15f ||
       simd_distance(HVec(port[731]),(simd_float2){824.75f,-347.301f})>.15f ||
       simd_distance(HVec(port[1067]),(simd_float2){824.75f,660.154f})>.15f)return NO;
    NSMutableArray *conn=[NSMutableArray array];
    const simd_float2 mergeAt={828.25f,-380.014f};
    NSInteger entry=NSNotFound;
    if(!changedTransportSampling) {
        // Preserve the original exact sampled path when nothing changed.
        for(NSInteger j=0;j<route.count;j++){if(simd_distance(HVec(route[j]),mergeAt)<.12f){entry=j;break;}}
        if(entry==NSNotFound||entry+10>=route.count)return NO;
        for(int k=1;k<=10;k++) {
            simd_float2 main=HVec(route[entry+k]),outer=HVec(port[720+k]);
            if(fabsf(fabsf(outer.x-main.x)-3.50f)>.05f || fabsf(outer.y-main.y)>.6f) return NO;
            float u=k*.1f; [conn addObject:HBox(main+(outer-main)*(u*u*(3.f-2.f*u)))];
        }
        [route removeObjectsInRange:NSMakeRange(entry+1,route.count-entry-1)];
    } else {
        HPFixedAnchor m;
        if(!HPFindFixedAnchor(route,mergeAt,.12f,&m))return NO;
        double prior=m.station;float maxGap=0,maxError=0;
        for(int k=1;k<=10;k++) {
            simd_float2 outer=HVec(port[720+k]);HPFixedAnchor main;
            // Seek the main-lane point abreast of the STILL IDENTICAL fixed
            // port-lane point, not another lane or a nearby convenient vertex.
            if(!HPFindFixedAnchor(route,outer+(simd_float2){3.50f,0},.12f,&main))return NO;
            simd_float2 d=main.point-outer;
            float gap=fabsf(d.x-3.50f);
            simd_float2 mainDirection=simd_normalize(HVec(route[main.segment+1])-HVec(route[main.segment]));
            simd_float2 outerDirection=simd_normalize(HVec(port[721+k])-outer);
            if(gap>.05f||fabsf(d.y)>.6f||main.station-prior<2.4||main.station-prior>3.6||
               simd_dot(mainDirection,outerDirection)<.99f||mainDirection.y<.99f)return NO;
            maxGap=fmaxf(maxGap,gap);maxError=fmaxf(maxError,main.error);prior=main.station;
            float u=k*.1f;[conn addObject:HBox(main.point+(outer-main.point)*(u*u*(3.f-2.f*u)))];
        }
        if(prior-m.station<28.0||prior-m.station>32.0)return NO;
        printf("Fixed SAME Ocean Drive merge literal (%.3f,%.3f) actual error %.4fm; signed %.3fm along main lane, same port31 stations721..730, max 3.50m lane-gap error %.4fm, cross-track %.4fm.\n",mergeAt.x,mergeAt.y,m.error,prior-m.station,maxGap,maxError);
        fflush(stdout);
        [route removeObjectsInRange:NSMakeRange(m.segment+1,route.count-m.segment-1)];
        HPAppendRoutePoint(route,m.point);
    }
    [route addObjectsFromArray:conn];
    [route addObjectsFromArray:[port subarrayWithRange:NSMakeRange(731,1067-731+1)]];
    // First launch only: select the first clear point in the same downtown block.
    // Keep every traffic actor intact, rather than scattering a parked car or spawning into traffic.
    NSInteger clear=-1;for(NSInteger i=0;i<MIN((NSInteger)15,(NSInteger)route.count-1);i++){
        simd_float2 p=HVec(route[i]);BOOL free=YES;for(HCar *c in w.cars)if(simd_distance(c.position,p)<12){free=NO;break;}
        if(free)for(HPerson *person in w.npcs)if(simd_distance(person.position,p)<4){free=NO;break;}
        if(free){clear=i;break;}
    }
    if(clear<0)return NO;if(clear)[route removeObjectsInRange:NSMakeRange(0,clear)];
    const simd_float2 goals[]={{650,-530},{790,-972},{830,-150},{828.25,660.976}};NSInteger prior=0;
    for(int j=0;j<4;j++){float best=1e6;NSInteger pick=-1;
        for(NSInteger i=prior+1;i<route.count;i++){float d=simd_distance(HVec(route[i]),goals[j]);if(d<best){best=d;pick=i;}}
        if(best>9||pick<0)return NO;_markers[j]=pick;prior=pick;
    }
    _route=[HPatrol new];_route.route=route;_route.next=1;_route.flow=@0;_route.speed=17;
    simd_float2 pos=HVec(route.firstObject);float yaw=HBearing(HVec(route[1])-pos);
    HCarModel *model=nil;for(HCar *c in w.cars)if(!c.bus&&c.model){model=c.model;break;}
    if(!model || ![w.cars isKindOfClass:NSMutableArray.class])return NO;
    // Add a single dedicated player car to the existing fleet. Never use setCars:/setNpcs:,
    // which would switch the real streaming systems off.
    _car=[[HCar alloc]initWithID:@"device-profile-driver" position:pos yaw:yaw style:0 model:model];
    [(NSMutableArray *)w.cars addObject:_car];
    [[w valueForKey:@"persistent"] addObject:_car.identifier];
    [w.player enter:HActivityDriving vehicle:_car.identifier at:pos];w.cameraYaw=yaw;
    _progressAt=pos;_progressSim=w.elapsed;_last=pos;_start=_lastSample=CACurrentMediaTime();_all=[NSMutableData data];_window=[NSMutableData data];
    NSURL *dir=[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
#if TARGET_OS_OSX
    // Route verification under CLI has no physical-device data; keep this fixture ephemeral.
    dir=[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
#endif
    _log=[dir URLByAppendingPathComponent:[NSString stringWithFormat:@"harbor-%@-%@.jsonl",hour,NSUUID.UUID.UUIDString]];
#if TARGET_OS_IOS
    UIDevice.currentDevice.batteryMonitoringEnabled=YES;
#endif
    char machineName[128]={0};size_t len=sizeof(machineName);if(sysctlbyname("hw.machine",machineName,&len,NULL,0)!=0)strncpy(machineName,"unavailable",sizeof(machineName)-1);
    os_signpost_event_emit(_points,OS_SIGNPOST_ID_EXCLUSIVE,"Drive start","pid=%d hour=%ld",(int)getpid(),(long)hour.integerValue);
    [self write:@{@"event":@"start", @"wallEpochSec":@(NSDate.date.timeIntervalSince1970),@"pid":@((int)getpid()),@"machine":[NSString stringWithUTF8String:machineName]?:@"unknown",@"build":[NSBundle.mainBundle objectForInfoDictionaryKey:@"HarborProfileBuild"]?:@"fixture",@"bundle":NSBundle.mainBundle.bundleIdentifier?:@"host-fixture",
      @"mapReceipt":[NSBundle.mainBundle objectForInfoDictionaryKey:@"HarborProfileMapReceipt"]?:@"fixture",@"captureOnly":@(_drawCaptureCheckpoint>=0),
      @"runtime":NSProcessInfo.processInfo.environment[@"HARBOR_FIXTURE_ONLY"]?@"hosted route verification; not physical measurements":@"physical game callback; use Instruments for present/draw counters",
      @"route":@"Union-East Local-North Ridge Expressway-Atlantic Crossing-Ocean Drive-port",
      @"hour":hour,@"gpu":_gpu.name?:@"unknown",@"os":NSProcessInfo.processInfo.operatingSystemVersionString,
      @"fleetAtStart":@(w.cars.count),@"pedsAtStart":@(w.npcs.count),@"samples":@(route.count)}];
    NSLog(@"Harbor physical drive started, measurements in Documents/%@",_log.lastPathComponent);return YES;
}
- (HarborInput)controls {
    if(_done)return (HarborInput){0};
    float speed=_car.speed;simd_float2 pos=_car.position, aim=[_route lookAheadFrom:pos metres:fmaxf(5,2.1f+.58f*speed)];
    float error=HShortAngle(HBearing(aim-pos)-_car.yaw);
    float goal=fminf([_route safeSpeedFrom:pos brake:4],fmaxf(4,17-10*fabsf(error)));
    // The final section lies on a straight, surveyed 3m-sampled street.
    // Plan the stop before the last 3m segment; do not overshoot and U-turn.
    if(_route.next+32>=_route.route.count)goal=fminf(goal,sqrtf(5*fmaxf(0,simd_distance(pos,HVec(_route.route.lastObject))-2)));
    // A real player input fixture must not run into a stationary traffic
    // queue. Brake before the lead car/pedestrian; hands off both pedals at
    // a full stop (the production brake pedal also selects reverse).
    simd_float2 f=HForward(_car.yaw),r={-f.y,f.x};float myLevel=_world.playerBase;
    for(HCar *c in _world.cars) {
        if(c==_car)continue;simd_float2 d=c.position-pos;float forward=simd_dot(d,f),lateral=fabsf(simd_dot(d,r));
        if(forward<=0||forward>42||lateral>_car.model.halfSize.x+c.model.halfSize.x+.18f)continue;
        if(c.travelHeight && fabsf(c.travelHeight.floatValue-myLevel)>2.25f)continue;
        float contact=_car.model.halfSize.y+c.model.halfSize.y;
        float lead=fmaxf(0,simd_dot(HForward(c.yaw)*c.speed,f));
        float gap=fmaxf(0,forward-contact-1.6f);goal=fminf(goal,sqrtf(lead*lead+2.f*3.1f*gap));
    }
    for(HPerson *person in _world.npcs) {
        if(person.activity!=HActivityOnFoot)continue;simd_float2 d=person.position-pos;
        float forward=simd_dot(d,f);if(forward<=0||forward>28||fabsf(simd_dot(d,r))>_car.model.halfSize.x+.52f)continue;
        goal=fminf(goal,sqrtf(6.f*fmaxf(0,forward-_car.model.halfSize.y-1.4f)));
    }
    NSString *hazard=nil;NSUInteger checked=0;
    double forecastStart=CACurrentMediaTime();float ordinaryGoal=goal;
    goal=HPForecastDriveLimit(_world,_car,_route,goal,&hazard,&checked);
    _forecastMillis+=(CACurrentMediaTime()-forecastStart)*1000.;++_forecastCalls;_forecastActors+=checked;
    if(goal<ordinaryGoal-.05f){
        ++_forecastLimited;
        if(NSProcessInfo.processInfo.environment[@"HARBOR_FIXTURE_ONLY"]&&![hazard isEqualToString:_forecastActor])
            printf("PHYSICAL_DRIVER_FORECAST t=%.3f actor=%s ordinary=%.3f limited=%.3f speed=%.3f xy=(%.3f,%.3f) bodies=%lu\n",
                   _world.elapsed,hazard.UTF8String?:"-",ordinaryGoal,goal,speed,pos.x,pos.y,(unsigned long)checked);
        _forecastActor=hazard;
    }else _forecastActor=nil;
    float gas=HClamp((goal-speed)*.34f,0,1),brake=HClamp((speed-goal)*.48f,0,1);
    if(goal<.25f&&speed<.5f){gas=0;brake=0;}
    return (HarborInput){.move={HClamp(error*2.7f,-1,1),0},.gas=gas,.brake=brake};
}
- (NSInteger)checkpointCount {return _reached;}
- (double)drivenMetres {return _driven;}
- (BOOL)finished { return _done; }
- (BOOL)arrived { return _done && _reached==4 && simd_distance(_car.position,HVec(_route.route.lastObject))<4 && fabsf(_car.speed)<.5f;}
- (NSDictionary *)stats:(NSData *)data {
    NSMutableData *copy=[data mutableCopy];NSUInteger n=copy.length/sizeof(double);
    if(!n)return @{};double *a=copy.mutableBytes;qsort(a,n,sizeof(double),HPDoubleOrder);
    NSUInteger j=0;while(j<n&&a[j]<=50)j++;
    return @{@"n":@(n),@"p50ms":@(a[(NSUInteger)ceil(.5*n)-1]),@"p95ms":@(a[(NSUInteger)ceil(.95*n)-1]),@"maxms":@(a[n-1]),@"above50ms":@(n-j)};
}
- (void)finishDrawCapture {
    if(!_drawCaptureActive)return;
    [MTLCaptureManager.sharedCaptureManager stopCapture];_drawCaptureActive=NO;
    NSLog(@"Harbor draw capture completed at route checkpoint %ld: %@",(long)_drawCaptureCheckpoint,_drawCaptureURL.lastPathComponent);
    os_signpost_event_emit(_points,OS_SIGNPOST_ID_EXCLUSIVE,"Draw capture stopped","checkpoint=%ld",(long)_drawCaptureCheckpoint);
}
- (void)drawCaptureAtCheckpoint {
    if(_drawCaptureCheckpoint<0)return;
    if(_drawCaptureActive){if(++_drawCaptureFrames>=4)[self finishDrawCapture];return;}
    if(_drawCaptureAttempted||_reached!=_drawCaptureCheckpoint||_driven<80||_car.speed<2)return;
    _drawCaptureAttempted=YES;
    MTLCaptureManager *manager=MTLCaptureManager.sharedCaptureManager;
    if(manager.isCapturing||![manager supportsDestination:MTLCaptureDestinationGPUTraceDocument]){
        NSLog(@"Harbor draw capture unavailable on this device; no inferred draw counts.");return;
    }
    _drawCaptureURL=[[_log URLByDeletingLastPathComponent] URLByAppendingPathComponent:
          [NSString stringWithFormat:@"harbor-draw-%ld-%@.gputrace",(long)_drawCaptureCheckpoint,NSUUID.UUID.UUIDString]];
    MTLCaptureDescriptor *descriptor=[MTLCaptureDescriptor new];descriptor.captureObject=_gpu;
    descriptor.destination=MTLCaptureDestinationGPUTraceDocument;descriptor.outputURL=_drawCaptureURL;
    NSError *error=nil;
    _drawCaptureActive=[manager startCaptureWithDescriptor:descriptor error:&error];_drawCaptureFrames=0;
    if(!_drawCaptureActive){NSLog(@"Harbor draw capture rejected: %@",error.localizedDescription);return;}
    os_signpost_event_emit(_points,OS_SIGNPOST_ID_EXCLUSIVE,"Draw capture started","checkpoint=%ld",(long)_drawCaptureCheckpoint);
}
- (void)frame {
    if(_done)return;
    double now=CACurrentMediaTime();if(_previous){double ms=(now-_previous)*1000;[_all appendBytes:&ms length:sizeof(ms)];[_window appendBytes:&ms length:sizeof(ms)];
        if(ms>50)os_signpost_event_emit(_points,OS_SIGNPOST_ID_EXCLUSIVE,"Callback gap","ms=%.3f checkpoint=%d",ms,_reached);
    }
    _previous=now;float delta=simd_distance(_last,_car.position);_driven+=delta;_last=_car.position;
    if(simd_distance(_progressAt,_car.position)>1.f){_progressAt=_car.position;_progressSim=_world.elapsed;}
    while(_reached<4 && _route.next>=_markers[_reached]){
        ++_reached;os_signpost_event_emit(_points,OS_SIGNPOST_ID_EXCLUSIVE,"Route checkpoint","index=%d",_reached);
    }
    [self drawCaptureAtCheckpoint];
    BOOL end=_reached==4 && simd_distance(_car.position,HVec(_route.route.lastObject))<4 && fabsf(_car.speed)<.5f;
    NSString *status=(_world.currentCar!=_car)?@"lost-driver":(delta>10?@"discontinuity":(_world.elapsed-_progressSim>150?@"stalled":(now-_start>900?@"timeout":(end?@"arrived":nil))));
    if(now-_lastSample<5&&!status)return;
    int nearCars=0,nearPeds=0;for(HCar *c in _world.cars)nearCars+=simd_distance(c.position,_car.position)<80;
    for(HPerson *p in _world.npcs)nearPeds+=simd_distance(p.position,_car.position)<80;
    NSMutableDictionary *d=[@{@"event":status?:@"window",@"wallSec":@(now-_start),@"simSec":@(_world.elapsed),@"routeNext":@(_route.next),
      @"passed":@(_reached),@"drivenM":@(_driven),@"x":@(_car.position.x),@"z":@(_car.position.y),@"speed":@(_car.speed),@"damage":@(_car.damage),
      @"fleet":@(_world.cars.count),@"peds":@(_world.npcs.count),@"carsIn80m":@(nearCars),@"pedsIn80m":@(nearPeds),
      @"window": [self stats:_window],@"processPhysMiB":@(HPMem()),@"metalTotalAllocatedMiB":@(_gpu.currentAllocatedSize/1048576.),
      @"thermal":@(NSProcessInfo.processInfo.thermalState)} mutableCopy];
#if TARGET_OS_IOS
    d[@"batteryLevel"]=@(UIDevice.currentDevice.batteryLevel);d[@"batteryState"]=@(UIDevice.currentDevice.batteryState);
#endif
    d[@"selectedLOD"]=[_renderView hpSelectedLODCounts]?:@{};
    d[@"driverForecast"]=@{@"calls":@(_forecastCalls),@"limited":@(_forecastLimited),@"bodiesTested":@(_forecastActors),
                            @"totalElapsedMs":@(_forecastMillis),@"meanElapsedMs":@(_forecastCalls?_forecastMillis/_forecastCalls:0)};
    if(status&&NSProcessInfo.processInfo.environment[@"HARBOR_FIXTURE_ONLY"])
        printf("PHYSICAL_DRIVER_FORECAST_SUMMARY calls=%lu limited=%lu bodies=%lu meanElapsedMs=%.5f totalElapsedMs=%.3f\n",
               (unsigned long)_forecastCalls,(unsigned long)_forecastLimited,(unsigned long)_forecastActors,
               _forecastCalls?_forecastMillis/_forecastCalls:0,_forecastMillis);
    if(status){[self finishDrawCapture];os_signpost_event_emit(_points,OS_SIGNPOST_ID_EXCLUSIVE,"Drive stopped","checkpoint=%d",_reached);d[@"all"]=[self stats:_all];_done=YES;NSLog(@"Harbor physical drive %@ after %.1f m, see %@",status,_driven,_log.lastPathComponent);}
    [self write:d];_window.length=0;_lastSample=now;
}
@end
