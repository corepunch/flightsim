// Native game acceptance. The player observes a public footway. No resident,
 // coach, route, steering or schedule is injected or changed.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
#define Require(x) HCheck(x)
@interface HWalkAgenda (ArrivalRead) @property(nonatomic,readonly) NSInteger goal,home,work,commutePurpose;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@property(nonatomic,readonly) HWalkTransitOffer *intendedTransitLeg;
@end
@interface HWalkNetwork (DiagRemoteState)
-(HRemoteWalker)state:(NSNumber*)seed time:(float)t;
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
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
@end

static void TraceBlockers(NSString *site,HPerson *person,float time) {
    NSMutableSet *seen=[NSMutableSet set];
    for(int depth=0;depth<6&&person.agenda&&person.patrol;++depth){
        HWalkAgenda *a=person.agenda;HPatrol *path=person.patrol;
        NSInteger index=a.retreat>=0?a.retreat:path.next;
        if(index<0||index>=(NSInteger)path.route.count)break;
        simd_float2 delta=HVec(path.route[index])-person.position;float remain=simd_length(delta);
        if(remain<.001f)break;
        simd_float2 next=person.position+delta/remain*fminf(remain,(a.retreat>=0?.85f:path.speed)/30.f);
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
        for(HPerson *o in world.npcs)if([o.identifier isEqual:walkerID]&&bestWalk<5){HWalkAgenda *a=o.agenda;HPatrol *rp=o.patrol;simd_float2 target=o.position;
        if(rp&&rp.next>=0&&rp.next<(NSInteger)rp.route.count)target=HVec(rp.route[rp.next]);
        printf("BLOCK-ROOT %.3f %s at%.3f,%.3f progress%ld of%lu target%.3f,%.3f yaw%.3f speed%.3f dep%ld goal%ld dwelling%d visiting%d crossing%d waiting%d allowed%d traffic%d hold%.3f leader%s reaction%ld age%.3f physical-player%.3f\n",world.elapsed,o.identifier.UTF8String,o.position.x,o.position.y,(long)rp.next,(unsigned long)rp.route.count,target.x,target.y,o.yaw,o.speed,(long)a.lastNode,(long)a.goal,a.dwelling,a.visiting,!!rp.crossing,rp.waiting,[rp.crossing allowsWalkingAt:world.elapsed],a.trafficHolding,a.trafficYieldUntil,a.yieldTo.identifier.UTF8String?:"-",(long)o.reaction,a.blockedAge,simd_distance(o.position,world.player.position));
        TraceBlockers(@"bus-corridor",o,world.elapsed);}
        simd_float2 player=world.player.position-c.position;
        printf("PHYSICALCOACH t=%.1f %s flow%ld next%ld path%ld loc%.2f,%.2f yaw%.3f speed%.3f signal%.2f approach%.2f forwardCar=%s gap%.2f at%.1f,%.1f forwardWalker=%s gap%.2f at%.1f,%.1f observerFR=%.1f,%.1f dwell%.2f\n",world.elapsed,c.identifier.UTF8String,(long)c.flow.integerValue,(long)c.bus.next,(long)c.patrol.next,c.position.x,c.position.y,c.yaw,c.speed,stops[c.identifier]?[stops[c.identifier] floatValue]:INFINITY,limits[c.identifier]?[limits[c.identifier] floatValue]:INFINITY,carID.UTF8String,bestCar,carPt.x,carPt.y,walkerID.UTF8String,bestWalk,walkerPt.x,walkerPt.y,simd_dot(player,front),simd_dot(player,right),c.bus.dwell);
    }
}


static void PrintPhysicalEnd(HWorld*w,HPerson*r,HCar*c,NSNumber*dest){
HWalkNetwork*n=[w valueForKey:@"walkNetwork"];simd_float2 curb=[n transitAnchorPosition:dest];float gap=simd_distance(w.player.position,curb);printf("ENDPOS %.3f rider=%s registered=%d person=(%.3f %.3f) distObserverFromExit=%.2f target=%ld curb=(%.2f %.2f) next-sign=%ld stop-dwell=%.2f open=%.2f actual-speed=%.2f route-node=%ld patrol=%d walk-goal=%ld\n",w.elapsed,r.identifier.UTF8String,[w.npcs containsObject:r],r.position.x,r.position.y,gap,(long)dest.integerValue,curb.x,curb.y,(long)c.bus.next,c.bus.dwell,c.bus.opening,c.speed,(long)c.patrol.next,!!r.patrol,(long)r.agenda.goal);
for(HPerson*o in w.npcs)if(o!=r&&o.activity==HActivityOnFoot&&simd_distance(o.position,curb)<5){printf("ENDWALK %.3f id=%s @(%.3f %.3f) fromcurb=%.2f goal%ld state%d dwell%d\n",w.elapsed,o.identifier.UTF8String,o.position.x,o.position.y,simd_distance(o.position,curb),(long)o.agenda.goal,(int)o.agenda.destination,[[o.agenda valueForKey:@"dwelling"]boolValue]);}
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
    for(int tick=0;tick<MIN(deadline,330*30);tick++)@autoreleasepool {
        step();Require(!world.transitPilotFault);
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
            if(tick%150==0||((tick%15)==0&&coach.bus.dwell>0&&coach.bus.next==exitStop)){ObserveCoachQueue(world,[NSSet setWithObject:coach.identifier]); PrintPhysicalEnd(world,r,coach,destination);}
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
                for(int j=0;j<18*30&&!walked;j++){simd_float2 was=r.position;step();Require(simd_distance(was,r.position)<.09f);walked=simd_distance(r.position,exit)>.75f;}
                PrintPhysicalEnd(world,r,coach,destination);HWalkNetwork*net=[world valueForKey:@"walkNetwork"]; HRemoteWalker st=[net state:@(agenda.seed) time:world.elapsed];printf("EGRESS-END %.3f walked%d haspatrol%d exists%d sameAgenda%d id%ld current%ld goal%ld coldnode%d coldgoal%d coldpending%d colddwell%d alreadyWalked%.3f\n",world.elapsed,walked,!!r.patrol,[world.npcs containsObject:r],r.agenda==agenda,(long)agenda.seed,[[agenda valueForKey:@"current"]integerValue],(long)agenda.goal,(int)st.node,(int)st.goal,st.pending,st.dwelling,simd_distance(exit,r.position));fflush(stdout);Require(walked&&r.patrol&&[world.npcs containsObject:r]&&r.agenda==agenda);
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
