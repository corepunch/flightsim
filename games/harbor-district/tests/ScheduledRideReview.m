// Native game acceptance. The player observes a public footway. No resident,
 // coach, route, steering or schedule is injected or changed.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
#define Require(x) HCheck(x)
@interface HWalkNetwork (ArrivalStreamRead)
- (HRemoteWalker)state:(NSNumber *)seed time:(float)time;
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
@end
@interface HWalkAgenda (ArrivalRead) @property(nonatomic,readonly) NSInteger current,lastNode,goal,home,work,commutePurpose;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@property(nonatomic,readonly) HWalkTransitOffer *intendedTransitLeg;
@end
// Isolated observer diagnostics only: unchanged simulation and acceptance
// assertions. Capture choices never change a rider, bus or schedule.
static SCNScene *DiagnosticSessionScene;
static SCNNode *DiagnosticSessionCamera;
static NSString *CaptureMode(void) {
    return NSProcessInfo.processInfo.environment[@"HARBOR_TRANSIT_CAPTURE_MODE"]?:@"original";
}
static void TraceObservedOrigin(HWorld *world,NSInteger node,NSInteger oldSeed,NSString *coachID){
    if(node<0)return;
    HWalkNetwork *net=[world valueForKey:@"walkNetwork"];
    NSNumber *pad=[net reservePadAtStop:@(node)];simd_float2 anchor=[net transitAnchorPosition:@(node)];
    HPerson *old=nil;
    printf("ORIGIN_TRACE t=%.3f node=%ld pad=%ld matched=%lu boarded=%lu alighted=%lu rejectedGeometry=%lu rejectedTime=%lu\n",
           world.elapsed,(long)node,(long)(pad?pad.integerValue:-1),(unsigned long)world.transitMatchedWaits,(unsigned long)world.transitBoardedCount,
           (unsigned long)world.transitAlightedCount,(unsigned long)world.transitRejectedGeometry,(unsigned long)world.transitRejectedTime);
    for(HPerson *person in world.npcs){
        HWalkAgenda *a=person.agenda;if(!a)continue;BOOL expected=a.seed==oldSeed;
        if(expected)old=person;
        BOOL local=a.destination==HWalkTransit&&(a.goal==node||(pad&&a.goal==pad.integerValue))&&simd_distance(person.position,anchor)<154;
        if(!expected&&!local)continue;
        HPatrol *path=person.patrol;HWalkTransitOffer *offer=a.intendedTransitLeg;
        simd_float2 next=person.position,proposed=person.position;HPerson *blocker=nil;
        if(path&&path.next>=1&&path.next<(NSInteger)path.route.count){
            next=HVec(path.route[path.next]);simd_float2 d=next-person.position;float l=simd_length(d);
            if(l>.035f){proposed=person.position+d*fminf(1,path.speed/60.f/l);blocker=[net blocker:person at:proposed];}
        }
        printf("ORIGIN_PERSON t=%.3f id=%s seed=%ld pos=%.3f,%.3f v=%.3f home=%ld work=%ld current=%ld last=%ld goal=%ld dest=%ld planned=%d offer=%s:%s:%ld>%ld arrival=%.3f commute=%ld path=%ld/%lu next=%.3f,%.3f proposed=%.3f,%.3f blocker=%s blockedAge=%.3f traffic=%d waiting=%d gate=%d retreat=%ld pilot=%d\n",
            world.elapsed,person.identifier.UTF8String,(long)a.seed,person.position.x,person.position.y,person.speed,(long)a.home,(long)a.work,(long)a.current,(long)a.lastNode,
            (long)a.goal,(long)a.destination,a.plannedTransit,offer.vehicle.UTF8String?:"none",offer.serviceNumber.UTF8String?:"none",
            (long)(offer?offer.origin.integerValue:-1),(long)(offer?offer.destination.integerValue:-1),offer?offer.arrival:-1,
            (long)(a.commuteAddress?a.commuteAddress.integerValue:-1),(long)(path?path.next:-1),(unsigned long)path.route.count,next.x,next.y,proposed.x,proposed.y,
            blocker.identifier.UTF8String?:"none",[[a valueForKey:@"blockedAge"] floatValue],[[a valueForKey:@"trafficHolding"] boolValue],
            path.waiting,path.crossing!=nil,(long)[[a valueForKey:@"retreat"] integerValue],person.transitPilot);
    }
    if(!old){HRemoteWalker q=[net state:@(oldSeed) time:world.elapsed];
        printf("ORIGIN_COLD t=%.3f seed=%ld node=%d goal=%d home=%d work=%d kind=%d pending=%d dwelling=%d arrival=%.3f trips=%u commuteAddress+1=%d egress=%d\n",
               world.elapsed,(long)oldSeed,q.node,q.goal,q.home,q.work,q.kind,q.pending,q.dwelling,q.arrival,q.trips,q.commuteAddressPlusOne,q.commuteEgress);}
    for(HCar *c in world.cars)if(c.bus&&[c.identifier isEqual:coachID]){
        NSInteger next=c.bus.next;NSNumber *at=nil;if(next>=0&&next<(NSInteger)c.bus.stops.count)at=[net transitAnchorAtSign:c.bus.stops[next].sign];
        printf("ORIGIN_COACH t=%.3f id=%s route=%s x=%.3f z=%.3f v=%.3f path=%ld/%lu nextStop=%ld anchor=%ld dwell=%.3f opening=%.3f distance=%.3f\n",
               world.elapsed,c.identifier.UTF8String,c.bus.serviceNumber.UTF8String?:"none",c.position.x,c.position.y,c.speed,
               (long)c.patrol.next,(unsigned long)c.patrol.route.count,(long)next,(long)(at?at.integerValue:-1),c.bus.dwell,c.bus.opening,simd_distance(c.position,anchor));
    }
    fflush(stdout);
}
static void LogNativeStage(HWorld *world,HPerson *person,HCar *bus,NSString *phase,NSNumber *origin,NSNumber *destination){
    HWalkAgenda *a=person.agenda;
    printf("DIAG BEFORE_STAGE phase=%s time=%.3f id=%s bus=%s service=%s anchors=%ld>%ld pos=%.3f,%.3f busPos=%.3f,%.3f speed=%.3f door=%.3f dwell=%.3f next=%ld activity=%ld goal=%ld home=%ld work=%ld matched=%lu boarded=%lu alighted=%lu\n",
           phase.UTF8String,world.elapsed,person.identifier.UTF8String?:"none",bus.identifier.UTF8String?:"none",bus.bus.serviceNumber.UTF8String?:"none",
           (long)(origin?origin.integerValue:-1),(long)(destination?destination.integerValue:-1),person.position.x,person.position.y,bus.position.x,bus.position.y,
           bus.speed,bus.bus.opening,bus.bus.dwell,(long)bus.bus.next,(long)person.activity,(long)a.goal,(long)a.home,(long)a.work,
           (unsigned long)world.transitMatchedWaits,(unsigned long)world.transitBoardedCount,(unsigned long)world.transitAlightedCount);fflush(stdout);
}
static void CaptureRealTransit(HWorld *world,HPerson *person,HCar *bus,NSString *phase,NSURL *dir,
                               HRenderer **viewRef,SCNRenderer **rendererRef) {
    if(!dir||!bus||!person)return;
    if([CaptureMode() isEqual:@"session-fresh"]){
        // Diagnostic of the existing production HSession.savePhoto rendering
        // entry point: actual full session ticks update its own scene and
        // camera; a fresh renderer captures that exact camera, 960x540/2x.
        // No player-camera override, second HRenderer or user photo path.
        Require(DiagnosticSessionScene&&DiagnosticSessionCamera);
        SCNRenderer *normal=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];Require(normal);
        normal.scene=DiagnosticSessionScene;normal.pointOfView=DiagnosticSessionCamera;
        simd_float3 eye=DiagnosticSessionCamera.simdWorldPosition;
        printf("DIAG SESSION_PHOTO_BEFORE phase=%s time=%.3f id=%s bus=%s eye=%.3f,%.3f,%.3f msaa=2x renderer=fresh\n",
               phase.UTF8String,world.elapsed,person.identifier.UTF8String,bus.identifier.UTF8String,eye.x,eye.y,eye.z);fflush(stdout);
        NSImage *img=[normal snapshotAtTime:world.elapsed withSize:CGSizeMake(960,540) antialiasingMode:SCNAntialiasingModeMultisampling2X];
        NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:img.TIFFRepresentation];
        NSData *jpg=[bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.80}];
        NSString *filename=[NSString stringWithFormat:@"session-%@-%@-%@-%.1fs.jpg",phase,bus.identifier,person.identifier,world.elapsed];
        Require(jpg&&[jpg writeToURL:[dir URLByAppendingPathComponent:filename] atomically:YES]);
        printf("DIAG SESSION_PHOTO_COMPLETE %s\n",filename.UTF8String);fflush(stdout);return;
    }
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
    NSString *capture=CaptureMode();
    HRenderer *view=*viewRef;SCNRenderer *renderer=*rendererRef;
    BOOL reused=renderer!=nil;
    if(!view){view=HTestRenderer(world);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];Require(view&&renderer);
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;*viewRef=view;*rendererRef=renderer;}
    else if([capture isEqual:@"fresh"]){
        renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];Require(renderer);
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;*rendererRef=renderer;reused=NO;
    }
    SCNNode *orientation=SCNNode.node;orientation.simdPosition=eye;[orientation simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=orientation.simdTransform;CGSize size=CGSizeMake(960,540);
    [view updateWorld:world dt:1.f/30 viewport:size cameraPose:&pose];[SCNTransaction flush];
    SCNAntialiasingMode aa=[capture isEqual:@"msaa0"]?SCNAntialiasingModeNone:SCNAntialiasingModeMultisampling2X;
    printf("DIAG BEFORE_SNAPSHOT mode=%s phase=%s time=%.3f id=%s bus=%s reused=%d msaa=%ld eye=%.3f,%.3f,%.3f target=%.3f,%.3f,%.3f\n",
           capture.UTF8String,phase.UTF8String,world.elapsed,person.identifier.UTF8String,bus.identifier.UTF8String,reused,(long)aa,
           eye.x,eye.y,eye.z,target.x,target.y,target.z);fflush(stdout);
    if([capture isEqual:@"no-snapshot"]){printf("DIAG SNAPSHOT BYPASSED only; same camera publication and all gameplay assertions retained\n");fflush(stdout);return;}
    NSImage *img=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:aa];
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
    if([CaptureMode() isEqual:@"session-fresh"]){Require(full);DiagnosticSessionScene=scene;DiagnosticSessionCamera=cam;}
    HWorld *world=[session valueForKey:@"game"]; // existing NavigationReview inspection; no game setting is written
    Require(session&&world&&world.transitPassengerPilotEnabled&&world.transitSchedulePilotEnabled&&world.transitBendConnectorsEnabled);
    Require([world.serviceResponseReview[@"enabled"] boolValue] && ![world startScheduledPassengers]);
    NSArray *choices=[NSJSONSerialization JSONObjectWithData:[env[@"HARBOR_BOARD_CANDIDATES"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    Require(choices.count&&world.ambientPopulationEnabled);simd_float2 stance={0};BOOL valid=NO;
    for(NSArray *pair in choices){simd_float2 pt;Require(HPoint(pair,&pt));NSNumber *base=[world.city groundSurfaceAt:pt];
        if(base&&![world.city blocks:pt radius:.38f altitude:base.floatValue travelHeight:base]){stance=pt;valid=YES;break;}}
    Require(valid);[world.player enter:HActivityOnFoot vehicle:nil at:stance];world.checkpointingEnabled=NO;
    printf("NATIVE SESSION stock default, civic default true, observer %.3f,%.3f; original 60Hz physics, display integration=%d.\n",stance.x,stance.y,full);fflush(stdout);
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
    NSInteger traceNode=env[@"HARBOR_TRACE_ORIGIN"]?[env[@"HARBOR_TRACE_ORIGIN"] integerValue]:-1;
    NSInteger traceSeed=env[@"HARBOR_TRACE_SEED"]?[env[@"HARBOR_TRACE_SEED"] integerValue]:-1;
    NSString *traceCoach=env[@"HARBOR_TRACE_COACH"];
    for(int tick=0;tick<deadline;tick++)@autoreleasepool {
        step();Require(!world.transitPilotFault);
        if(traceNode>=0&&tick%150==0)TraceObservedOrigin(world,traceNode,traceSeed,traceCoach);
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
                NSString *stage=[NSString stringWithFormat:@"stage-%d",phase];
                LogNativeStage(world,r,coach,stage,origin,destination);
                CaptureRealTransit(world,r,coach,stage,evidence,&view,&renderer);
                printf("ACTUAL stage=%d t=%.3f actor=%s bus=%s service=%s anchors=%d->%d scheduled=%d\n",phase,world.elapsed,identity.UTF8String,coach.identifier.UTF8String,coach.bus.serviceNumber.UTF8String,origin.intValue,destination.intValue,planned);fflush(stdout);
            }
        }else if(r){
            if(world.transitAlightedCount>previousAlights){
                Require(r.agenda==agenda&&[r.appearance isEqual:appearance]&&!r.transitPilot&&!r.vehicleIdentifier&&r.activity==HActivityOnFoot&&travel>40&&simd_distance(prior,r.position)<.09f);
                simd_float2 exit=r.position;BOOL walked=NO;
                BOOL cold=NO; NSUInteger trips=agenda.completedTrips; NSInteger trueGoal=agenda.goal;
                HWalkNetwork *landingNet=[world valueForKey:@"walkNetwork"];
                NSNumber *landing=@(agenda.current);
                Require([landing isEqual:destination]||[landing isEqual:[landingNet reservePadAtStop:destination]]);
                Require(agenda.lastNode==landing.integerValue&&!r.transitLanding);
                Require(simd_distance(r.position,[landingNet transitAnchorPosition:landing])<.065f);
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
                    Require(state.node==agenda.lastNode&&state.node==landing.integerValue&&state.home==agenda.home&&state.work==agenda.work&&state.trips==trips);
                    if(agenda.commuteAddress){
                        Require(state.commuteEgress&&state.commuteAddressPlusOne==agenda.commuteAddress.integerValue+1&&state.commutePurpose==agenda.commutePurpose&&!state.pending);
                    } else {
                        Require(r.patrol&&state.pending&&state.goal==trueGoal&&state.goal!=state.node&&state.kind==agenda.destination&&state.arrival>world.elapsed);
                    }
                    printf("ACTUAL complete cold handoff %s from %ld to real exit %ld true goal %ld home/work %ld/%ld logical node %d, original coach service %s; distant physical walk not claimed.\n",identity.UTF8String,(long)origin.integerValue,(long)destination.integerValue,(long)trueGoal,(long)agenda.home,(long)agenda.work,state.node,coach.bus.serviceNumber.UTF8String);
                    return 5;
                }
                Require(walked&&r.patrol&&[world.npcs containsObject:r]&&r.agenda==agenda);
                LogNativeStage(world,r,coach,@"resumed",origin,destination);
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
