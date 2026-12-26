#import "Checks.h"
#import "Common.h"
#import <objc/runtime.h>
@interface HWalkAgenda (PassiveFootTraffic)
@property(nonatomic,readonly) NSInteger goal,current,lastNode,work,home,retreat;
@property(nonatomic,readonly) BOOL visiting,dwelling;
@property(nonatomic,readonly) float blockedAge,pedestrianRetryAt;
@property(nonatomic,readonly) NSDictionary<NSNumber *,id<HSignal>> *gates;
@property(nonatomic,readonly) HPerson *yieldTo;
@property(nonatomic,readonly) NSDictionary *nodesAt;
@end
@interface HWalkNetwork (PassiveExactBodies)
- (nullable HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
@end
// Passive review-only tracing. Eligibility is read before the real call,
// grant from the real per-actor cooldown after it; only the stock branch
// has a city-wide timestamp. Thread CPU time excludes time descheduled.
#include <time.h>
static BOOL (*OriginalBypass)(id,SEL,HWalkAgenda*,HPerson*,float);
static BOOL (*OriginalBypassDT)(id,SEL,HWalkAgenda*,HPerson*,float,float);
static BOOL HasGlobalBypass;
static double CPUTime(void){
    struct timespec t={0};HCheck(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t)==0);
    return (double)t.tv_sec+(double)t.tv_nsec*1e-9;
}
static NSUInteger Calls,Grants,Denials;static double TotalCPU,GrantCPU,DenialCPU;
typedef struct {float global,retry;NSInteger next;BOOL eligible;} BypassState;
static BypassState ObserveStart(id net,HWalkAgenda*a,HPerson*p,float time){
    HPatrol *path=p.patrol;NSInteger next=path.next;float retry=a.pedestrianRetryAt;
    BOOL eligible=time>=retry&&path&&!path.waiting&&!path.crossing&&!a.dwelling&&next>=1&&next<(NSInteger)path.route.count;
    return (BypassState){HasGlobalBypass?[[net valueForKey:@"nextPedestrianBypass"] floatValue]:-1, retry,next,eligible};
}
static void RecordBypass(id net,HWalkAgenda *a,HPerson *p,float time,BypassState pre,BOOL result,double cost){
    float after=HasGlobalBypass?[[net valueForKey:@"nextPedestrianBypass"] floatValue]:-1;
    BOOL granted=a.pedestrianRetryAt>pre.retry+.0001f;
    Calls++;TotalCPU+=cost;
    if(granted){Grants++;GrantCPU+=cost;}
    else if(pre.eligible){Denials++;DenialCPU+=cost;}
    simd_float2 v=p.position;int site=fabsf(v.y+140.9f)<4.0f?0:fabsf(v.y+11.1f)<4.0f?1:-1;
    if(v.x<814.0f||v.x>846.0f)site=-1;
    if(result&&site>=0&&p.patrol.route.count>0){
        NSUInteger n=p.patrol.route.count;simd_float2 v1=HVec(p.patrol.route[MIN((NSUInteger)1,n-1)]),v2=HVec(p.patrol.route[MIN((NSUInteger)2,n-1)]);
        printf("J\t%.3f\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%lu\t%ld\n",time,site,p.identifier.UTF8String,v.x,v.y,v1.x,v1.y,v2.x,v2.y,(unsigned long)n,(long)a.retreat);
    }
    if(granted||pre.eligible)
        printf("R\t%.3f\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%d\t%d\t%ld\t%ld\n",
               time,site,p.identifier.UTF8String,v.x,v.y,pre.global,after,pre.retry,granted,result,(long)pre.next,(long)p.patrol.next);
}
static BOOL ObserveBypass(id net,SEL command,HWalkAgenda *a,HPerson *p,float time){
    BypassState pre=ObserveStart(net,a,p,time);double begin=CPUTime();
    BOOL result=OriginalBypass(net,command,a,p,time);double cost=CPUTime()-begin;RecordBypass(net,a,p,time,pre,result,cost);return result;
}
static BOOL ObserveBypassDT(id net,SEL command,HWalkAgenda *a,HPerson *p,float time,float dt){
    BypassState pre=ObserveStart(net,a,p,time);double begin=CPUTime();
    BOOL result=OriginalBypassDT(net,command,a,p,time,dt);double cost=CPUTime()-begin;RecordBypass(net,a,p,time,pre,result,cost);return result;
}
static int ReviewTick;
static BOOL (*OriginalRoomRetreat)(id,SEL,HWalkAgenda *,HPerson *,HPerson *,simd_float2,NSInteger,BOOL);
static BOOL ObserveRoomRetreat(id net,SEL command,HWalkAgenda *agenda,HPerson *person,HPerson *leader,
                               simd_float2 shoulder,NSInteger resume,BOOL direct) {
    HPatrol *path=person.patrol;
    NSInteger gate=resume;
    while(gate<(NSInteger)path.route.count&&!agenda.gates[@(gate)])++gate;
    simd_float2 origin=person.position;
    BOOL signedMouth=gate>0&&gate<(NSInteger)path.route.count&&
        simd_distance_squared(origin,HVec(path.route[gate-1]))<=2.35f*2.35f;
    simd_float2 start=signedMouth?HVec(path.route[gate-1]):origin;
    NSInteger leaderRetreat=leader.agenda.retreat;
    BOOL success=OriginalRoomRetreat(net,command,agenda,person,leader,shoulder,resume,direct);
    if(success&&signedMouth)
        printf("ROOMSHOULDER\t%d\t%s\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%ld\t%d\t%ld\n",
               ReviewTick,person.identifier.UTF8String,leader.identifier.UTF8String,
               origin.x,origin.y,shoulder.x,shoulder.y,start.x,start.y,(long)gate,direct,(long)leaderRetreat);
    return success;
}
static void InstallPassiveRoomTrace(void) {
    Method method=class_getInstanceMethod(HWalkNetwork.class,NSSelectorFromString(@"beginLandingRetreat:person:leader:target:resume:direct:"));
    HCheck(method);
    OriginalRoomRetreat=(BOOL (*)(id,SEL,HWalkAgenda *,HPerson *,HPerson *,simd_float2,NSInteger,BOOL))method_getImplementation(method);
    method_setImplementation(method,(IMP)ObserveRoomRetreat);
}
static void InstallPassiveBypassTrace(void){
    HasGlobalBypass=class_getInstanceVariable(HWalkNetwork.class,"_nextPedestrianBypass")!=NULL;
    Method m=class_getInstanceMethod(HWalkNetwork.class,NSSelectorFromString(@"passBlockage:person:time:dt:"));
    if(m){OriginalBypassDT=(BOOL (*)(id,SEL,HWalkAgenda*,HPerson*,float,float))method_getImplementation(m);method_setImplementation(m,(IMP)ObserveBypassDT);return;}
    m=class_getInstanceMethod(HWalkNetwork.class,NSSelectorFromString(@"passBlockage:person:time:"));HCheck(m);
    OriginalBypass=(BOOL (*)(id,SEL,HWalkAgenda*,HPerson*,float))method_getImplementation(m);method_setImplementation(m,(IMP)ObserveBypass);
}
int main(int argc,char **argv){@autoreleasepool{
 HCheck(argc==2);FSSetGame(@"HarborDistrict");InstallPassiveBypassTrace();InstallPassiveRoomTrace();
 HTestAcquireReviewSlot();
 NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
 __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initSimulationWithMapDirectory:map];
 HWorld *w=session.world;HCheck(w.ambientPopulationEnabled);w.checkpointingEnabled=NO;
 HWalkNetwork *live=[w valueForKey:@"walkNetwork"];HCheck(live);
 NSMutableDictionary<NSString *,NSArray *> *lastRoutes=[NSMutableDictionary dictionary];
 [w.player enter:HActivityOnFoot vehicle:nil at:(simd_float2){841,-108.222}];
 // Fixed, unobtrusive observer. The two measured real zebra centerlines and graph
 // endpoints are the same in both map packs; never force an assignment or position.
 for(int tick=0;tick<=460*60;tick++)@autoreleasepool{
  ReviewTick=tick;
  if(tick)[w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
  if(tick%15)continue;
  for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&p.agenda){
   HWalkAgenda *a=p.agenda;simd_float2 v=p.position;int site=fabsf(v.y+140.9f)<3.05f?0:fabsf(v.y+11.1f)<3.05f?1:-1;
   if(v.x<814.95f||v.x>845.05f)site=-1;
   BOOL original=[p.identifier isEqual:@"resident-41280"];if(site<0&&!original)continue;
   printf("P\t%d\t%d\t%s\t%.3f\t%.3f\t%ld\t%ld\t%ld\t%d\t%.3f\t%.2f\t%ld\t%ld\t%ld\n",tick,site,p.identifier.UTF8String,v.x,v.y,(long)a.goal,(long)a.lastNode,(long)a.destination,a.dwelling,p.speed,a.blockedAge,(long)a.retreat,(long)a.home,(long)a.work);
   if(site>=0&&a.retreat>=0&&p.patrol&&a.retreat<(NSInteger)p.patrol.route.count&&a.yieldTo){
      simd_float2 q=HVec(p.patrol.route[a.retreat]);
      printf("Y\t%d\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%s\t%ld\n",tick,site,p.identifier.UTF8String,v.x,v.y,q.x,q.y,a.yieldTo.identifier.UTF8String,(long)a.retreat);
   }
   if(site>=0&&p.patrol&&!a.dwelling&&tick%60==0){
      HPatrol *path=p.patrol;float center=site==0?-140.9f:-11.1f;
      for(NSNumber *k in a.gates){
          NSInteger ix=k.integerValue;if(ix<1||ix>=(NSInteger)path.route.count)continue;
          simd_float2 start=HVec(path.route[ix-1]),next=HVec(path.route[ix]);
          if(fminf(fabsf(start.x-818),fabsf(start.x-842))>1.5f||fabsf(start.y-center)>1.1f||fabsf(next.x-start.x)<.2f||fabsf(next.y-start.y)>.12f)continue;
          if(ix<path.next-18||ix>path.next+18)continue;
          printf("L\t%d\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%ld\t%ld\t%d\n",tick,site,p.identifier.UTF8String,v.x,v.y,start.x,start.y,next.x,next.y,(long)ix,(long)path.next,path.waiting);
      }
   }
   if(site>=0&&p.patrol&&!a.dwelling&&a.blockedAge>.85f&&p.patrol.next<p.patrol.route.count&&tick%60==0){
      HPatrol *path=p.patrol;NSInteger target=a.retreat>=0?a.retreat:path.next;
      simd_float2 aim=HVec(path.route[target]),d=aim-v;float len=simd_length(d);
      simd_float2 q=len>.001?v+d/len*fminf(len,(a.retreat>=0?.85f:path.speed)/60):v;
      HPerson *blocker=[live blocker:p at:q];float best=blocker?simd_distance_squared(blocker.position,q):.64f*.64f;
      NSArray *old=lastRoutes[p.identifier];
      if(old.firstObject!=path.route||[old.lastObject integerValue]!=path.next){lastRoutes[p.identifier]=@[path.route,@(path.next)];
        printf("KNOT ROUTE %d %d %s last%ld next%ld",tick,site,p.identifier.UTF8String,(long)a.lastNode,(long)path.next);
        for(NSInteger j=MAX(0,path.next-2);j<MIN((NSInteger)path.route.count,path.next+9);++j){
          simd_float2 target=HVec(path.route[j]);printf(" [%ld %.3f %.3f node=%ld gate=%d]",(long)j,target.x,target.y,(long)([a.nodesAt[@(j)] intValue]),a.gates[@(j)]!=nil);
        }puts("");
      }
      printf("C\t%d\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%ld\t%d\t%d\t%s\t%.3f\n",tick,site,p.identifier.UTF8String,v.x,v.y,aim.x,aim.y,q.x,q.y,(long)a.lastNode,path.waiting,path.crossing?[path.crossing allowsWalkingAt:w.elapsed]:1,blocker?blocker.identifier.UTF8String:"-",sqrtf(best));
   }
  }
  if(tick%600==0){for(HCar *c in w.cars)if([c.identifier isEqual:@"bus-1-1"]){printf("B\t%d\t%.3f\t%.3f\t%.3f\t%ld\t%.3f\n",tick,c.position.x,c.position.y,c.speed,(long)c.bus.next,c.bus.opening);break;}}
 }
 printf("BYPASS_COST mode=%s calls=%lu grants=%lu eligibleDenials=%lu totalThreadMS=%.3f grantThreadMS=%.3f denialThreadMS=%.3f\n",HasGlobalBypass?"global":"local",(unsigned long)Calls,(unsigned long)Grants,(unsigned long)Denials,TotalCPU*1000,GrantCPU*1000,DenialCPU*1000);
 printf("END real=460 steps=27600 initial-roster=%.3f,%.3f\n",w.player.position.x,w.player.position.y);return 0;
}}
