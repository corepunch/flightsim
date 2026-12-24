#import "Checks.h"
#import "Common.h"
@interface HWalkAgenda (PassiveCommuterStudy)
@property(nonatomic,readonly) NSInteger goal,home,work,current,lastNode,commutePhase,commutePurpose;
@property(nonatomic,readonly) BOOL visiting,dwelling;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@property(nonatomic,readonly) HWalkTransitOffer *intendedTransitLeg;
@end
int main(int argc,char **argv){@autoreleasepool{
 HCheck(argc==4);FSSetGame(@"HarborDistrict");NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];WorldScene *pres=[[WorldScene alloc]initWithParent:scene.rootNode];
 __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:pres];HWorld *w=[session valueForKey:@"game"];HCheck(w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled&&[w.serviceResponseReview[@"enabled"]boolValue]);
 HWalkNetwork *net=[w valueForKey:@"walkNetwork"];HCheck(net);int node=atoi(argv[2]);simd_float2 stance;HCheck(HPoint([NSJSONSerialization JSONObjectWithData:[@(argv[3]) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL],&stance));
 [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.checkpointingEnabled=NO;NSMutableDictionary *past=[NSMutableDictionary dictionary],*goals=[NSMutableDictionary dictionary],*addresses=[NSMutableDictionary dictionary],*intents=[NSMutableDictionary dictionary];
 NSMutableSet *distant=[NSMutableSet new],*seen=[NSMutableSet new],*wait=[NSMutableSet new],*held=[NSMutableSet new],*egress=[NSMutableSet new],*arrived=[NSMutableSet new];NSUInteger board=0,land=0;NSString *aboard=nil;float boardTime=0;
 for(int i=1;i<=720*60;++i)@autoreleasepool{
   [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);
   if(i%15&&w.transitBoardedCount==board&&w.transitAlightedCount==land)continue;
   for(HPerson *p in w.npcs) {
    HWalkAgenda *a=p.agenda;if(!a||![p.identifier hasPrefix:@"resident-"])continue;NSString *key=p.identifier;
    if(a.home>=0&&a.work>=0){NSString *v=[NSString stringWithFormat:@"%ld/%ld",(long)a.home,(long)a.work];if(addresses[key])HCheck([addresses[key]isEqual:v]);else addresses[key]=v;
       if(simd_distance([net transitAnchorPosition:@(a.home)],[net transitAnchorPosition:@(a.work)])>215)[distant addObject:key];
    }
    NSInteger phase=a.commutePhase;HWalkTransitOffer *ticket=a.intendedTransitLeg;
    if(a.commuteAddress){HCheck((a.commutePurpose==HWalkWork&&a.work==a.commuteAddress.integerValue)||(a.commutePurpose==HWalkHome&&a.home==a.commuteAddress.integerValue));goals[key]=a.commuteAddress;[seen addObject:key];if(phase==2)[held addObject:key];if(phase==2&&a.visiting&&a.dwelling&&a.current==a.goal)[wait addObject:key];if(phase==3)[egress addObject:key];}
    if(phase==3)HCheck(a.goal==a.commuteAddress.integerValue&&a.destination==a.commutePurpose);
    if([egress containsObject:key]&&goals[key]&&a.visiting&&a.dwelling&&a.current==[goals[key] integerValue]&&!a.commuteAddress&&![arrived containsObject:key]){[arrived addObject:key];printf("GENUINE original goal %.3fs %s node%ld\n",w.elapsed,key.UTF8String,(long)a.current);}
    NSString *v=[NSString stringWithFormat:@"%ld/%ld/%d/%d/%@",(long)phase,(long)a.goal,a.visiting,a.dwelling,p.vehicleIdentifier?:@""];
    if(phase&&![past[key]isEqual:v]){printf("PURPOSE %.3f %s HOME=%ld WORK=%ld stage%ld social=%ld physGoal=%ld pos=%.2f,%.2f visit%d stop%d->%d line%s\n",w.elapsed,key.UTF8String,(long)a.home,(long)a.work,(long)phase,(long)a.commuteAddress.integerValue,(long)a.goal,p.position.x,p.position.y,a.visiting,ticket.origin.intValue,ticket.destination.intValue,ticket.serviceNumber.UTF8String?:"-");if(ticket)intents[key]=ticket;past[key]=v;}
   }
   if(w.transitBoardedCount>board){aboard=w.transitPilotResident;HWalkTransitOffer *t=intents[aboard];printf("ACTUAL boarding %.3f %s coach %s stops %d->%d social %s\n",w.elapsed,aboard.UTF8String,w.transitPilotBus.UTF8String,t.origin.intValue,t.destination.intValue,[goals[aboard]description].UTF8String?:"none");boardTime=w.elapsed;}
   if(w.transitAlightedCount>land){printf("ACTUAL alighting %.3f %s %.2fs ridden exact original egress %d\n",w.elapsed,aboard.UTF8String,w.elapsed-boardTime,[egress containsObject:aboard]);aboard=nil;}board=w.transitBoardedCount;land=w.transitAlightedCount;
 }
 printf("RESULT origin %d cohort%lu assigned-distant%lu natural-purpose%lu reserved-near%lu waiting%lu boarded%lu alighted%lu social-egress%lu physically-original-goals%lu geometry-refusals%lu time-refusals%lu\n",node,(unsigned long)addresses.count,(unsigned long)distant.count,(unsigned long)seen.count,(unsigned long)held.count,(unsigned long)wait.count,(unsigned long)board,(unsigned long)land,(unsigned long)egress.count,(unsigned long)arrived.count,(unsigned long)w.transitRejectedGeometry,(unsigned long)w.transitRejectedTime);return 0;
}}