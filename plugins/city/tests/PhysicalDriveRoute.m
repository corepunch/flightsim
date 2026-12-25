#import "Review.h"
#import "../../../games/harbor-district/tests/HDeviceDrive.h"
extern void HPRouteTraceSnapshot(BOOL active);
// Diagnostic selection is the actual stalled physical site; no source
// route, signal, actor or controller can be mutated by this receipt.
static const simd_float2 HPObservedNoonZebra={651.9f,-732.9f};
static simd_float2 HPJSONPoint2(NSArray *p){return (simd_float2){[p[0] floatValue],[p[1] floatValue]};}
static float HPPointSegmentGap(simd_float2 p,simd_float2 a,simd_float2 b){
    simd_float2 v=b-a;float l=simd_length_squared(v);
    return simd_distance(p,a+v*(l>.00001f?HClamp(simd_dot(p-a,v)/l,0,1):0));
}
static BOOL HPNearRawWalk(NSArray *walk,float radius){
    for(NSUInteger i=1;i<walk.count;i++)
        if(HPPointSegmentGap(HPObservedNoonZebra,HPJSONPoint2(walk[i-1]),HPJSONPoint2(walk[i]))<radius)return YES;
    return NO;
}
static NSDictionary *HPStopPoint(NSArray *path,float station){
    double prior=0;
    for(NSUInteger i=1;i<path.count;i++){
        simd_float2 a=HPJSONPoint2(path[i-1]),v=HPJSONPoint2(path[i])-a;float len=simd_length(v);
        if(len<=.001f)continue;
        if(station<=prior+len){
            float offset=HClamp(station-prior,0,len);simd_float2 q=a+v*(offset/len);
            return @{@"point":@[@(q.x),@(q.y)],@"segment":@(i-1),@"offset":@(offset),@"yaw":@(HBearing(v))};
        }
        prior+=len;
    }
    return nil;
}
static NSArray<NSNumber *> *HPInspectCookedNoonSignals(NSURL *dir,LCCityMap *city){
    NSDictionary *r=LCReadCityJSON(dir,@"routes.json",nil);
    NSArray *walks=r[@"walks"],*signals=r[@"signals"];
    NSMutableArray *flows=[r[@"flows"] mutableCopy];[flows addObjectsFromArray:r[@"vehicleTrips"][@"journeys"]?:@[]];[flows addObjectsFromArray:r[@"busServices"]?:@[]];
    NSMutableIndexSet *signedWalks=[NSMutableIndexSet indexSet];
    NSMutableArray *related=[NSMutableArray array];
    for(NSUInteger i=0;i<signals.count;i++){
        NSDictionary *s=signals[i];BOOL near=NO;NSMutableArray *matched=[NSMutableArray array];
        for(NSNumber *w in s[@"walks"]){NSUInteger j=w.unsignedIntegerValue;[signedWalks addIndex:j];if(j<walks.count&&HPNearRawWalk(walks[j],26.f))near=YES;}
        for(NSDictionary *h in s[@"heads"])if(simd_distance(HPObservedNoonZebra,HPJSONPoint2(h[@"point"]))<34.f)near=YES;
        for(NSDictionary *stop in s[@"stops"]){
            NSUInteger f=[stop[@"flow"] unsignedIntegerValue];if(f>=flows.count)continue;
            NSDictionary *p=HPStopPoint(flows[f][@"points"],[stop[@"at"] floatValue]);if(!p)continue;
            if(simd_distance(HPObservedNoonZebra,HPJSONPoint2(p[@"point"]))<40.f){
                near=YES;NSMutableDictionary *row=[stop mutableCopy];[row addEntriesFromDictionary:p];row[@"flowName"]=flows[f][@"name"]?:@"-";[matched addObject:row];
            }
        }
        if(!near)continue;
        LCSignalCycle cycle=[city signalCycle:i];[related addObject:@(i)];
        NSMutableArray *paths=[NSMutableArray array];
        for(NSNumber *w in s[@"walks"]){NSUInteger j=w.unsignedIntegerValue;if(j<walks.count)[paths addObject:@{@"id":w,@"points":walks[j]}];}
        NSDictionary *receipt=@{@"signal":@(i),@"stages":@(cycle.stages),@"offset":@(cycle.offset),@"clearance":@(cycle.clearance),@"heads":s[@"heads"],@"walks":paths,@"nearStops":matched};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:receipt options:0 error:nil];NSString *line=[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding];
        printf("ACTUAL_NOON_SIGNALS %s\n",line.UTF8String?:"-");
    }
    for(NSUInteger i=0;i<walks.count;i++)if(![signedWalks containsIndex:i]&&HPNearRawWalk(walks[i],3.0f)){
        NSDictionary *receipt=@{@"id":@(i),@"points":walks[i]};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:receipt options:0 error:nil];NSString *line=[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding];
        printf("ACTUAL_NOON_UNSIGNALED_WALK %s\n",line.UTF8String?:"-");
    }
    fflush(stdout);return related;
}
static void HPInspectSignalAspects(LCCityMap *city,NSArray<NSNumber *> *signals,float time){
    for(NSNumber *i in signals){
        LCSignalCycle cycle=[city signalCycle:i.integerValue];
        printf("ACTUAL_NOON_SIGNAL_PHASE t=%.3f index=%ld walk=%ld",time,(long)i.integerValue,(long)LCSignalAspectAt(cycle,-1,time));
        for(NSInteger j=0;j<cycle.stages;j++)printf(" stage%ld=%ld",(long)j,(long)LCSignalAspectAt(cycle,j,time));
        printf("\n");
    }
}

// Host-only read-only evidence: use the real world's exact collision-level
// predicates, never a new traffic rule, route, extra actor, or teleport.
@interface HWorld (HPNoonStallDiagnostic)
- (BOOL)carSharesPlayerLevel:(HCar *)car;
- (BOOL)personSharesPlayerLevel:(HPerson *)person;
@end
static void HPNoonStallSnapshot(HWorld *world,HarborInput input,float t) {
    HCar *player=world.currentCar;if(!player)return;
    simd_float2 f=HForward(player.yaw),r={-f.y,f.x};float level=world.playerBase;
    printf("STALL_DIAG t=%.1f player=(%.3f,%.3f) base=%.3f yaw=%.4f speed=%.3f gas=%.4f brake=%.4f steer=%.4f half=(%.3f,%.3f)\n",
        t,player.position.x,player.position.y,level,player.yaw,player.speed,input.gas,input.brake,input.move.x,player.model.halfSize.x,player.model.halfSize.y);
    for(HCar *c in world.cars){
        if(c==player)continue;simd_float2 d=c.position-player.position;float ahead=simd_dot(d,f),side=simd_dot(d,r);
        if(ahead< -12||ahead>70||fabsf(side)>8)continue;
        BOOL seen=ahead>0&&ahead<=42&&fabsf(side)<=player.model.halfSize.x+c.model.halfSize.x+.18f&&
            (!c.travelHeight||fabsf(c.travelHeight.floatValue-level)<=2.25f);
        float carLevel=[world.city surface:c.position from:c.travelHeight];BOOL same=[world carSharesPlayerLevel:c];
        float lead=fmaxf(0,simd_dot(HForward(c.yaw)*c.speed,f));float gap=fmaxf(0,ahead-player.model.halfSize.y-c.model.halfSize.y-1.6f);
        float limit=sqrtf(lead*lead+2.f*3.1f*gap);
        printf("STALL_CAR id=%s xy=(%.3f,%.3f) dy=%.3f ahead=%.3f side=%.3f speed=%.3f headingDot=%.3f flow=%ld next=%ld waiting=%d yielding=%d dwell=%.2f bus=%s busNext=%ld busDwell=%.2f controller=%d physicalSameLevel=%d candidateLimit=%.3f\n",
            c.identifier.UTF8String?:"-",c.position.x,c.position.y,carLevel-level,ahead,side,c.speed,simd_dot(HForward(c.yaw),f),(long)(c.flow?c.flow.integerValue:-1),(long)c.patrol.next,c.patrol.waiting,c.patrol.yielding,c.patrol.dwellUntil,
            c.bus.serviceNumber.UTF8String?:"-",(long)c.bus.next,c.bus.dwell,seen,same,limit);
    }
    for(HPerson *person in world.npcs){
        if(person.activity!=HActivityOnFoot)continue;simd_float2 d=person.position-player.position;float ahead=simd_dot(d,f),side=simd_dot(d,r);
        if(ahead<=0||ahead>35||fabsf(side)>4)continue;
        BOOL seen=ahead<=28&&fabsf(side)<=player.model.halfSize.x+.52f;
        float pedLevel=[world.city bed:person.position];float limit=sqrtf(6.f*fmaxf(0,ahead-player.model.halfSize.y-1.4f));
        printf("STALL_PED id=%s xy=(%.3f,%.3f) dy=%.3f ahead=%.3f side=%.3f speed=%.3f transit=%d reaction=%ld controller=%d physicalSameLevel=%d candidateLimit=%.3f\n",
            person.identifier.UTF8String?:"-",person.position.x,person.position.y,pedLevel-level,ahead,side,person.speed,person.transitPilot,(long)person.reaction,seen,[world personSharesPlayerLevel:person],limit);
    }
    fflush(stdout);
}
// Isolated verification only: prove that the *actual* player car can traverse the track with
// the unmodified normal population. These fixed-step values are never physical performance data.
int main(int argc,char **argv){
 @autoreleasepool {
    if(argc!=2)return 2;
    // Match actual normal HSession startup, including current service-response role setup.
    NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]
        content:nil deferTraffic:YES error:&error];
    if(!world){NSLog(@"Cannot load survey: %@",error);return 2;}
    if([world.city respondsToSelector:@selector(serviceBays)]&&world.city.serviceBays.count)
        [world enableServiceResponsePilot];
    if(![world startTraffic:&error]){NSLog(@"Cannot start full traffic: %@",error);return 2;}
    // Match the exact scheduled-service HSession startup, not a cheaper fleet.
    [world startScheduledPassengers];
    HDeviceRoute *test=[HDeviceRoute new];
    if(![test configure:world]){fprintf(stderr,"Travel setup/anchor/clearance rejected.\n");return 2;}
    NSArray<NSNumber *> *siteSignals=HPInspectCookedNoonSignals([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],(LCCityMap *)world.city);
    NSUInteger cars=world.cars.count,people=world.npcs.count;unsigned last=0;
    if(cars<=1||!people){fprintf(stderr,"Missing ordinary population at route start.\n");return 2;}
    for(int tick=0;tick<60*900;tick++) @autoreleasepool {
      [test frame];HarborInput input=[test controls];
      if(tick%300==0 && test.checkpointCount==1 && fabsf(world.currentCar.speed)<.25f)
          HPNoonStallSnapshot(world,input,tick/60.f);
      // Actual first/second impact vicinity from independently observed
      // identical noon/night runs; visibility only, never input changes.
      simd_float2 p=world.currentCar.position;
      BOOL nearPriorImpact=simd_distance(p,(simd_float2){834.72f,-471.46f})<55.f||simd_distance(p,(simd_float2){825.0f,298.0f})<55.f;
      if(nearPriorImpact&&tick%30==0)HPNoonStallSnapshot(world,input,tick/60.f);
      uint32_t previousDamage=world.currentCar.damage;
      BOOL nearNoon=test.checkpointCount==1&&simd_distance(world.currentCar.position,HPObservedNoonZebra)<42.f;
      BOOL trace=nearNoon&&((fabsf(world.currentCar.speed)<.25f)?tick%300==0:tick%30==0);
      if(trace){HPNoonStallSnapshot(world,input,tick/60.f);HPInspectSignalAspects((LCCityMap *)world.city,siteSignals,world.elapsed);}
      HPRouteTraceSnapshot(trace);
      [world tick:input dt:1.f/60 aspect:16.f/9];
      HPRouteTraceSnapshot(NO);
      if(previousDamage!=world.currentCar.damage){
          printf("ACTUAL_DRIVER_DAMAGE tick=%d t=%.4f old=%u new=%u prior=(%.4f,%.4f) now=(%.4f,%.4f)\n",
                 tick,tick/60.f,previousDamage,world.currentCar.damage,p.x,p.y,world.currentCar.position.x,world.currentCar.position.y);
          HPNoonStallSnapshot(world,input,tick/60.f);
      }
      if(tick%300==0 || test.checkpointCount!=last){
         printf("native-input-route t=%.1f passed=%ld xy=(%.2f,%.2f) drivenM=%.1f speed=%.1f vehicles=%lu peds=%lu damage=%u\n",
         tick/60.,(long)test.checkpointCount,world.player.position.x,world.player.position.y,test.drivenMetres,world.currentCar.speed,(unsigned long)world.cars.count,(unsigned long)world.npcs.count,world.currentCar.damage);fflush(stdout);
         if(world.cars.count<=1||!world.npcs.count){fprintf(stderr,"Missing ordinary population during route.\n");return 1;}
      }
      last=(unsigned)test.checkpointCount;
      if(test.arrived && !world.currentCar.damage){
         if(!(test.drivenMetres>=3200&&test.drivenMetres<=3890)){fprintf(stderr,"Unexpected route distance %.1f m.\n",test.drivenMetres);return 1;}
         printf("PASS: all four checkpoints; driven %.1f m; stopped at %.2f m/s; zero damage; start fleet/peds %lu/%lu. Not physical FPS.\n",test.drivenMetres,world.currentCar.speed,(unsigned long)cars,(unsigned long)people);return 0;
      }
      if(test.finished)break;
    }
    fprintf(stderr,"Route could not be completed with traffic; not accepting this measurement.\n");return 1;
 }
}
