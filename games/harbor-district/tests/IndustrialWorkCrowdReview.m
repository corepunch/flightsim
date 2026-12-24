#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// Genuine live industrial work-arrival study. The QA observer is across
// the carriageway, never inside the worker/freight route. No residents,
// routes, destinations or activation budgets are fabricated.
@interface HWalkAgenda (IndustrialWorkReview)
@property(nonatomic,readonly) NSInteger goal;
@property(nonatomic,readonly) HWalkNetwork *network;
@property(nonatomic,readonly) BOOL visiting,dwelling,trafficHolding;
@property(nonatomic,readonly) NSInteger current,lastNode,retreat,home,work;
@property(nonatomic,readonly) NSDictionary<NSNumber *,NSNumber *> *nodesAt;
@property(nonatomic,readonly) NSDictionary *gates;
@property(nonatomic,readonly) float blockedAge,trafficSince,trafficYieldUntil;
@property(nonatomic,readonly,weak) HPerson *yieldTo;
@end
@interface HWalkNetwork (IndustrialBlockerReview)
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
@end

static void Save(SCNRenderer *renderer,NSURL *file,float time,CGSize size) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck(png.length&&[png writeToURL:file atomically:YES]);
}

// Follow the exact runtime body blocker query in the direction the
// walker is currently trying to move. A positive blockedAge is not a
// static/vehicle collision; this exposes the actual chain of residents.
static void TraceBlockers(NSString *site,HPerson *person,float time) {
    NSMutableSet *seen=[NSMutableSet set];
    for(int depth=0;depth<6&&person.agenda&&person.patrol;++depth){
        HWalkAgenda *a=person.agenda;HPatrol *path=person.patrol;
        NSInteger index=a.retreat>=0?a.retreat:path.next;
        if(index<0||index>=(NSInteger)path.route.count)break;
        simd_float2 delta=HVec(path.route[index])-person.position;float remain=simd_length(delta);
        if(remain<.001f)break;
        simd_float2 next=person.position+delta/remain*fminf(remain,(a.retreat>=0?.85f:path.speed)/60.f);
        HPerson *other=[a.network blocker:person at:next];
        if(!other)break;
        HWalkAgenda *b=other.agenda;HPatrol *otherPath=other.patrol;
        simd_float2 otherNext=other.position;
        if(otherPath&&otherPath.next>=0&&otherPath.next<(NSInteger)otherPath.route.count)
            otherNext=HVec(otherPath.route[otherPath.next]);
        printf("WORKBLOCK %s t=%.3f chain=%d %s pos=(%.3f,%.3f) yaw=%.3f try=(%.3f,%.3f) retreat=%ld -> %s pos=(%.3f,%.3f) yaw=%.3f gap=%.3f speed=%.3f goal=%ld dest=%ld next=%ld/%lu nextPos=(%.3f,%.3f) retreat=%ld blockedAge=%.3f dwelling=%d visiting=%d waiting=%d gate=%d traffic=%d\n",
            site.UTF8String,time,depth,person.identifier.UTF8String,person.position.x,person.position.y,person.yaw,next.x,next.y,(long)a.retreat,
            other.identifier.UTF8String,other.position.x,other.position.y,other.yaw,simd_distance(person.position,other.position),other.speed,
            (long)b.goal,(long)b.destination,(long)otherPath.next,(unsigned long)otherPath.route.count,otherNext.x,otherNext.y,
            (long)b.retreat,b.blockedAge,b.dwelling,b.visiting,otherPath.waiting,otherPath.crossing!=nil,b.trafficHolding);
        if(a.retreat>=0&&a.retreat+1<(NSInteger)path.route.count){
            simd_float2 plus=HVec(path.route[a.retreat+1])-person.position;float gap=simd_length(plus);
            HPerson *forward=gap>.001f?[a.network blocker:person at:person.position+plus*(fminf(gap,.16f)/gap)]:nil;
            printf("WORKYIELD %s %.2fs %s backing into %s; beneficiary %s range %.3fm; original forward leg gap %.3fm blocker %s\n",site.UTF8String,time,person.identifier.UTF8String,other.identifier.UTF8String,a.yieldTo.identifier.UTF8String?:"-",a.yieldTo?simd_distance(a.yieldTo.position,person.position):-1,gap,forward.identifier.UTF8String?:"-");
        }
        if (depth<3 && ((int)lroundf(time)%20)==0){
            for(HPerson *walker in @[person,other]) {
                HPatrol *rp=walker.patrol;HWalkAgenda *wa=walker.agenda;
                for(NSInteger j=MAX(0,rp.next-2);j<MIN((NSInteger)rp.route.count,rp.next+5);j++) {
                    simd_float2 q=HVec(rp.route[j]);
                    printf("WORKEDGE %s %.1fs %s anchor%ld j%ld/%ld p%.2f,%.2f node%ld gate%d\n",site.UTF8String,time,walker.identifier.UTF8String,(long)wa.lastNode,(long)j,(long)rp.next,q.x,q.y,(long)(wa.nodesAt[@(j)]?wa.nodesAt[@(j)].integerValue:-1),(wa.gates[@(j)]!=nil));
                }
            }
        }
        if([seen containsObject:other.identifier])break;
        [seen addObject:person.identifier];person=other;
    }
    fflush(stdout);
}
// Diagnose actual targeter progress without changing world scheduling,
// population, route selection or the zero-dwell work arrival semantics.
static void Trace(NSString *site,HPerson *person,float time,simd_float2 target,NSString *event) {
    HWalkAgenda *a=person.agenda;HPatrol *path=person.patrol;
    float remaining=0;simd_float2 from=person.position,next=from;
    if(path&&path.next>=0&&path.next<(NSInteger)path.route.count)next=HVec(path.route[path.next]);
    for(NSInteger j=path.next;path&&j>=0&&j<(NSInteger)path.route.count;j++) {
        simd_float2 p=HVec(path.route[j]);remaining+=simd_distance(from,p);from=p;
    }
    printf("WORKTRACE %s %s %s t=%.3f goal=%ld dest=%ld trips=%lu pos=(%.3f,%.3f) dist=%.3f remaining=%.3f next=%ld/%lu nextPos=(%.3f,%.3f) speed=%.3f current=%ld lastNode=%ld home=%ld work=%ld dwelling=%d visiting=%d retreat=%ld blockedAge=%.3f yield=%s trafficHolding=%d trafficAge=%.3f waiting=%d gate=%d allows=%d\n",
       site.UTF8String,event.UTF8String,person.identifier.UTF8String,time,(long)a.goal,(long)a.destination,(unsigned long)a.completedTrips,
       person.position.x,person.position.y,simd_distance(person.position,target),remaining,(long)path.next,(unsigned long)path.route.count,
       next.x,next.y,person.speed,(long)a.current,(long)a.lastNode,(long)a.home,(long)a.work,a.dwelling,a.visiting,(long)a.retreat,
       a.blockedAge,a.yieldTo? a.yieldTo.identifier.UTF8String:"-",a.trafficHolding,time-a.trafficSince,path.waiting,path.crossing!=nil,
       path.crossing?[path.crossing allowsWalkingAt:time]:1);
    fflush(stdout);
    if(a.blockedAge>.5f||a.retreat>=0)TraceBlockers(site,person,time);
}
static void FixedCamera(HRenderer *view,NSString *site,simd_float2 target,LCCityMap *city) {
    // Measured dry ground/collision-clear eye on the same street. Render
    // only: do not move the observer or the residents. This avoids the
    // follow camera clipping into the observer's own head.
    simd_float3 eye;
    if([site isEqual:@"yard-01"])eye=(simd_float3){-776.204f,1.930f,681.499f};
    else if([site isEqual:@"yard-05"])eye=(simd_float3){-46.074f,1.930f,917.432f};
    else eye=(simd_float3){-473.547f,1.930f,632.391f};
    view.camera.simdPosition=eye;
    [view.camera simdLookAt:(simd_float3){target.x,[city surface:target from:nil]+1.2f,target.y}
                       up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
}

static void Observe(NSString *key,NSDictionary *visit,simd_float2 stance,simd_float2 fallback,NSURL *output) {
    HWorld *world=HTestWorld();world.checkpointingEnabled=NO;
    LCCityMap *city=(LCCityMap *)world.city;
    NSArray *xy=visit[@"point"];NSInteger goal=[visit[@"node"] integerValue];
    HCheck(xy.count==2&&goal>=0);
    simd_float2 target={[xy[0] floatValue],[xy[1] floatValue]};
    if([city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil])stance=fallback;
    HCheck(world.ambientPopulationEnabled&&simd_distance(stance,target)>12&&
           ![city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.cameraYaw=HBearing(target-stance);
    HRenderer *view=HTestRenderer(world);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
    CGSize size=CGSizeMake(1280,720);
    NSURL *file=[output URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"png"]];
    NSMutableSet<NSString *> *targeters=[NSMutableSet set],*arrivals=[NSMutableSet set],*visitors=[NSMutableSet set];
    NSUInteger peakTargeting=0,peakNearby=0,neighborhoodSum=0,samples=0;
    float firstArrival=-1,firstTarget=-1,bestNear=INFINITY,captureTime=0;
    NSInteger capturedArrival=-1,capturedHeading=-1,capturedNearby=-1;
    int lastView=0;float globalNearest=INFINITY,globalNearAt=-1;
    NSMutableSet<NSString *> *previousHeading=[NSMutableSet set];
    NSMutableDictionary<NSString *,NSNumber *> *nearestByResident=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *,NSNumber *> *initialTrips=[NSMutableDictionary dictionary];
    const int frames=300*60;
    for(int i=1;i<=frames;i++) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        NSUInteger heading=0,nearby=0,arrived=0;
        float nearest=INFINITY;
        NSMutableSet<NSString *> *nowHeading=[NSMutableSet set];
        NSMutableDictionary<NSString *,HPerson *> *activeTargets=[NSMutableDictionary dictionary];
        // A zero-dwell visit exists for only one simulation step; inspect
        // every tick, not once per rendered snapshot.
        for(HPerson *person in world.npcs) {
            if([targeters containsObject:person.identifier])activeTargets[person.identifier]=person;
            if(person.activity!=HActivityOnFoot)continue;
            if(simd_distance(person.position,target)<60)nearby++;
            HWalkAgenda *agenda=person.agenda;
            if(!agenda||agenda.destination!=HWalkWork||agenda.goal!=goal)continue;
            heading++;float distance=simd_distance(person.position,target);nearest=fminf(nearest,distance);
            BOOL first=![targeters containsObject:person.identifier];
            BOOL changed=![previousHeading containsObject:person.identifier];
            [targeters addObject:person.identifier];[nowHeading addObject:person.identifier];
            activeTargets[person.identifier]=person;
            if(firstTarget<0)firstTarget=world.elapsed;
            if(first)initialTrips[person.identifier]=@(agenda.completedTrips);
            float prior=nearestByResident[person.identifier]?nearestByResident[person.identifier].floatValue:INFINITY;
            if(distance<prior)nearestByResident[person.identifier]=@(distance);
            if(distance<globalNearest){globalNearest=distance;globalNearAt=world.elapsed;}
            if(first||changed||i%300==0||(distance<.10f&&prior>=.10f))
                Trace(key,person,world.elapsed,target,first?@"target":changed?@"retarget":distance<.10f?@"near-goal":@"sample");
            // A genuine logical resident at the actual goal with a newly
            // completed route. Authored zero dwell means we must never
            // mistake a through walker or a prolonged nearby idle for work.
            if(!agenda.visiting||!agenda.completedTrips||simd_distance(person.position,target)>.05f||
               agenda.dwellUntil>world.elapsed+.05f)continue;
            arrived++;[visitors addObject:person.identifier];
            [arrivals addObject:[NSString stringWithFormat:@"%@/%lu",person.identifier,(unsigned long)agenda.completedTrips]];
            if(firstArrival<0)firstArrival=world.elapsed;
            Trace(key,person,world.elapsed,target,@"arrived");
        }
        for(NSString *resident in previousHeading)if(![nowHeading containsObject:resident]) {
            HPerson *person=activeTargets[resident];
            if(person)Trace(key,person,world.elapsed,target,@"goal-changed");
            else {printf("WORKTRACE %s retired %s t=%.3f\n",key.UTF8String,resident.UTF8String,world.elapsed);fflush(stdout);}
        }
        previousHeading=nowHeading;
        if(i==180*60) {
            printf("WORKTRACE %s 180s checkpoint distinct targeters %lu actual arrivals %lu\n",key.UTF8String,(unsigned long)targeters.count,(unsigned long)arrivals.count);
            fflush(stdout);
        }
        peakTargeting=MAX(peakTargeting,heading);peakNearby=MAX(peakNearby,nearby);
        if(i%30==0){samples++;neighborhoodSum+=nearby;}
        // Capture the first genuine arrival if one occurs. Otherwise retain
        // a real approaching resident or the strongest visible ordinary
        // street moment, including an honest zero-arrival result.
        BOOL candidate=(arrived>0&&capturedArrival<1) ||
            (i>=1200&&capturedArrival<1&&heading>0&&nearest+2<bestNear) ||
            (i>=1200&&capturedArrival<1&&capturedHeading<=0&&heading==0&&(capturedNearby<0||(NSInteger)nearby>=capturedNearby+4));
        if(i%30==0||candidate) {
            [view updateWorld:world dt:(i-lastView)/60.f viewport:size];
            lastView=i;
        }
        if(candidate) {
            FixedCamera(view,key,target,city);
            Save(renderer,file,world.elapsed,size);captureTime=world.elapsed;capturedArrival=(NSInteger)arrived;
            capturedHeading=(NSInteger)heading;capturedNearby=(NSInteger)nearby;bestNear=nearest;
        }
    }
    HCheck(samples&&capturedArrival>=0);
    printf("Natural industrial %s: %lu distinct work targeters, %lu actual zero-dwell arrivals by %lu residents, peak simultaneous targeting %lu, nearby60 mean %.1f peak %lu, first target %.1fs, first arrival %.1fs, native capture %.1fs (arrival %ld, heading %ld, near %ld).\n",
           key.UTF8String,(unsigned long)targeters.count,(unsigned long)arrivals.count,(unsigned long)visitors.count,
           (unsigned long)peakTargeting,(double)neighborhoodSum/samples,(unsigned long)peakNearby,firstTarget,firstArrival,captureTime,
           (long)capturedArrival,(long)capturedHeading,(long)capturedNearby);
    printf("WORKTRACE %s closest %.3fm at %.3fs; targeters\n",key.UTF8String,globalNearest,globalNearAt);
    for(NSString *resident in targeters)
        printf("WORKTRACE %s resident %s closest %.3f initialTrips %lu\n",key.UTF8String,resident.UTF8String,
               nearestByResident[resident].floatValue,(unsigned long)initialTrips[resident].unsignedIntegerValue);
    fflush(stdout);
}

// Rendering eye only. Choose a close three-quarter street view with a true
// unobstructed ray through the live city. Never move the observer, worker,
// fleet, or crowd to produce the evidence.
static BOOL GateEventPose(HWorld *w,HPerson *worker,simd_float2 observer,simd_float4x4 *result) {
    id<HCity> city=w.city;simd_float2 t=worker.position,f=observer-t;
    if(simd_length(f)<.5f)return NO;
    f=simd_normalize(f);simd_float2 s={-f.y,f.x};float ground=[city surface:t from:nil];
    simd_float3 aim={t.x,ground+1.f,t.y};
    const float ranges[]={5.7f,7.3f,9.1f,11.8f};
    const float angles[]={.45f,-.45f,0,.8f,-.8f,1.25f,-1.25f,1.7f,-1.7f,2.1f,-2.1f,2.7f,-2.7f,3.141f};
    for(int j=0;j<4;++j)for(int i=0;i<14;++i){
        simd_float2 v=t+ranges[j]*(f*cosf(angles[i])+s*sinf(angles[i]));NSNumber *y=[city groundSurfaceAt:v];
        if(!y||fabsf(y.floatValue-ground)>.8f||simd_distance(v,observer)<2.2f)continue;
        simd_float3 eye={v.x,y.floatValue+1.85f,v.y};BOOL clear=YES;
        for(int z=0;z<=32&&clear;++z) {
            simd_float3 q=simd_mix(eye,aim,(float)z/32);NSNumber *base=[city groundSurfaceAt:q.xz];
            if(!base||[city blocks:q.xz radius:.17f altitude:q.y travelHeight:base]){clear=NO;break;}
            if(simd_distance(q.xz,observer)<.72f){clear=NO;break;}
            for(HPerson *b in w.npcs)if(b!=worker&&b.activity==HActivityOnFoot&&simd_distance(q.xz,b.position)<.63f){clear=NO;break;}
            for(HCar *c in w.cars)if([c bodyDistanceTo:q.xz]<.15f&&fabsf([city surface:c.position from:c.travelHeight]-base.floatValue)<2.f){clear=NO;break;}
        }
        if(!clear)continue;
        SCNNode *orientation=SCNNode.node;orientation.simdPosition=eye;
        [orientation simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];*result=orientation.simdTransform;
        printf("RENDER actual %s t%.2fs, eye %.3f %.3f %.3f target %.3f %.3f %.3f range %.2fm\n",worker.identifier.UTF8String,w.elapsed,eye.x,eye.y,eye.z,aim.x,aim.y,aim.z,simd_distance(eye,aim));return YES;
    }return NO;
}

static int SurveyGate(NSDictionary *sample,NSString *key,NSURL *out) {
    HWorld *world=HTestWorld();world.checkpointingEnabled=NO;id<HCity> city=world.city;
    NSDictionary *visit=sample[@"visit"];simd_float2 target;HCheck(HPoint(visit[@"point"],&target));
    simd_float2 eye={0};BOOL found=NO;
    for(NSArray *xy in sample[@"candidates"]){
        simd_float2 q;HCheck(HPoint(xy,&q));
        if(simd_distance(q,target)<18||[city blocks:q radius:.38f altitude:[city surface:q from:nil] travelHeight:nil])continue;
        eye=q;found=YES;break;
    }
    HCheck(found&&world.ambientPopulationEnabled);[world.player enter:HActivityOnFoot vehicle:nil at:eye];
    world.cameraYaw=HBearing(target-eye);NSInteger goal=[visit[@"node"] integerValue];
    NSMutableSet *targeters=[NSMutableSet set],*visitors=[NSMutableSet set],*trips=[NSMutableSet set];
    float first=-1,closest=INFINITY;int peak=0;BOOL captured=NO;
    for(int tick=0;tick<30*180;tick++) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];int nearby=0;
        for(HPerson *person in world.npcs){
            if(person.activity!=HActivityOnFoot)continue;float d=simd_distance(person.position,target);if(d<60)++nearby;
            HWalkAgenda *a=person.agenda;
            if(a&&tick%300==0&&[key isEqual:@"yard-11"]&&simd_distance_squared(person.position,(simd_float2){-111.5f,590.f})<50.f){
                HPatrol *rp=person.patrol;NSInteger j=rp.next;simd_float2 aim=(rp&&j>=0&&j<(NSInteger)rp.route.count)?HVec(rp.route[j]):person.position;
                printf("PINCH %.2f %s xy%.3f,%.3f speed%.2f goal%ld last%ld next%ld(%.3f,%.3f) wait%d crossing%d retreat%ld blocked%.2f dwell%d traffic%d yield%s\n",world.elapsed,person.identifier.UTF8String,person.position.x,person.position.y,person.speed,(long)a.goal,(long)a.lastNode,(long)j,aim.x,aim.y,rp.waiting,rp.crossing!=nil,(long)a.retreat,a.blockedAge,a.dwelling,a.trafficHolding,a.yieldTo.identifier.UTF8String?:"-");TraceBlockers(key,person,world.elapsed);
            }
            if(a&&tick%60==0)printf("WHO %.2f %s %.3f %.3f %ld %ld %ld %ld %ld %d %.2f\n",world.elapsed,person.identifier.UTF8String,person.position.x,person.position.y,(long)a.goal,(long)a.destination,(long)a.work,(long)a.home,(long)a.lastNode,a.dwelling,a.blockedAge);
            if(!a||a.goal!=goal||a.destination!=HWalkWork)continue;
            if(![targeters containsObject:person.identifier])printf("NEW-WORK %s %s %.2f home%ld work%ld\n",key.UTF8String,person.identifier.UTF8String,world.elapsed,(long)a.home,(long)a.work);
            if(a.visiting&&a.completedTrips&&d<=.05f&&a.dwellUntil<=world.elapsed+.05f&&![visitors containsObject:person.identifier])printf("REAL-WORK %s %s %.2f\n",key.UTF8String,person.identifier.UTF8String,world.elapsed);
            [targeters addObject:person.identifier];closest=fminf(closest,d);
            if(!a.visiting||!a.completedTrips||d>.05f||a.dwellUntil>world.elapsed+.05f)continue;
            [visitors addObject:person.identifier];[trips addObject:[NSString stringWithFormat:@"%@/%lu",person.identifier,(unsigned long)a.completedTrips]];
            if(first<0)first=world.elapsed;
            simd_float4x4 eventPose;
            if(!captured&&GateEventPose(world,person,eye,&eventPose)){
                HRenderer *view=HTestRenderer(world);[view updateWorld:world dt:1.f/30 viewport:CGSizeMake(960,540) cameraPose:&eventPose];
                id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
                SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
                Save(renderer,[out URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"png"]],world.elapsed,CGSizeMake(960,540));captured=YES;
            }
        }
        peak=MAX(peak,nearby);
    }
    printf("GATE %s 180s @30Hz; surveyed observer %.3f,%.3f; distinct targeters %lu, actual zero-dwell arrivals %lu by %lu residents; first %.2fs; closest %.3fm; nearby60 peak %d.\n",key.UTF8String,eye.x,eye.y,(unsigned long)targeters.count,(unsigned long)trips.count,(unsigned long)visitors.count,first,closest,peak);fflush(stdout);return 0;
}

int main(int argc,const char *argv[]) {@autoreleasepool {
    if(argc==5&&!strcmp(argv[1],"--survey-gate")){
        NSURL *spec=[NSURL fileURLWithPath:@(argv[2])];NSDictionary *samples=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:spec] options:0 error:NULL];HCheck(samples[@(argv[3])]);return SurveyGate(samples[@(argv[3])],@(argv[3]),[NSURL fileURLWithPath:@(argv[4]) isDirectory:YES]);
    }
    // Optional candidate layout lets the same observations be made on an
    // old cooked graph. Goal IDs are unchanged by this annotation pass.
    HCheck(argc==2||argc==3);
    NSURL *map=HTestCity().directory;
    NSURL *layoutFile=argc==3?[NSURL fileURLWithPath:@(argv[2])]:[map URLByAppendingPathComponent:@"layout.json"];
    NSData *raw=[NSData dataWithContentsOfURL:layoutFile];HCheck(raw);
    NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL];
    NSDictionary *yards=layout[@"industrialYards"];HCheck(yards);
    NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    // Existing ordinary PWN footway nodes on the opposite sidewalk;
    // prefer the outer shoulder where it fits, and retain the actual node as
    // collision-checked fallback. No observer stands at a work goal.
    NSArray *keys=@[@"yard-01",@"yard-05",@"plant-01"];
    simd_float2 stances[]={LC2(-778.35f,660.513f),LC2(-42.701f,916.5f),LC2(-470.126f,631.65f)};
    simd_float2 fallback[]={LC2(-779,660.513f),LC2(-42.701f,916.5f),LC2(-470.126f,631)};
    for(NSUInteger i=0;i<keys.count;++i) @autoreleasepool {
        NSDictionary *visit=yards[keys[i]][@"workVisit"];HCheck(visit);
        Observe(keys[i],visit,stances[i],fallback[i],output);
    }
    return 0;
}}
