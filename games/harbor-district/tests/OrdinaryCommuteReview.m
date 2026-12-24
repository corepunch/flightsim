#import "Checks.h"
#import "Common.h"
@interface HWalkAgenda (PassiveCommuterStudy)
@property(nonatomic,readonly) NSInteger goal,home,work,current,lastNode,commutePhase,commutePurpose;
@property(nonatomic,readonly) BOOL visiting,dwelling;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@property(nonatomic,readonly) HWalkTransitOffer *intendedTransitLeg;
@end
#import <Metal/Metal.h>
@interface HWalkNetwork (ObserverWalk)
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt;
@end
static void CaptureRealTransit(HWorld *world,HPerson *person,HCar *bus,NSString *phase,NSURL *dir,
                               HRenderer **viewRef,SCNRenderer **rendererRef) {
    if(!dir||!bus||!person)return;
    simd_float2 forward=HForward(bus.yaw),right={-forward.y,forward.x};
    simd_float2 door=[bus worldPoint:(simd_float2){bus.model.halfSize.x,bus.model.hinge.y+.5f}];
    if([phase isEqual:@"resumed"]){door=person.position;forward=HForward(person.yaw);right=(simd_float2){-forward.y,forward.x};}
    simd_float3 target={door.x,[world.city bed:door]+1.13f,door.y},eye={0};BOOL found=NO;
    for(int along=0;along<5&&!found;along++)for(int depth=0;depth<4&&!found;depth++){
        const float sideDist[]={3.8f,5.3f,7.f,8.5f},foreDist[]={2.4f,-1.7f,4.2f,-4.f,.2f};
        simd_float2 p=door+sideDist[depth]*right+foreDist[along]*forward;
        NSNumber *ground=[world.city groundSurfaceAt:p];if(!ground||fabsf(ground.floatValue-(target.y-1.13f))>.65f||[world.city blocks:p radius:.24f altitude:ground.floatValue+1.6f travelHeight:ground])continue;
        if(simd_distance(p,world.player.position)<2.2f)continue;
        simd_float3 candidate=(simd_float3){p.x,ground.floatValue+1.66f,p.y};BOOL clear=YES;
        for(int k=0;k<18&&clear;k++){simd_float3 q=simd_mix(candidate,target,(float)k/18);NSNumber *base=[world.city groundSurfaceAt:q.xz];
            if(!base||[world.city blocks:q.xz radius:.13f altitude:q.y travelHeight:base]||simd_distance(q.xz,world.player.position)<.70f)clear=NO;
            for(HPerson *b in world.npcs)if(b!=person&&b.activity==HActivityOnFoot&&simd_distance(q.xz,b.position)<.53f){clear=NO;break;}
            for(HCar *c in world.cars)if((c!=bus||[phase isEqual:@"resumed"])&&[c bodyDistanceTo:q.xz]<.15f){clear=NO;break;}
        }if(!clear)continue;eye=candidate;found=YES;
    }
    if(!found){printf("No known clear street eye for true %s at %.2fs\n",phase.UTF8String,world.elapsed);return;}
    HRenderer *view=*viewRef;SCNRenderer *renderer=*rendererRef;
    if(!view){view=HTestRenderer(world);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];HCheck(view&&renderer);
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;*viewRef=view;*rendererRef=renderer;}
    SCNNode *orientation=SCNNode.node;orientation.simdPosition=eye;[orientation simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=orientation.simdTransform;CGSize size=CGSizeMake(960,540);
    [view updateWorld:world dt:1.f/30 viewport:size cameraPose:&pose];[SCNTransaction flush];
    NSImage *img=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:img.TIFFRepresentation];NSData *jpg=[bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.80}];
    NSString *filename=[NSString stringWithFormat:@"%@-%@-%@-%.1fs.jpg",phase,bus.identifier,person.identifier,world.elapsed];HCheck(jpg&&[jpg writeToURL:[dir URLByAppendingPathComponent:filename] atomically:YES]);
    printf("ACTUAL street witness %s, person (%.3f, %.3f) vehicle (%.3f, %.3f), native time %.3fs\n",filename.UTF8String,person.position.x,person.position.y,bus.position.x,bus.position.y,world.elapsed);
}


// candidate separations, not a declaration that the nearest actor is at fault.
static void ObserveCoachQueue(HWorld *world,NSSet<NSString *> *watch){
    NSMutableDictionary *stops=[NSMutableDictionary dictionary];
    for(HCar *c in world.cars)if(c.flow&&c.patrol.next>0&&c.patrol.next<c.patrol.route.count&&world.city.hasSignals)
        stops[c.identifier]=[c signalLimitIn:world.city time:world.elapsed];
    NSDictionary *limits=[HCar approachLimits:world.cars signals:stops gradeCity:world.city];
    for(HCar *c in world.cars){
        if(!c.bus||![watch containsObject:c.identifier])continue;
        simd_float2 front=HForward(c.yaw),right={-front.y,front.x};float bestCar=999,bestWalk=999;
        NSString *carID=@"-",*walkerID=@"-";simd_float2 carPt={0},walkerPt={0};
        for(HCar *other in world.cars)if(other!=c){simd_float2 d=other.position-c.position;
            if(simd_dot(d,front)<=0||fabsf(simd_dot(d,right))>=c.model.halfSize.x+.2f+other.model.halfSize.x)continue;
            float clear=simd_length(d)-c.model.halfSize.y-other.model.halfSize.y;
            if(clear<bestCar){bestCar=clear;carID=other.identifier;carPt=other.position;}}
        for(HPerson *person in world.npcs)if(person.activity==HActivityOnFoot){for(int k=0;k<2;k++){
            simd_float2 p=person.position+HForward(person.yaw)*(person.speed*1.1f*k),d=p-c.position;
            if(simd_dot(d,front)<=0||fabsf(simd_dot(d,right))>=c.model.halfSize.x+.65f)continue;
            float clear=simd_length(d)-c.model.halfSize.y;
            if(clear<bestWalk){bestWalk=clear;walkerID=person.identifier;walkerPt=p;}}}
        simd_float2 player=world.player.position-c.position;
        printf("PHYSICALCOACH t=%.1f %s flow%ld next%ld path%ld loc%.2f,%.2f yaw%.3f speed%.3f signal%.2f approach%.2f forwardCar=%s gap%.2f at%.1f,%.1f forwardWalker=%s gap%.2f at%.1f,%.1f observerFR=%.1f,%.1f dwell%.2f\n",world.elapsed,c.identifier.UTF8String,(long)c.flow.integerValue,(long)c.bus.next,(long)c.patrol.next,c.position.x,c.position.y,c.yaw,c.speed,stops[c.identifier]?[stops[c.identifier] floatValue]:INFINITY,limits[c.identifier]?[limits[c.identifier] floatValue]:INFINITY,carID.UTF8String,bestCar,carPt.x,carPt.y,walkerID.UTF8String,bestWalk,walkerPt.x,walkerPt.y,simd_dot(player,front),simd_dot(player,right),c.bus.dwell);
    }
}


int main(int argc,char **argv){@autoreleasepool{
 HCheck(argc==4);FSSetGame(@"HarborDistrict");NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];WorldScene *pres=[[WorldScene alloc]initWithParent:scene.rootNode];
 __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:pres];HWorld *w=[session valueForKey:@"game"];HCheck(w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled&&[w.serviceResponseReview[@"enabled"]boolValue]);
 HWalkNetwork *net=[w valueForKey:@"walkNetwork"];HCheck(net);int node=atoi(argv[2]);simd_float2 stance;HCheck(HPoint([NSJSONSerialization JSONObjectWithData:[@(argv[3]) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL],&stance));
 [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.checkpointingEnabled=NO;NSMutableDictionary *past=[NSMutableDictionary dictionary],*goals=[NSMutableDictionary dictionary],*addresses=[NSMutableDictionary dictionary],*intents=[NSMutableDictionary dictionary];
 NSMutableSet *distant=[NSMutableSet new],*seen=[NSMutableSet new],*wait=[NSMutableSet new],*held=[NSMutableSet new],*egress=[NSMutableSet new],*arrived=[NSMutableSet new];NSUInteger board=0,land=0;NSString *aboard=nil;float boardTime=0;
 NSString *dirString=NSProcessInfo.processInfo.environment[@"HARBOR_BOARD_SHOTS"]; NSURL *shots=dirString?[NSURL fileURLWithPath:dirString isDirectory:YES]:nil; if(shots)HCheck([NSFileManager.defaultManager createDirectoryAtURL:shots withIntermediateDirectories:YES attributes:nil error:NULL]);
 HRenderer *view=nil;SCNRenderer *renderer=nil;HWalkAgenda *sameAgenda=nil;HPerson *rider=nil,*landed=nil;HCar *coach=nil;NSString *look=nil;NSNumber *origin=nil,*target=nil;NSUInteger wasPhase=0,steps=0;float odo=0,maxFloorStep=0,maxRideStep=0;simd_float2 prev={0},busPrev={0},atLand={0};BOOL wasFoot=NO,reported=NO;float lastStop=-1,landedTime=0;const char *limit=getenv("HARBOR_SECONDS");int seconds=limit?atoi(limit):720;
 if(getenv("HARBOR_NO_INTERACTION")) w.transitPassengerPilotEnabled=NO; 
 NSArray *voyage=nil;NSMutableDictionary *signals=[NSMutableDictionary dictionary];NSUInteger cursor=0;BOOL attempted=NO,againstSignal=NO;float pedestrianDistance=0;NSString *subject=nil;NSNumber *originalAddress=nil;HWalkAgenda *originalAgenda=nil;NSUInteger originalTrips=0;
 for(int i=1;i<=seconds*60;++i)@autoreleasepool{
   HarborInput cmd={0};simd_float2 was=w.player.position;
   if(cursor<voyage.count){simd_float2 dest=HVec(voyage[cursor]);float distance=simd_distance(was,dest);
       if(distance<.27f){cursor++;againstSignal=NO;}else{
           id<HSignal> gate=signals[@(cursor)];
           if(againstSignal||!gate||[gate allowsWalkingAt:w.elapsed]){
               if(gate)againstSignal=YES;
               simd_float2 delta=(dest-was)/distance;simd_float2 f=HForward(w.cameraYaw),r={-f.y,f.x};
               float stick=fminf(.86f,fmaxf(.17f,distance/1.1f));
               cmd.move=(simd_float2){simd_dot(delta,r)*stick,simd_dot(delta,f)*stick};
           }}}
   [w tick:cmd dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);
   float moved=simd_distance(w.player.position,was);HCheck(moved<.12f);pedestrianDistance+=moved;
   if(subject&&i%1800==0)printf("OBSERVER %.3f position%.2f,%.2f physically-walked%.2fm waypoints%lu/%lu\n",w.elapsed,w.player.position.x,w.player.position.y,pedestrianDistance,(unsigned long)cursor,(unsigned long)voyage.count);
   if(subject&&i%15==0){for(HPerson *person in w.npcs)if([person.identifier isEqual:subject]){HWalkAgenda *a=person.agenda;HCheck(a==originalAgenda||(a.home==originalAgenda.home));if(a.work!=originalAddress.integerValue)HCheck(NO);
       if(a.dwelling&&a.visiting&&a.current==originalAddress.integerValue&&a.destination==HWalkWork&&a.completedTrips>originalTrips){
          printf("ACTUAL ORIGINAL WORKPLACE %.3f %s home%ld original-work%ld now-node%ld trips%lu original%lu player(%.2f,%.2f) worker(%.2f,%.2f) observerTravel%.2fm\n",w.elapsed,subject.UTF8String,(long)a.home,(long)originalAddress.integerValue,(long)a.current,(unsigned long)a.completedTrips,(unsigned long)originalTrips,w.player.position.x,w.player.position.y,person.position.x,person.position.y,pedestrianDistance);
          HCar *originalCoach=nil;for(HCar *c in w.cars)if([c.identifier isEqual:@"bus-1-0"]){originalCoach=c;break;}if(shots)CaptureRealTransit(w,person,originalCoach,@"resumed",shots,&view,&renderer);return 0;
       }}}
if(w.transitPilotResident && !rider){id trip=[w valueForKey:@"transitPassenger"];rider=[trip valueForKey:@"person"];coach=[trip valueForKey:@"car"];origin=[trip valueForKey:@"origin"];target=[trip valueForKey:@"destination"];HCheck(rider&&coach&&origin&&target);sameAgenda=rider.agenda;look=rider.appearance;prev=rider.position;busPrev=coach.position;wasFoot=rider.activity==HActivityOnFoot;steps=0;odo=maxFloorStep=maxRideStep=0;
     printf("TICKET %.3f %s %s route%s from%ld to%ld expect-goal%ld planned%d dwellLeft%.2f\n",w.elapsed,rider.identifier.UTF8String,coach.identifier.UTF8String,coach.bus.serviceNumber.UTF8String,(long)origin.integerValue,(long)target.integerValue,(long)(sameAgenda.commuteAddress?sameAgenda.commuteAddress.integerValue:-1),sameAgenda.plannedTransit,coach.bus.dwell);}
   if(rider){HCheck(rider.agenda==sameAgenda&&[rider.appearance isEqual:look]);BOOL foot=rider.activity==HActivityOnFoot;float move=simd_distance(prev,rider.position);if(foot||wasFoot){maxFloorStep=fmaxf(maxFloorStep,move);HCheck(move<.091f);}else{maxRideStep=fmaxf(maxRideStep,move);HCheck(move<1.10f);}if(!foot)HCheck([rider.vehicleIdentifier isEqual:coach.identifier]);odo+=simd_distance(busPrev,coach.position);busPrev=coach.position;prev=rider.position;wasFoot=foot;++steps;
     if(w.transitPilotPhase&&w.transitPilotPhase!=wasPhase){wasPhase=w.transitPilotPhase;printf("PHASE %.3f %s %lu from%ld to%ld at%.3f,%.3f coachSpeed%.3f open%.3f dwell%.3f\n",w.elapsed,rider.identifier.UTF8String,(unsigned long)wasPhase,(long)origin.integerValue,(long)target.integerValue,rider.position.x,rider.position.y,coach.speed,coach.bus.opening,coach.bus.dwell);if(shots)CaptureRealTransit(w,rider,coach,[NSString stringWithFormat:@"stage-%lu",(unsigned long)wasPhase],shots,&view,&renderer);}
     if(coach.bus.opening>.95f&&coach.bus.dwell>0&&lastStop!=coach.bus.next){lastStop=coach.bus.next;printf("STOP %.3f %s actual signed%ld target%ld at%.3f,%.3f\n",w.elapsed,coach.identifier.UTF8String,(long)[net transitAnchorAtSign:coach.bus.stops[coach.bus.next].sign].integerValue,(long)target.integerValue,coach.position.x,coach.position.y);}if(coach.bus.opening<.1f)lastStop=-1;
     if(i%1800==0)ObserveCoachQueue(w,[NSSet setWithObject:coach.identifier]);
     if(!w.transitPilotResident){if(w.transitAlightedCount>land){HCheck(rider.activity==HActivityOnFoot&&!rider.vehicleIdentifier&&rider.agenda==sameAgenda&&sameAgenda.current==target.integerValue);printf("VERIFIED %.3f %s %s true origin%ld arrival%ld odo%.2fm steps%lu maxFoot%.4f maxRide%.4f resumedGoal%ld kind%ld workplace%ld home%ld intended%ld\n",w.elapsed,rider.identifier.UTF8String,coach.identifier.UTF8String,(long)origin.integerValue,(long)sameAgenda.current,odo,(unsigned long)steps,maxFloorStep,maxRideStep,(long)sameAgenda.goal,(long)sameAgenda.destination,(long)sameAgenda.work,(long)sameAgenda.home,sameAgenda.commuteAddress?(long)sameAgenda.commuteAddress.integerValue:-1L);landed=rider;atLand=landed.position;landedTime=w.elapsed;reported=NO;if(shots)CaptureRealTransit(w,rider,coach,@"resumed",shots,&view,&renderer);}rider=nil;sameAgenda=nil;coach=nil;wasPhase=0;}}
   if(landed&&!reported&&simd_distance(landed.position,atLand)>.76f){reported=YES;printf("WALKED %.3f %s %.2fm from actual curb after %.2fs visits%lu nowGoal%ld active%d\n",w.elapsed,landed.identifier.UTF8String,simd_distance(landed.position,atLand),w.elapsed-landedTime,(unsigned long)landed.agenda.completedTrips,(long)landed.agenda.goal,[w.npcs containsObject:landed]);}
   if(getenv("HARBOR_NO_INTERACTION")&&i%1800==0)ObserveCoachQueue(w,[NSSet setWithObject:@"bus-1-0"]);
   if(!attempted&&rider&&rider.activity==HActivityRiding&&rider.agenda.commuteAddress.integerValue==49568){attempted=YES;subject=rider.identifier;originalAgenda=rider.agenda;originalAddress=originalAgenda.commuteAddress;originalTrips=originalAgenda.completedTrips;
        // An observer runs on the real original city footways; do not move the
        // commuter, the coach or the camera stream position. The final waypoint is
        // a public sidewalk 21.6m away from the office, not the actual entrance.
        const int anchors[]={29527,2416,2456,2489,2521,2554,2594,3614,34160,13106,13150,42922,43007,13927,13975};
        NSMutableArray *steps=[NSMutableArray array];BOOL valid=YES;
        for(int n=1;n<15;n++){NSMutableDictionary *cross=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];NSArray *leg=[net path:anchors[n-1] to:anchors[n] gates:cross nodesAt:nodes];if(leg.count<2){printf("No verified public observer path %d->%d\n",anchors[n-1],anchors[n]);valid=NO;break;}for(NSUInteger q=0;q<leg.count;q++){if(steps.count&&q==0)continue;[steps addObject:leg[q]];if(cross[@(q)])signals[@(steps.count-1)]=cross[@(q)];}}
        if(valid){voyage=steps.copy;cursor=0;}printf("Observer tracking existing chosen commuter through normal move input only: %s to %ld, %lu safe points\n",subject.UTF8String,(long)originalAddress.integerValue,(unsigned long)voyage.count);
    }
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