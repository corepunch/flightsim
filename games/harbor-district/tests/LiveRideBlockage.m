#import "Checks.h"
#import "Common.h"
#import <math.h>
@interface HWorld (JourneyInspector)
- (NSArray<HWalkTransitOffer *> *)liveTransitOffers;
- (BOOL)transitHasFreeVestibule:(HCar *)bus;
@end
@interface HWalkAgenda (JourneyInspector)
@property(nonatomic,readonly) NSInteger goal,current,lastNode,retreat;
@property(nonatomic,readonly) BOOL visiting,dwelling,trafficHolding;
@property(nonatomic,readonly) float dwellUntil,visitStartedAt,blockedAge;
@property(nonatomic,readonly) HWalkTransitOffer *transitOffer,*intendedTransitLeg;
@property(nonatomic,readonly,weak) HPerson *yieldTo;
@end
@interface HWalkAgenda (RealTransitBlockerReview)
@property(nonatomic,readonly) NSInteger goal;
@property(nonatomic,readonly) HWalkNetwork *network;
@property(nonatomic,readonly) BOOL visiting,dwelling,trafficHolding;
@property(nonatomic,readonly) NSInteger current,lastNode,retreat,home,work;
@property(nonatomic,readonly) NSDictionary<NSNumber *,NSNumber *> *nodesAt;
@property(nonatomic,readonly) NSDictionary *gates;
@property(nonatomic,readonly) float blockedAge,trafficSince,trafficYieldUntil;
@property(nonatomic,readonly,weak) HPerson *yieldTo;
@end
@interface HWalkNetwork (ActualPassengerBlockerReview)
- (NSDictionary *)scheduledTransitDiagnostics;
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
- (NSDictionary *)scheduledTransitDiagnostics;
@end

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
        printf("REALTARGET BLOCK %s t=%.3f chain=%d %s pos=(%.3f,%.3f) yaw=%.3f try=(%.3f,%.3f) retreat=%ld -> %s pos=(%.3f,%.3f) yaw=%.3f gap=%.3f speed=%.3f goal=%ld dest=%ld next=%ld/%lu nextPos=(%.3f,%.3f) retreat=%ld blockedAge=%.3f dwelling=%d visiting=%d waiting=%d gate=%d traffic=%d\n",
            site.UTF8String,time,depth,person.identifier.UTF8String,person.position.x,person.position.y,person.yaw,next.x,next.y,(long)a.retreat,
            other.identifier.UTF8String,other.position.x,other.position.y,other.yaw,simd_distance(person.position,other.position),other.speed,
            (long)b.goal,(long)b.destination,(long)otherPath.next,(unsigned long)otherPath.route.count,otherNext.x,otherNext.y,
            (long)b.retreat,b.blockedAge,b.dwelling,b.visiting,otherPath.waiting,otherPath.crossing!=nil,b.trafficHolding);
        if (depth<3 && ((int)lroundf(time)%20)==0){
            for(HPerson *walker in @[person,other]) {
                HPatrol *rp=walker.patrol;HWalkAgenda *wa=walker.agenda;
                for(NSInteger j=MAX(0,rp.next-2);j<MIN((NSInteger)rp.route.count,rp.next+5);j++) {
                    simd_float2 q=HVec(rp.route[j]);
                    printf("REALTARGET EDGE %s %.1fs %s anchor%ld j%ld/%ld p%.2f,%.2f node%ld gate%d\n",site.UTF8String,time,walker.identifier.UTF8String,(long)wa.lastNode,(long)j,(long)rp.next,q.x,q.y,(long)(wa.nodesAt[@(j)]?wa.nodesAt[@(j)].integerValue:-1),(wa.gates[@(j)]!=nil));
                }
            }
        }
        if([seen containsObject:other.identifier])break;
        [seen addObject:person.identifier];person=other;
    }
    fflush(stdout);
}

static void ExplainChain(HWorld *w,HWalkNetwork *net,HPerson *p,NSString *site,float t) {
 HWalkAgenda *a=p.agenda;HPatrol *rp=p.patrol;if(!rp||rp.next<1||rp.next>=(NSInteger)rp.route.count)return;
 NSInteger j=a.retreat>=0?a.retreat:rp.next;simd_float2 target=HVec(rp.route[j]),d=target-p.position;
 float n=simd_length(d);simd_float2 proposed=p.position+(n>0?d/n*(fminf(n,rp.speed/60.f)):(simd_float2){0,0});
 HPerson *b=[net blocker:p at:proposed];HCar *nearest=nil;float cd=INFINITY;for(HCar *c in w.cars){float dist=[c bodyDistanceTo:proposed];if(dist<cd){cd=dist;nearest=c;}}
 printf("TRUE %s t%.2f walker%s at%.3f,%.3f next%.3f,%.3f edge%ld toward%.2f yaw%.2f collision%s traffic%d yield%s gate%d green%d waiting%d retreat%ld car%s hull%.3f actorDistance%.2f\n",site.UTF8String,t,p.identifier.UTF8String,p.position.x,p.position.y,target.x,target.y,(long)rp.next,n>0?HBearing(d):0,p.yaw,b.identifier.UTF8String?:"-",a.trafficHolding,a.yieldTo.identifier.UTF8String?:"-",rp.crossing!=nil,rp.crossing?[rp.crossing allowsWalkingAt:t]:1,rp.waiting,(long)a.retreat,nearest.identifier.UTF8String?:"-",cd,simd_distance(w.player.position,p.position));
 TraceBlockers(site,p,t);
}
static void note(NSMutableDictionary *past,NSString *key,NSString *value,float elapsed,BOOL periodic){if(periodic||![past[key] isEqual:value]){printf("E %8.3f %s %s\n",elapsed,key.UTF8String,value.UTF8String);past[key]=value;}}
int main(int argc,char **argv){@autoreleasepool{
 HCheck(argc==4);FSSetGame(@"HarborDistrict");NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
 __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];HWorld *w=[session valueForKey:@"game"];HCheck(w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled&&[w.serviceResponseReview[@"enabled"]boolValue]);
 HWalkNetwork *net=[w valueForKey:@"walkNetwork"];HCheck(net);int node=atoi(argv[2]);simd_float2 stance;HCheck(HPoint([NSJSONSerialization JSONObjectWithData:[@(argv[3]) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL],&stance));
 [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.checkpointingEnabled=NO;simd_float2 target=[net transitAnchorPosition:@(node)];NSMutableDictionary *past=[NSMutableDictionary dictionary];NSMutableArray *arcs=[NSMutableArray array];NSMutableSet *targeters=[NSMutableSet new],*waiters=[NSMutableSet new],*planned=[NSMutableSet new];for(NSDictionary *leg in w.transitBoardableLegs)if([leg[@"origin"] intValue]==node)[arcs addObject:leg];
 NSNumber *bay=[net reservePadAtStop:@(node)];NSUInteger cert=0;for(NSDictionary *leg in arcs)if([leg[@"alternateOrigin"] isEqual:bay])cert++;printf("SIGNED %d actual extra waiting place %d, geometry certified for %lu of %lu coaches\n",node,bay.intValue,(unsigned long)cert,(unsigned long)arcs.count); int live=0,near=0,opens=0;printf("START original %d at %.3f %.3f arcs%lu, normal session + civic + 60Hz\n",node,stance.x,stance.y,(unsigned long)arcs.count);
 for(int i=1;i<=480*60;i++)@autoreleasepool{
   [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);if(i%15)continue;BOOL periodic=i%(30*60)==0;
   if(i%(4*60)==0 || i==15)for(HCar *v in w.cars) {
     printf("POSE,%.3f,%s,%.3f,%.3f,%.5f,%.3f,%.3f,%.3f,%.3f,%ld,%ld,%d\n",w.elapsed,v.identifier.UTF8String,v.position.x,v.position.y,v.yaw,v.speed,v.model.halfSize.x,v.model.halfSize.y,v.model.rearOffset,(long)(v.flow?v.flow.integerValue:-1),(long)v.patrol.next,v.patrol!=nil);
   }
   if((i%60)==0 || i==15)for(HCar *v in w.cars)if(v.bus&&v.flow&&v.patrol) {
     simd_float2 rear=v.position-HForward(v.yaw)*v.model.rearOffset;
     NSInteger j=v.bus.next;float eta=[v.bus predictedArrivalAtStop:j path:v.patrol rear:rear time:w.elapsed];
     printf("COACH,%.3f,%s,%ld,%ld,%.3f,%.3f,%.5f,%.3f,%.4f,%.4f,%.3f,%.3f,%.3f,%.3f\n",w.elapsed,v.identifier.UTF8String,(long)j,(long)v.patrol.next,v.position.x,v.position.y,v.yaw,v.speed,v.bus.dwell,v.bus.opening,eta,v.model.rearOffset,v.model.halfSize.y,v.patrol.speed);
   }
   NSMutableArray *offers=[NSMutableArray new];for(HWalkTransitOffer *o in [w liveTransitOffers])if(o.origin.intValue==node){[offers addObject:[NSString stringWithFormat:@"%@:%.1f",o.vehicle,o.arrival]];live++;}
   if(periodic)printf("CLOCK %.2f actual global trips/arrive %lu/%lu gives %s (for t abs), predErr not assumed\n",w.elapsed,(unsigned long)net.scheduledTransitTrips,(unsigned long)net.scheduledTransitArrivals,[[offers componentsJoinedByString:@","] UTF8String]);
   NSMutableSet *now=[NSMutableSet new];for(HPerson *p in w.npcs){HWalkAgenda *a=p.agenda;if(!a||p.activity!=HActivityOnFoot||a.destination!=HWalkTransit||(a.goal!=node&&(!bay||a.goal!=bay.integerValue)))continue;
     if((i%(59*60)==0||i%(61*60)==0)&&a.blockedAge>.25f)ExplainChain(w,net,p,@(node).stringValue,w.elapsed);
     [now addObject:p.identifier];[targeters addObject:p.identifier];if(a.plannedTransit)[planned addObject:p.identifier];
     simd_float2 ownStop=[net transitAnchorPosition:@(a.goal)];BOOL at=a.dwelling&&a.visiting&&a.current==a.goal&&a.lastNode==a.goal&&simd_distance(p.position,ownStop)<.06;
     if(at)[waiters addObject:p.identifier];NSString *key=[@"r:" stringByAppendingString:p.identifier];NSString *value=[NSString stringWithFormat:@"waiting%d planned:%@ intended:%@ traffic%d signal%d yield:%@",at,a.transitOffer.vehicle?:@"-",a.intendedTransitLeg.serviceNumber?:@"-",a.trafficHolding,p.patrol.crossing!=nil,a.yieldTo.identifier?:@"-"];
     if(periodic||![past[key]isEqual:value])printf("P %.3f %s xy%.2f,%.2f goalDist%.2f etaStart%.2f waitUntil%.2f speed%.2f path%ld/%lu blocked%.2f\n",w.elapsed,p.identifier.UTF8String,p.position.x,p.position.y,simd_distance(p.position,ownStop),a.transitOffer.arrival,a.dwellUntil,p.speed,(long)p.patrol.next,(unsigned long)p.patrol.route.count,a.blockedAge);
     note(past,key,value,w.elapsed,periodic);
   }
   for(NSString *key in past.allKeys)if([key hasPrefix:@"r:"]&&![now containsObject:[key substringFromIndex:2]]){printf("E %8.3f %s ended\n",w.elapsed,key.UTF8String);[past removeObjectForKey:key];}
   for(NSDictionary *leg in arcs){HCar *c=nil;for(HCar *v in w.cars)if([v.identifier isEqual:leg[@"bus"]]){c=v;break;}HCheck(c&&c.bus);int index=[leg[@"fromStop"]intValue];HBusStop *stop=c.bus.stops[index];BOOL is=c.bus.next==index,early=is&&c.bus.opening>.96f&&c.bus.dwell>=4.05f;float d=simd_distance(c.position,target);if(d<25)near++;if(early)opens++;BOOL free=[w transitHasFreeVestibule:c];NSInteger nwait=0;for(HPerson *p in w.npcs)if([net waitingTransitPerson:p sign:stop.sign time:w.elapsed])nwait++;
     NSString *key=[@"b:" stringByAppendingString:c.identifier];NSString *value=[NSString stringWithFormat:@"next%ld early%d open%d free%d wait%ld",(long)c.bus.next,early,(is&&c.bus.opening>.95f),free,(long)nwait];if(periodic||![past[key] isEqual:value])printf("B %.3f %s dist%.2f pos%.2f,%.2f speed%.2f dwell%.2f path%ld/%lu %s\n",w.elapsed,c.identifier.UTF8String,d,c.position.x,c.position.y,c.speed,c.bus.dwell,(long)c.patrol.next,(unsigned long)c.patrol.route.count,value.UTF8String);note(past,key,value,w.elapsed,periodic);
   }
 }
 printf("RESULT node%d targeters%lu planned%lu waiters%lu offersamples%d near%d early%d actualmatched%lu blockedGeom%lu blockedTime%lu boarded%lu alighted%lu\n",node,(unsigned long)targeters.count,(unsigned long)planned.count,(unsigned long)waiters.count,live,near,opens,(unsigned long)w.transitMatchedWaits,(unsigned long)w.transitRejectedGeometry,(unsigned long)w.transitRejectedTime,(unsigned long)w.transitBoardedCount,(unsigned long)w.transitAlightedCount);return 0;
}}
