#import "Review.h"
#import "../../../games/harbor-district/tests/HDeviceDrive.h"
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
// Read actual native flow indexing and physical anchor coordinates from
// the exact candidate map. No source path, controller or actor changes.
static void HPAnchorTrace(HWorld *w) {
    struct Span{NSInteger flow,lo,hi;simd_float2 start,end;} spans[]={
        {21,187,327,{-61.191,1.875},{638.666,1.857}},
        {127,133,175,{639.44,1.86},{654.63,-23.74}},
        {115,1,31,{654.69,-26.37},{652.05,-40.24}},
        {25,345,1268,{651.9,-41.018},{828.25,660.976}}
    };
    printf("ACTUAL_FLOW_COUNT %ld\n",(long)w.city.flowCount);
    for(int k=0;k<4;++k){
        struct Span s=spans[k];NSArray *p=s.flow<w.city.flowCount?[w.city flowPoints:s.flow]:nil;
        if(p.count>(NSUInteger)s.hi){
            simd_float2 a=HVec(p[s.lo]),b=HVec(p[s.hi]);
            printf("EXPECTED_SLOT span=%d flow=%ld indices=%ld,%ld endpoints=(%.4f,%.4f),(%.4f,%.4f) delta=(%.5f,%.5f) points=%lu\n",k,(long)s.flow,(long)s.lo,(long)s.hi,a.x,a.y,b.x,b.y,simd_distance(a,s.start),simd_distance(b,s.end),(unsigned long)p.count);
        }else printf("EXPECTED_SLOT span=%d flow=%ld rejected count=%lu\n",k,(long)s.flow,(unsigned long)p.count);
        for(NSInteger f=0;f<w.city.flowCount;++f){
            NSArray *q=[w.city flowPoints:f];float da=INFINITY,db=INFINITY;NSInteger lo=-1,hi=-1;
            for(NSInteger j=0;j<(NSInteger)q.count;++j){
                simd_float2 pt=HVec(q[j]);float a=simd_distance(pt,s.start),b=simd_distance(pt,s.end);
                if(a<da){da=a;lo=j;}if(b<db){db=b;hi=j;}
            }
            if(f==s.flow||(da<3&&db<3&&lo<hi))
                printf("ACTUAL_ANCHOR_MATCH span=%d flow=%ld lo=%ld hi=%ld distances=%.5f,%.5f exactOrdered=%d\n",k,(long)f,(long)lo,(long)hi,da,db,da<=.15f&&db<=.15f&&lo<hi);
        }
    }
    NSArray *port=w.city.flowCount>31?[w.city flowPoints:31]:nil;
    if(port.count>1067)printf("PORT_ACTUAL_31 index721=(%.4f,%.4f), index731=(%.4f,%.4f), index1067=(%.4f,%.4f)\n",HVec(port[721]).x,HVec(port[721]).y,HVec(port[731]).x,HVec(port[731]).y,HVec(port[1067]).x,HVec(port[1067]).y);
    if(w.city.flowCount>21){
        NSArray *q=[w.city flowPoints:21];
        for(NSInteger j=187;j<202&&j<(NSInteger)q.count;++j){
            simd_float2 pt=HVec(q[j]);float car=INFINITY,ped=INFINITY;
            for(HCar *c in w.cars)car=fminf(car,simd_distance(c.position,pt));
            for(HPerson *person in w.npcs)ped=fminf(ped,simd_distance(person.position,pt));
            printf("ORIGINAL_SPAWN_CANDIDATE index=%ld xy=(%.3f,%.3f) nearestCar=%.3f nearestPed=%.3f originalClear=%d\n",(long)j,pt.x,pt.y,car,ped,car>=12&&ped>=4);
        }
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
    HPAnchorTrace(world);
    HDeviceRoute *test=[HDeviceRoute new];
    if(![test configure:world]){fprintf(stderr,"Travel setup/anchor/clearance rejected.\n");return 2;}
    NSUInteger cars=world.cars.count,people=world.npcs.count;unsigned last=0;
    if(cars<=1||!people){fprintf(stderr,"Missing ordinary population at route start.\n");return 2;}
    for(int tick=0;tick<60*900;tick++) @autoreleasepool {
      [test frame];HarborInput input=[test controls];
      if(tick%300==0 && test.checkpointCount==1 && fabsf(world.currentCar.speed)<.25f)
          HPNoonStallSnapshot(world,input,tick/60.f);
      [world tick:input dt:1.f/60 aspect:16.f/9];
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
