// Native game acceptance. The player observes a public footway. No resident,
 // coach, route, steering or schedule is injected or changed.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
#define Require(x) HCheck(x)
BOOL H97AfterObservedBoarding=NO;
@interface HWalkNetwork (ArrivalStreamRead)
- (HRemoteWalker)state:(NSNumber *)seed time:(float)time;
@end
@interface HWalkAgenda (ArrivalRead) @property(nonatomic,readonly) NSInteger current,lastNode,goal,home,work,commutePurpose;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@property(nonatomic,readonly) HWalkTransitOffer *intendedTransitLeg;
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
    if(!view){view=HTestRenderer(world);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];Require(view&&renderer);
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;*viewRef=view;*rendererRef=renderer;}
    SCNNode *orientation=SCNNode.node;orientation.simdPosition=eye;[orientation simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=orientation.simdTransform;CGSize size=CGSizeMake(960,540);
    [view updateWorld:world dt:1.f/30 viewport:size cameraPose:&pose];[SCNTransaction flush];
    NSImage *img=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:img.TIFFRepresentation];NSData *jpg=[bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.80}];
    NSString *filename=[NSString stringWithFormat:@"%@-%@-%@-%.1fs.jpg",phase,bus.identifier,person.identifier,world.elapsed];Require(jpg&&[jpg writeToURL:[dir URLByAppendingPathComponent:filename] atomically:YES]);
    printf("ACTUAL street witness %s, person (%.3f, %.3f) vehicle (%.3f, %.3f), native time %.3fs\n",filename.UTF8String,person.position.x,person.position.y,bus.position.x,bus.position.y,world.elapsed);
}

static float NativeHullGap(HCar *a,HCar *b) {
    simd_float2 x=HForward(a.yaw),y=HForward(b.yaw),r={-x.y,x.x},t={-y.y,y.x},d=b.position-a.position;
    simd_float2 A=a.model.halfSize,B=b.model.halfSize,q[]={x,r,y,t};float gap=-INFINITY;
    for(int j=0;j<4;j++)gap=fmaxf(gap,fabsf(simd_dot(d,q[j]))-(A.y*fabsf(simd_dot(x,q[j]))+A.x*fabsf(simd_dot(r,q[j]))+B.y*fabsf(simd_dot(y,q[j]))+B.x*fabsf(simd_dot(t,q[j]))));
    return gap;
}

int main(int argc,char **argv){@autoreleasepool{
    Require(argc==3&&MTLCreateSystemDefaultDevice());FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*evidence=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSDictionary *env=NSProcessInfo.processInfo.environment;BOOL full=[env[@"HARBOR_DISPLAY"] boolValue];
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
    HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    HWorld *world=[session valueForKey:@"game"]; // existing NavigationReview inspection; no game setting is written
    Require(session&&world&&world.transitPassengerPilotEnabled&&world.transitSchedulePilotEnabled&&world.transitBendConnectorsEnabled);
    Require([world.serviceResponseReview[@"enabled"] boolValue] && ![world startScheduledPassengers]);
    NSArray *choices=[NSJSONSerialization JSONObjectWithData:[env[@"HARBOR_BOARD_CANDIDATES"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    Require(choices.count&&world.ambientPopulationEnabled);simd_float2 stance={0};BOOL valid=NO;
    for(NSArray *pair in choices){simd_float2 pt;Require(HPoint(pair,&pt));NSNumber *base=[world.city groundSurfaceAt:pt];
        if(base&&![world.city blocks:pt radius:.38f altitude:base.floatValue travelHeight:base]){stance=pt;valid=YES;break;}}
    Require(valid);[world.player enter:HActivityOnFoot vehicle:nil at:stance];world.checkpointingEnabled=NO;
    printf("NATIVE SESSION stock default, civic default true, observer %.3f,%.3f; original 60Hz physics, display integration=%d.\n",stance.x,stance.y,full);
    void (^step)(void)=^{if(full)[session tick:1.f/30 input:(HarborInput){0} viewport:CGSizeMake(960,540)];
        else{[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];}};
    NSArray *legal=world.transitBoardableLegs;Require(legal.count>0);
    NSMutableDictionary *routes=[NSMutableDictionary dictionary],*flows=[NSMutableDictionary dictionary],*drivers=[NSMutableDictionary dictionary];
    for(HCar *c in world.cars)if(c.bus){routes[c.identifier]=c.patrol.route;flows[c.identifier]=c.flow;drivers[c.identifier]=c.civilianDriver;}
    Require(routes.count==6);
    HPerson *r=nil;HWalkAgenda *agenda=nil;NSString *identity=nil,*appearance=nil;HCar *coach=nil;
    HRenderer *view=nil;SCNRenderer *renderer=nil;BOOL planned=NO,foot=YES;int phase=0,deadline=720*30;
    NSUInteger previousAlights=0;float travel=0,minGap=INFINITY;simd_float2 prior={0},oldCoach={0},oldPark={0};float prevYaw=0,prevParkYaw=0,prevGap=0;
    BOOL nearBefore=NO,approached=NO,passed=NO;NSUInteger samples=0;NSInteger originStop=-1,exitStop=-1;NSNumber *origin=nil,*destination=nil;
 BOOL watchedBusAtOrigin=NO,watchedBusPassed=NO,watchedBusAtExit=NO,enteredRoad=NO,reachedFarCurb=NO,sawOriginal=NO;HPerson *ped=nil;float mark=0,odoStep=0;simd_float2 prevWatched={0};
    HWalkNetwork *trackingNet=[world valueForKey:@"walkNetwork"];
    for(int tick=0;tick<MIN(deadline,460*30);tick++)@autoreleasepool {
        step();Require(!world.transitPilotFault);
        if(!H97AfterObservedBoarding&&getenv("H97_PAIR")&&world.transitBoardedCount>0){H97AfterObservedBoarding=YES;printf("CAUSAL-START %.3f passenger %s; same signed boarding observed, allowing local crossing escape\n",world.elapsed,world.transitPilotResident.UTF8String);}
if(getenv("HARBOR_CONFLICT_TRACE")){
     HCar *co=nil;for(HCar*c in world.cars)if([c.identifier isEqual:@"bus-1-1"])co=c;HCheck(co&&co.bus);
     if(co.bus.opening>.95f&&co.bus.dwell>0){NSNumber *pole=[trackingNet transitAnchorAtSign:co.bus.stops[co.bus.next].sign];if(pole.intValue==49926)watchedBusAtOrigin=YES;if(pole.intValue==49925&&watchedBusPassed)watchedBusAtExit=YES;}
     if(watchedBusAtOrigin&&co.position.y< -150.f&&co.position.x>833&&co.position.x<837)watchedBusPassed=YES;
     HPerson *o=nil;for(HPerson *x in world.npcs)if([x.identifier isEqual:@"resident-41280"])o=x;
     if(o&&o.activity==HActivityOnFoot){if(ped==o){float d=simd_distance(prevWatched,o.position);odoStep=fmaxf(odoStep,d);HCheck(d<.09f);}ped=o;prevWatched=o.position;sawOriginal=YES;
      if(o.agenda.lastNode==43080&&o.position.x<841.6f&&o.position.x>818.3&&fabsf(o.position.y+140.9)<1.1){enteredRoad=YES;mark=fmaxf(mark,842-o.position.x);}
      if(enteredRoad&&o.agenda.lastNode==43081)reachedFarCurb=YES;
     }else ped=nil;
     if(tick%900==0){printf("NATIVE-TRACK %.3f watched-bus origin%d physically-crossed%d destination-open%d actual(%.3f %.3f) original-person-seen%d committed%d reached-opposite-curb%d max-progress%.3f max-step%.3f at(%.3f %.3f) lastNode%ld originalGoal%ld active%d\n",world.elapsed,watchedBusAtOrigin,watchedBusPassed,watchedBusAtExit,co.position.x,co.position.y,sawOriginal,enteredRoad,reachedFarCurb,mark,odoStep,ped.position.x,ped.position.y,(long)ped.agenda.lastNode,(long)ped.agenda.goal,!!ped);fflush(stdout);}
   }

        HCar *co=nil,*park=nil;NSUInteger buses=0;
        for(HCar *c in world.cars){if(c.bus){buses++;Require(c.patrol.route==routes[c.identifier]&&[c.flow isEqual:flows[c.identifier]]&&c.civilianDriver==drivers[c.identifier]);}
            if([c.identifier isEqual:@"bus-1-1"])co=c;else if([c.identifier isEqual:@"parked-897"])park=c;}
        Require(buses==6);
        if(co&&park&&simd_distance(park.position,co.position)<20){
            float g=NativeHullGap(co,park),bound=g;if(nearBefore){
                float shift=simd_distance(oldCoach,co.position)+simd_distance(oldPark,park.position)+simd_length(co.model.halfSize)*fabsf(HShortAngle(co.yaw-prevYaw))
                  +simd_length(park.model.halfSize)*fabsf(HShortAngle(park.yaw-prevParkYaw));
                bound=fminf(g,prevGap)-.5f*shift;}
            Require(bound>.15f);minGap=fminf(minGap,bound);samples++;
            float progress=simd_dot(park.position-co.position,HForward(park.yaw));if(progress>6)approached=YES;if(approached&&progress< -6)passed=YES;
            oldCoach=co.position;oldPark=park.position;prevYaw=co.yaw;prevParkYaw=park.yaw;prevGap=g;nearBefore=YES;
        }else nearBefore=NO;
        if(world.transitPilotResident){
            HPerson *actual=nil;for(HPerson *p in world.npcs)if([p.identifier isEqual:world.transitPilotResident]){Require(!actual);actual=p;}
            Require(actual&&actual.agenda&&actual.transitPilot);
            if(!r){
                r=actual;identity=r.identifier.copy;appearance=r.appearance.copy;agenda=r.agenda;planned=agenda.plannedTransit;foot=YES;prior=r.position;travel=0;
                for(HCar *c in world.cars)if([c.identifier isEqual:world.transitPilotBus]){coach=c;break;}
                Require(coach&&[identity hasPrefix:@"resident-"]&&agenda.destination==HWalkTransit);
                originStop=coach.bus.next;origin=@(agenda.goal);exitStop=(originStop+1)%coach.bus.stops.count;destination=nil;
                if(agenda.commuteAddress){
                    // Ordinary station errands still require the next stop below. An
                    // actual work/home contract may stay on this original coach across
                    // intermediate stops. Bind its observed ticket before it moves.
                    HWalkTransitOffer *t=agenda.intendedTransitLeg;HWalkNetwork *net=[world valueForKey:@"walkNetwork"];
                    HCheck(t.commuteOnly&&[t.serviceNumber isEqual:coach.bus.serviceNumber]&&
                        ([t.origin isEqual:origin]||[t.alternateOrigin isEqual:origin]));
                    HCheck([t.origin isEqual:[net transitAnchorAtSign:coach.bus.stops[originStop].sign]]);
                    HCheck((agenda.commutePurpose==HWalkWork&&agenda.commuteAddress.integerValue==agenda.work)||
                           (agenda.commutePurpose==HWalkHome&&agenda.commuteAddress.integerValue==agenda.home));
                    exitStop=t.alightingIndex;HCheck(exitStop>=0&&exitStop<(NSInteger)coach.bus.stops.count&&exitStop!=originStop);
                    destination=[net transitAnchorAtSign:coach.bus.stops[exitStop].sign];HCheck([destination isEqual:t.destination]);
                    HCheck(simd_distance(r.position,[net transitAnchorPosition:origin])<.13f);
                } else
                for(NSDictionary *leg in legal)if([leg[@"bus"] isEqual:coach.identifier]&&[leg[@"fromStop"] integerValue]==originStop
                         &&([leg[@"origin"] isEqual:origin]||[leg[@"alternateOrigin"] isEqual:origin])&&[leg[@"nextStop"] integerValue]==exitStop){
                    // The resident physically occupies one exact surveyed place. The
                    // public pole identifies a service; it need not be that place.
                    HWalkNetwork *net=[world valueForKey:@"walkNetwork"];
                    NSNumber *pole=[net transitAnchorAtSign:coach.bus.stops[originStop].sign];
                    Require([leg[@"origin"] isEqual:pole]);
                    if(![pole isEqual:origin])Require([[net reservePadAtStop:pole] isEqual:origin]);
                    Require(simd_distance(r.position,[net transitAnchorPosition:origin])<.13f);
                    destination=leg[@"destination"];
                }
                Require(destination&&![origin isEqual:destination]);previousAlights=world.transitAlightedCount;deadline=MIN(30*1800,MAX(deadline,tick+30*1000));
            }
            Require(r==actual&&r.agenda==agenda&&[r.appearance isEqual:appearance]&&[r.identifier isEqual:identity]&&[world.transitPilotBus isEqual:coach.identifier]);
            float d=simd_distance(prior,r.position);Require(d<((foot&&r.activity==HActivityOnFoot)?.09f:1.1f));travel+=d;prior=r.position;foot=r.activity==HActivityOnFoot;
            if(phase!=(int)world.transitPilotPhase){
                phase=(int)world.transitPilotPhase;
                if(phase==2||phase==4)Require(coach.bus.opening>.89f&&fabsf(coach.speed)<.05f&&coach.bus.next==(phase==2?originStop:exitStop));
                if(phase==3)Require(r.activity==HActivityRiding&&[coach.identifier isEqual:r.vehicleIdentifier]);
                CaptureRealTransit(world,r,coach,[NSString stringWithFormat:@"stage-%d",phase],evidence,&view,&renderer);
                printf("ACTUAL stage=%d t=%.3f actor=%s bus=%s service=%s anchors=%d->%d scheduled=%d\n",phase,world.elapsed,identity.UTF8String,coach.identifier.UTF8String,coach.bus.serviceNumber.UTF8String,origin.intValue,destination.intValue,planned);fflush(stdout);
            }
        }else if(r){
            if(world.transitAlightedCount>previousAlights){
                Require(r.agenda==agenda&&[r.appearance isEqual:appearance]&&!r.transitPilot&&!r.vehicleIdentifier&&r.activity==HActivityOnFoot&&travel>40&&simd_distance(prior,r.position)<.09f);
                simd_float2 exit=r.position;BOOL walked=NO;
                BOOL cold=NO; NSUInteger trips=agenda.completedTrips; NSInteger trueGoal=agenda.goal;
                Require(agenda.current==destination.integerValue&&agenda.lastNode==destination.integerValue);
                for(int j=0;j<18*30&&!walked;j++){
                    if(![world.npcs containsObject:r]){cold=YES;break;}
                    simd_float2 was=r.position;step();Require(simd_distance(was,r.position)<.09f);walked=simd_distance(r.position,exit)>.75f;
                }
                if(cold){
                    // The coach can carry someone beyond the normal 154m streaming radius
                    // of a stationary observer. Verify the same trip at the actual signed
                    // exit; never expect a culled actor to keep traversing the visible scene.
                    HWalkNetwork *net=[world valueForKey:@"walkNetwork"];
                    HRemoteWalker state=[net state:@(agenda.seed) time:world.elapsed];
                    Require(simd_distance(world.player.position,r.position)>154&&r.agenda==agenda&&[r.identifier isEqual:identity]);
                    for(HPerson *other in world.npcs)Require(![other.identifier isEqual:identity]);
                    Require(state.node==agenda.lastNode&&state.node==destination.integerValue&&state.home==agenda.home&&state.work==agenda.work&&state.trips==trips);
                    if(agenda.commuteAddress){
                        Require(state.commuteEgress&&state.commuteAddressPlusOne==agenda.commuteAddress.integerValue+1&&state.commutePurpose==agenda.commutePurpose&&!state.pending);
                    } else {
                        Require(r.patrol&&state.pending&&state.goal==trueGoal&&state.goal!=state.node&&state.kind==agenda.destination&&state.arrival>world.elapsed);
                    }
                    printf("ACTUAL complete cold handoff %s from %ld to real exit %ld true goal %ld home/work %ld/%ld logical node %d, original coach service %s; distant physical walk not claimed.\n",identity.UTF8String,(long)origin.integerValue,(long)destination.integerValue,(long)trueGoal,(long)agenda.home,(long)agenda.work,state.node,coach.bus.serviceNumber.UTF8String);
                    return 5;
                }
                Require(walked&&r.patrol&&[world.npcs containsObject:r]&&r.agenda==agenda);
                CaptureRealTransit(world,r,coach,@"resumed",evidence,&view,&renderer);
                printf("ACTUAL complete actor=%s bus=%s service=%s from=%d/%ld to=%d/%ld distance=%.2f at=%.3f planned=%d curbPairSamples=%lu curbPassed=%d curbLowerBound=%.3f\n",identity.UTF8String,coach.identifier.UTF8String,coach.bus.serviceNumber.UTF8String,origin.intValue,(long)originStop,destination.intValue,(long)exitStop,travel,world.elapsed,planned,(unsigned long)samples,passed,minGap);
                return planned?0:3;
            }
            r=nil;agenda=nil;coach=nil;phase=0;
        }
    }
    NSUInteger boarded=world.transitBoardedCount,alighted=world.transitAlightedCount;
    fprintf(stderr,"NO NATURAL TRANSFER in %.2fs boarded=%lu alighted=%lu stillAboard=%d matchedWaitTicks=%lu deniedGeometry=%lu deniedTime=%lu actor=%s bus=%s phase=%ld; no actor, timetable, traffic or cap override.\n",world.elapsed,(unsigned long)boarded,(unsigned long)alighted,boarded>alighted,(unsigned long)world.transitMatchedWaits,(unsigned long)world.transitRejectedGeometry,(unsigned long)world.transitRejectedTime,world.transitPilotResident.UTF8String?:"none",world.transitPilotBus.UTF8String?:"none",(long)world.transitPilotPhase);
    // A genuine absence is not a stalled real person. No unrelated success
    // can cover a rider still aboard after the extended 1000-second window.
    return boarded>alighted?4:2;
}}
