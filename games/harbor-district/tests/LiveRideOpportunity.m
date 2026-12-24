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
@property(nonatomic,readonly) HWalkTransitOffer *transitOffer;
@property(nonatomic,readonly,weak) HPerson *yieldTo;
@end
static void note(NSMutableDictionary *past,NSString *key,NSString *value,float elapsed,BOOL periodic){if(periodic||![past[key] isEqual:value]){printf("E %8.3f %s %s\n",elapsed,key.UTF8String,value.UTF8String);past[key]=value;}}
int main(int argc,char **argv){@autoreleasepool{
 HCheck(argc==4);FSSetGame(@"HarborDistrict");NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
 __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];HWorld *w=[session valueForKey:@"game"];HCheck(w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled&&[w.serviceResponseReview[@"enabled"]boolValue]);
 HWalkNetwork *net=[w valueForKey:@"walkNetwork"];HCheck(net);int node=atoi(argv[2]);simd_float2 stance;HCheck(HPoint([NSJSONSerialization JSONObjectWithData:[@(argv[3]) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL],&stance));
 [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.checkpointingEnabled=NO;simd_float2 target=[net transitAnchorPosition:@(node)];NSMutableDictionary *past=[NSMutableDictionary dictionary];NSMutableArray *arcs=[NSMutableArray array];NSMutableSet *targeters=[NSMutableSet new],*waiters=[NSMutableSet new],*planned=[NSMutableSet new];for(NSDictionary *leg in w.transitBoardableLegs)if([leg[@"origin"] intValue]==node)[arcs addObject:leg];
 int live=0,near=0,opens=0;printf("START original %d at %.3f %.3f arcs%lu, normal session + civic + 60Hz\n",node,stance.x,stance.y,(unsigned long)arcs.count);
 for(int i=1;i<=480*60;i++)@autoreleasepool{
   [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);if(i%15)continue;BOOL periodic=i%(30*60)==0;
   NSMutableArray *offers=[NSMutableArray new];for(HWalkTransitOffer *o in [w liveTransitOffers])if(o.origin.intValue==node){[offers addObject:[NSString stringWithFormat:@"%@:%.1f",o.vehicle,o.arrival]];live++;}
   if(periodic)printf("CLOCK %.2f actual global trips/arrive %lu/%lu gives %s (for t abs), predErr not assumed\n",w.elapsed,(unsigned long)net.scheduledTransitTrips,(unsigned long)net.scheduledTransitArrivals,[[offers componentsJoinedByString:@","] UTF8String]);
   NSMutableSet *now=[NSMutableSet new];for(HPerson *p in w.npcs){HWalkAgenda *a=p.agenda;if(!a||p.activity!=HActivityOnFoot||a.destination!=HWalkTransit||a.goal!=node)continue;
     [now addObject:p.identifier];[targeters addObject:p.identifier];if(a.plannedTransit)[planned addObject:p.identifier];
     BOOL at=a.dwelling&&a.visiting&&a.current==node&&a.lastNode==node&&simd_distance(p.position,target)<.06;
     if(at)[waiters addObject:p.identifier];NSString *key=[@"r:" stringByAppendingString:p.identifier];NSString *value=[NSString stringWithFormat:@"waiting%d planned:%@ traffic%d signal%d yield:%@",at,a.transitOffer.vehicle?:@"-",a.trafficHolding,p.patrol.crossing!=nil,a.yieldTo.identifier?:@"-"];
     if(periodic||![past[key]isEqual:value])printf("P %.3f %s xy%.2f,%.2f goalDist%.2f etaStart%.2f waitUntil%.2f speed%.2f path%ld/%lu blocked%.2f\n",w.elapsed,p.identifier.UTF8String,p.position.x,p.position.y,simd_distance(p.position,target),a.transitOffer.arrival,a.dwellUntil,p.speed,(long)p.patrol.next,(unsigned long)p.patrol.route.count,a.blockedAge);
     note(past,key,value,w.elapsed,periodic);
   }
   for(NSString *key in past.allKeys)if([key hasPrefix:@"r:"]&&![now containsObject:[key substringFromIndex:2]]){printf("E %8.3f %s ended\n",w.elapsed,key.UTF8String);[past removeObjectForKey:key];}
   for(NSDictionary *leg in arcs){HCar *c=nil;for(HCar *v in w.cars)if([v.identifier isEqual:leg[@"bus"]]){c=v;break;}HCheck(c&&c.bus);int index=[leg[@"fromStop"]intValue];HBusStop *stop=c.bus.stops[index];BOOL is=c.bus.next==index,early=is&&c.bus.opening>.96f&&c.bus.dwell>=4.05f;float d=simd_distance(c.position,target);if(d<25)near++;if(early)opens++;BOOL free=[w transitHasFreeVestibule:c];NSInteger nwait=0;for(HPerson *p in w.npcs)if([net waitingTransitPerson:p sign:stop.sign time:w.elapsed])nwait++;
     NSString *key=[@"b:" stringByAppendingString:c.identifier];NSString *value=[NSString stringWithFormat:@"next%ld early%d open%d free%d wait%ld",(long)c.bus.next,early,(is&&c.bus.opening>.95f),free,(long)nwait];if(periodic||![past[key] isEqual:value])printf("B %.3f %s dist%.2f pos%.2f,%.2f speed%.2f dwell%.2f path%ld/%lu %s\n",w.elapsed,c.identifier.UTF8String,d,c.position.x,c.position.y,c.speed,c.bus.dwell,(long)c.patrol.next,(unsigned long)c.patrol.route.count,value.UTF8String);note(past,key,value,w.elapsed,periodic);
   }
 }
 printf("RESULT node%d targeters%lu planned%lu waiters%lu offersamples%d near%d early%d actualmatched%lu blockedGeom%lu blockedTime%lu boarded%lu alighted%lu\n",node,(unsigned long)targeters.count,(unsigned long)planned.count,(unsigned long)waiters.count,live,near,opens,(unsigned long)w.transitMatchedWaits,(unsigned long)w.transitRejectedGeometry,(unsigned long)w.transitRejectedTime,(unsigned long)w.transitBoardedCount,(unsigned long)w.transitAlightedCount);return 0;
}}
