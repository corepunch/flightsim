#import "Checks.h"
#import "Common.h"
@interface HWalkNetwork (ZebraProbe)
- (HPerson *)blocker:(HPerson *)p at:(simd_float2)q;
@end
@interface HWalkAgenda (PassiveCommuterStudy)
@property(nonatomic,readonly) NSInteger goal,home,work,current,lastNode,commutePhase,commutePurpose;
@property(nonatomic,readonly) BOOL visiting,dwelling;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@property(nonatomic,readonly) HWalkTransitOffer *intendedTransitLeg;
@end
#import <Metal/Metal.h>
@interface HWalkNetwork (PhysicalObserver)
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
 BOOL followInputs=getenv("HARBOR_FOLLOW_PUBLIC")!=NULL; NSArray *voyage=nil;NSMutableDictionary *signals=[NSMutableDictionary dictionary];NSUInteger cursor=0;BOOL attempted=NO,againstSignal=NO;float pedestrianDistance=0;NSMutableDictionary *trafficCrossings=[NSMutableDictionary dictionary];NSMutableSet *crossedPeople=[NSMutableSet set];
 BOOL watchedBusAtOrigin=NO,watchedBusPassed=NO,watchedBusAtExit=NO,enteredRoad=NO,reachedFarCurb=NO,sawOriginal=NO;HPerson *ped=nil;BOOL leftLanding=NO;float mark=0,odoStep=0;simd_float2 prevWatched={0};
 if(getenv("HARBOR_NO_INTERACTION")) w.transitPassengerPilotEnabled=NO; 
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
   if((followInputs&&i%1800==0)||(!attempted&&i==1))printf("OBSERVER %.3f position%.2f,%.2f physically-walked%.2fm waypoints%lu/%lu\n",w.elapsed,w.player.position.x,w.player.position.y,pedestrianDistance,(unsigned long)cursor,(unsigned long)voyage.count);
if(getenv("HARBOR_CONFLICT_TRACE")){
     // Track crossings at this specific physical zebra. A pass at another
     // parallel street cannot satisfy it, even with the same stable identity.
     for(HPerson *person in w.npcs)if(person.activity==HActivityOnFoot&&person.agenda){
         HWalkAgenda *a=person.agenda;simd_float2 pp=person.position;NSString *key=person.identifier;
         if(fabsf(pp.y+140.9f)>2.0f){[trafficCrossings removeObjectForKey:key];continue;}
         int phase=[trafficCrossings[key] intValue];BOOL east=a.lastNode==43080,west=a.lastNode==43081;
         if(!phase&&east&&pp.x>840.4f&&pp.x<842.4f)phase=1;
         else if(!phase&&west&&pp.x<819.6f&&pp.x>817.6f)phase=-1;
         if(phase==1&&east&&pp.x<831&&pp.x>822)phase=2;
         if(phase==-1&&west&&pp.x>829&&pp.x<838)phase=-2;
         if((phase==2&&west&&pp.x<818.9f)||(phase==-2&&east&&pp.x>841.1f)){
             if(![crossedPeople containsObject:key])printf("TRUE-CROSS %s t%.3f original-zebra3164 side%d goal%ld graph%ld at%.3f %.3f\n",key.UTF8String,w.elapsed,phase,(long)a.goal,(long)a.lastNode,pp.x,pp.y);
             [crossedPeople addObject:key];phase=0;
         }
         if(phase)trafficCrossings[key]=@(phase);else[trafficCrossings removeObjectForKey:key];
     }
     HCar *co=nil;for(HCar*c in w.cars)if([c.identifier isEqual:@"bus-1-1"])co=c;HCheck(co&&co.bus);
     if(co.bus.opening>.95f&&co.bus.dwell>0){NSNumber *pole=[net transitAnchorAtSign:co.bus.stops[co.bus.next].sign];if(pole.intValue==49926)watchedBusAtOrigin=YES;if(pole.intValue==49925&&watchedBusPassed)watchedBusAtExit=YES;}
     if(watchedBusAtOrigin&&co.position.y< -150.f&&co.position.x>833&&co.position.x<837)watchedBusPassed=YES;
     HPerson *o=nil;for(HPerson *x in w.npcs)if([x.identifier isEqual:@"resident-41280"])o=x;
     if(o&&o.activity==HActivityOnFoot){if(ped==o){float d=simd_distance(prevWatched,o.position);odoStep=fmaxf(odoStep,d);HCheck(d<.09f);}ped=o;prevWatched=o.position;sawOriginal=YES;
      if(o.agenda.lastNode==43080&&o.position.x<841.6f&&o.position.x>818.3&&fabsf(o.position.y+140.9f)<1.1f){enteredRoad=YES;mark=fmaxf(mark,842-o.position.x);}
      if(enteredRoad&&[crossedPeople containsObject:o.identifier])reachedFarCurb=YES;
      if(reachedFarCurb&&o.agenda.goal==49576&&o.agenda.lastNode!=43080&&o.position.x<822.7f&&(o.position.y> -136.8f||o.position.x<813.5f)&&!leftLanding){
          leftLanding=reachedFarCurb=YES;printf("EXIT-DEPARTED original resident %s t%.3f goal%ld graph%ld pos%.3f %.3f step%.4f\n",o.identifier.UTF8String,w.elapsed,(long)o.agenda.goal,(long)o.agenda.lastNode,o.position.x,o.position.y,odoStep);}

     }else ped=nil;
     if(i%600==0&&o){HPatrol *rp=o.patrol;HWalkAgenda *ag=o.agenda;
       NSInteger h=rp.next,back=[[ag valueForKey:@"retreat"] integerValue],aidx=back>=0?back:h;
       simd_float2 aim=(rp&&aidx>=0&&aidx<(NSInteger)rp.route.count)?HVec(rp.route[aidx]):o.position;
       simd_float2 delta=aim-o.position;float len=simd_length(delta);simd_float2 next=o.position+(len>.0001f?fminf(.028f,len)*delta/len:(simd_float2){0,0});
       HPerson *blocked=[net blocker:o at:next];HPerson *yield=[ag valueForKey:@"yieldTo"];
       printf("EXIT-ROOT t%.3f goal%ld graph%ld, next%ld/%lu, target %.3f,%.3f back%ld pos%.3f,%.3f sp%.3f yaw%.3f person%s yield%s traffic%d waiting%d crossing%d age%.1f\n",w.elapsed,(long)ag.goal,(long)ag.lastNode,(long)h,(unsigned long)rp.route.count,aim.x,aim.y,(long)back,o.position.x,o.position.y,o.speed,o.yaw,blocked.identifier.UTF8String?:"-",yield.identifier.UTF8String?:"-",[[ag valueForKey:@"trafficHolding"]boolValue],rp.waiting,!!rp.crossing,[[ag valueForKey:@"blockedAge"]floatValue]);
       if(i%1800==0&&rp&&len<4.f&&o.position.x<842.5f){for(NSInteger j=MAX(0,h-2);j<MIN((NSInteger)rp.route.count,h+4);j++){simd_float2 q=HVec(rp.route[j]);NSNumber *node=[[ag valueForKey:@"nodesAt"] objectForKey:@(j)];printf("EXIT-POLY %ld %.2f %.2f node%ld\n",(long)j,q.x,q.y,(long)(node?node.integerValue:-1));}
          for(HPerson *n in w.npcs)if(n!=o&&n.activity==HActivityOnFoot&&simd_distance_squared(o.position,n.position)<9){HWalkAgenda *b=n.agenda;printf("EXIT-NEIGHBOR %s %.3f %.3f sp%.2f yaw%.3f graph%ld goal%ld retreat%ld dwell%d kind%ld far%s intended%s dated%s commute%ld workplace%ld home%ld\n",n.identifier.UTF8String,n.position.x,n.position.y,n.speed,n.yaw,(long)b.lastNode,(long)b.goal,(long)[[b valueForKey:@"retreat"] integerValue],b.dwelling,(long)b.destination,[[[b valueForKey:@"farStation"] description] UTF8String]?:"-",[[b.intendedTransitLeg.origin description] UTF8String]?:"-",[[[[b valueForKey:@"transitOffer"] valueForKey:@"origin"] description] UTF8String]?:"-",(long)b.commutePhase,(long)b.work,(long)b.home);}
          for(HCar *c in w.cars)if([c bodyDistanceTo:o.position]<4)printf("EXIT-CAR %s pos%.2f %.2f speed%.2f hullgap%.2f\n",c.identifier.UTF8String,c.position.x,c.position.y,c.speed,[c bodyDistanceTo:o.position]);
       }
     }
     if(i%1800==0){printf("NATIVE-TRACK %.3f watched-bus origin%d physically-crossed%d destination-open%d actual(%.3f %.3f) original-person-seen%d committed%d reached-opposite-curb%d max-progress%.3f max-step%.3f at(%.3f %.3f) lastNode%ld originalGoal%ld active%d\n",w.elapsed,watchedBusAtOrigin,watchedBusPassed,watchedBusAtExit,co.position.x,co.position.y,sawOriginal,enteredRoad,reachedFarCurb,mark,odoStep,ped.position.x,ped.position.y,(long)ped.agenda.lastNode,(long)ped.agenda.goal,!!ped);fflush(stdout);}
   }
   if(w.transitPilotResident && !rider){id trip=[w valueForKey:@"transitPassenger"];rider=[trip valueForKey:@"person"];coach=[trip valueForKey:@"car"];origin=[trip valueForKey:@"origin"];target=[trip valueForKey:@"destination"];HCheck(rider&&coach&&origin&&target);sameAgenda=rider.agenda;look=rider.appearance;prev=rider.position;busPrev=coach.position;wasFoot=rider.activity==HActivityOnFoot;steps=0;odo=maxFloorStep=maxRideStep=0;
     printf("TICKET %.3f %s %s route%s from%ld to%ld expect-goal%ld planned%d dwellLeft%.2f\n",w.elapsed,rider.identifier.UTF8String,coach.identifier.UTF8String,coach.bus.serviceNumber.UTF8String,(long)origin.integerValue,(long)target.integerValue,(long)(sameAgenda.commuteAddress?sameAgenda.commuteAddress.integerValue:-1),sameAgenda.plannedTransit,coach.bus.dwell);}
   if(rider){HCheck(rider.agenda==sameAgenda&&[rider.appearance isEqual:look]);BOOL foot=rider.activity==HActivityOnFoot;float move=simd_distance(prev,rider.position);if(foot||wasFoot){maxFloorStep=fmaxf(maxFloorStep,move);HCheck(move<.091f);}else{maxRideStep=fmaxf(maxRideStep,move);HCheck(move<1.10f);}if(!foot)HCheck([rider.vehicleIdentifier isEqual:coach.identifier]);odo+=simd_distance(busPrev,coach.position);busPrev=coach.position;prev=rider.position;wasFoot=foot;++steps;
     if(w.transitPilotPhase&&w.transitPilotPhase!=wasPhase){wasPhase=w.transitPilotPhase;printf("PHASE %.3f %s %lu from%ld to%ld at%.3f,%.3f coachSpeed%.3f open%.3f dwell%.3f\n",w.elapsed,rider.identifier.UTF8String,(unsigned long)wasPhase,(long)origin.integerValue,(long)target.integerValue,rider.position.x,rider.position.y,coach.speed,coach.bus.opening,coach.bus.dwell);if(shots)CaptureRealTransit(w,rider,coach,[NSString stringWithFormat:@"stage-%lu",(unsigned long)wasPhase],shots,&view,&renderer);}
     if(coach.bus.opening>.95f&&coach.bus.dwell>0&&lastStop!=coach.bus.next){lastStop=coach.bus.next;if([[net transitAnchorAtSign:coach.bus.stops[coach.bus.next].sign] isEqual:target]) {
        NSNumber *q=[net reservePadAtStop:target],*ex=[net exitPadAtStop:target];printf("BAYS signed%ld queue%ld exitOnly%ld available%s\n",(long)target.integerValue,(long)q.integerValue,(long)ex.integerValue,[[net availableLandingsForStop:target except:rider].description UTF8String]);
        for(HPerson *p in w.npcs)if(p!=rider&&p.agenda&&(p.agenda.goal==target.integerValue||(q&&p.agenda.goal==q.integerValue)||(ex&&p.agenda.goal==ex.integerValue)))
            printf("BAY-OWNER %s actual-goal%ld delta%.3f reserved-at-destination%d\n",p.identifier.UTF8String,(long)p.agenda.goal,simd_distance(p.position,[net transitAnchorPosition:@(p.agenda.goal)]),p.agenda.dwelling);
     }printf("STOP %.3f %s actual signed%ld target%ld at%.3f,%.3f\n",w.elapsed,coach.identifier.UTF8String,(long)[net transitAnchorAtSign:coach.bus.stops[coach.bus.next].sign].integerValue,(long)target.integerValue,coach.position.x,coach.position.y);}if(coach.bus.opening<.1f)lastStop=-1;
     if(i%1800==0)ObserveCoachQueue(w,[NSSet setWithObject:coach.identifier]);
     if(!w.transitPilotResident){if(w.transitAlightedCount>land){HCheck(rider.activity==HActivityOnFoot&&!rider.vehicleIdentifier&&rider.agenda==sameAgenda&&([@(sameAgenda.current) isEqual:target]||[@(sameAgenda.current) isEqual:[net reservePadAtStop:target]]||[@(sameAgenda.current) isEqual:[net exitPadAtStop:target]]));printf("LANDING signed%ld physical%ld\n",(long)target.integerValue,(long)sameAgenda.current);printf("VERIFIED %.3f %s %s true origin%ld arrival%ld odo%.2fm steps%lu maxFoot%.4f maxRide%.4f resumedGoal%ld kind%ld workplace%ld home%ld intended%ld\n",w.elapsed,rider.identifier.UTF8String,coach.identifier.UTF8String,(long)origin.integerValue,(long)sameAgenda.current,odo,(unsigned long)steps,maxFloorStep,maxRideStep,(long)sameAgenda.goal,(long)sameAgenda.destination,(long)sameAgenda.work,(long)sameAgenda.home,sameAgenda.commuteAddress?(long)sameAgenda.commuteAddress.integerValue:-1L);landed=rider;atLand=landed.position;landedTime=w.elapsed;reported=NO;if(shots)CaptureRealTransit(w,rider,coach,@"resumed",shots,&view,&renderer);}rider=nil;sameAgenda=nil;coach=nil;wasPhase=0;}}
   if(landed&&!reported&&simd_distance(landed.position,atLand)>.76f){reported=YES;printf("WALKED %.3f %s %.2fm from actual curb after %.2fs visits%lu nowGoal%ld active%d\n",w.elapsed,landed.identifier.UTF8String,simd_distance(landed.position,atLand),w.elapsed-landedTime,(unsigned long)landed.agenda.completedTrips,(long)landed.agenda.goal,[w.npcs containsObject:landed]);}
   if(getenv("HARBOR_NO_INTERACTION")&&i%1800==0)ObserveCoachQueue(w,[NSSet setWithObject:@"bus-1-0"]);
   if(followInputs&&!attempted&&rider&&rider.activity==HActivityRiding){attempted=YES;
        // Move only the examiner, via ordinary controls and signed original
        // footways after actual boarding. Never set passenger position or focus.
        const int anchorsLong[]={29527,2416,2456,2489,2521,2554,2594,3614,34160,13106,13150,42922,43007,13927,13975};
        const int anchorsShort[]={29527,29563};BOOL adjacent=target.intValue==49902;
        const int *anchors=adjacent?anchorsShort:anchorsLong;int count=adjacent?2:15;
        NSMutableArray *steps=[NSMutableArray array];BOOL valid=YES;
        for(int n=1;n<count;n++){NSMutableDictionary *cross=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];NSArray *leg=[net path:anchors[n-1] to:anchors[n] gates:cross nodesAt:nodes];if(leg.count<2){printf("No verified public observer path %d->%d\n",anchors[n-1],anchors[n]);valid=NO;break;}for(NSUInteger q=0;q<leg.count;q++){if(steps.count&&q==0)continue;[steps addObject:leg[q]];if(cross[@(q)])signals[@(steps.count-1)]=cross[@(q)];}}
        if(valid){voyage=steps.copy;cursor=0;}printf("Observer tracking actual chosen commuter via move input only: %s to signed%ld, %lu safe points\n",rider.identifier.UTF8String,(long)target.integerValue,(unsigned long)voyage.count);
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
 if(getenv("HARBOR_CONFLICT_TRACE"))printf("EXIT-END saw%d admitted%d cleared-land%d original-goal%d true-board-station%d bus-passed%d unforced-stop-open%d maxRealStep%.4f\n",sawOriginal,enteredRoad,leftLanding,ped.agenda.goal==49576,watchedBusAtOrigin,watchedBusPassed,watchedBusAtExit,odoStep);
 if(getenv("HARBOR_CONFLICT_TRACE"))printf("TRUE-CROSS-COUNT %lu original41280=%d retained-work=%ld\n",(unsigned long)crossedPeople.count,[crossedPeople containsObject:@"resident-41280"],(long)ped.agenda.work);
 printf("RESULT origin %d cohort%lu assigned-distant%lu natural-purpose%lu reserved-near%lu waiting%lu boarded%lu alighted%lu social-egress%lu physically-original-goals%lu geometry-refusals%lu time-refusals%lu\n",node,(unsigned long)addresses.count,(unsigned long)distant.count,(unsigned long)seen.count,(unsigned long)held.count,(unsigned long)wait.count,(unsigned long)board,(unsigned long)land,(unsigned long)egress.count,(unsigned long)arrived.count,(unsigned long)w.transitRejectedGeometry,(unsigned long)w.transitRejectedTime);return 0;
}}