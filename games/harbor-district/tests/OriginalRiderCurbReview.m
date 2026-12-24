// Actual native review only; never inject a rider, change an actor agenda,
// teleport a bus, force dwell, override speed or replay a manufactured case.
#import "Checks.h"
#import <Metal/Metal.h>
#define Require(a) NSCAssert((a),@"TransitPassengerReview: %s",#a)
// Captures only actual natural transit events. This changes neither logical
// player position nor world state: presentation consumes a street-height camera.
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

// Read-only physical inputs on a real stalled coach. Distances are diagnostic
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

// Actual separation during the previously jammed player's original physical world.
// This never sets a pose, actor or order. Include rotations and missing time.
static float NativeHullGap(HCar *a,HCar *b) {
    simd_float2 x=HForward(a.yaw),y=HForward(b.yaw),r={-x.y,x.x},t={-y.y,y.x},d=b.position-a.position;
    simd_float2 A=a.model.halfSize,B=b.model.halfSize,q[]={x,r,y,t};float gap=-INFINITY;
    for(int j=0;j<4;j++)gap=fmaxf(gap,fabsf(simd_dot(d,q[j]))-(A.y*fabsf(simd_dot(x,q[j]))+A.x*fabsf(simd_dot(r,q[j]))+B.y*fabsf(simd_dot(y,q[j]))+B.x*fabsf(simd_dot(t,q[j]))));
    return gap;
}
int main(int argc,char **argv){@autoreleasepool {
    if(argc<2||argc>5||!MTLCreateSystemDefaultDevice())return 2;
    NSInteger seconds=500;BOOL schedule=NO,bends=NO,geometryOnly=NO,survey=NO;
    for(int i=2;i<argc;++i){if(!strcmp(argv[i],"--schedule"))schedule=YES;else if(!strcmp(argv[i],"--long"))seconds=1200;else if(!strcmp(argv[i],"--survey")){seconds=360;survey=YES;}
        else if(!strcmp(argv[i],"--bends"))bends=YES;else if(!strcmp(argv[i],"--geometry"))geometryOnly=YES;else return 2;}
    NSError *err=nil;NSURL *url=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    HWorld *world=[[HWorld alloc]initWithDirectory:url content:(survey?nil:[@"[]" dataUsingEncoding:NSUTF8StringEncoding]) error:&err];Require(world);
    NSURL *evidence=nil;HRenderer *captureView=nil;SCNRenderer *captureRenderer=nil;
    NSSet *watch=[NSSet setWithArray:[NSProcessInfo.processInfo.environment[@"HARBOR_BOARD_WATCH"] componentsSeparatedByString:@","]?:@[]];
    if(survey){NSDictionary *env=NSProcessInfo.processInfo.environment;NSArray *choices=[NSJSONSerialization JSONObjectWithData:[env[@"HARBOR_BOARD_CANDIDATES"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        Require(choices.count&&world.ambientPopulationEnabled);simd_float2 stance={0};BOOL valid=NO;
        for(NSArray *pair in choices){simd_float2 q;Require(HPoint(pair,&q));NSNumber *base=[world.city groundSurfaceAt:q];
            if(base&&![world.city blocks:q radius:.38f altitude:base.floatValue travelHeight:nil]){valid=YES;stance=q;break;}}
        Require(valid);
        [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.checkpointingEnabled=NO;
        evidence=[NSURL fileURLWithPath:env[@"HARBOR_BOARD_SHOTS"] isDirectory:YES];Require([NSFileManager.defaultManager createDirectoryAtURL:evidence withIntermediateDirectories:YES attributes:nil error:NULL]);
        printf("NORMAL WORLD observer %.3f,%.3f; actual city missions/roster/vehicles, no changes to any resident, route reservation or dwell.\n",stance.x,stance.y);
    }
    world.transitReviewSamplingEnabled=YES;world.transitPassengerPilotEnabled=YES;world.transitSchedulePilotEnabled=schedule;
    if(bends){
        NSArray *original=world.transitConnectorReview;
        world.transitBendConnectorsEnabled=YES;NSArray *fitted=world.transitConnectorReview;Require(original.count==fitted.count);
        NSUInteger central=0,east=0,improved=0;NSMutableSet *eastModels=[NSMutableSet set];
        for(NSUInteger i=0;i<fitted.count;++i){NSDictionary *before=original[i],*after=fitted[i];Require([before[@"vehicle"] isEqual:after[@"vehicle"]]&&[before[@"sign"] isEqual:after[@"sign"]]);
            NSArray *sign=after[@"sign"];float x=[sign[0] floatValue],z=[sign[1] floatValue];
            if([before[@"valid"] boolValue])Require([before isEqual:after]); // every original direct path exact
            else if([after[@"valid"] boolValue])++improved;
            if(fabsf(x+128.445f)<.01f&&(fabsf(z+309)<.01f||fabsf(z+147)<.01f)){Require([before[@"valid"] boolValue]&&[before isEqual:after]);++central;}
            if(fabsf(x-837.445f)<.01f&&(fabsf(z+131)<.01f||fabsf(z+293)<.01f)){
                Require([after[@"valid"] boolValue]&&[after[@"bends"] unsignedIntegerValue]>0&&[after[@"length"] floatValue]<3.2f);++east;[eastModels addObject:after[@"model"]];}
            NSData *bytes=[NSJSONSerialization dataWithJSONObject:after options:NSJSONWritingSortedKeys error:NULL];Require(bytes);
            printf("CONNECTOR %s\n",[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding].UTF8String);
        }
        Require(central==4&&east==4&&eastModels.count==2&&improved>=4);
        printf("PASS native physical connector preflight: %lu exact central and %lu new actual east stop/model paths, %lu total improved; no rider motion claimed\n",(unsigned long)central,(unsigned long)east,(unsigned long)improved);
    }
    if(geometryOnly){
        Require(bends);NSArray *legs=world.transitBoardableLegs;
        NSUInteger wrap=0,longer=0;NSMutableSet *coaches=[NSMutableSet set];
        for(NSDictionary *leg in legs){
            NSUInteger i=[leg[@"fromStop"] unsignedIntegerValue],n=[leg[@"stopCount"] unsignedIntegerValue],to=[leg[@"nextStop"] unsignedIntegerValue];
            Require(n>=2&&to==(i+1)%n&&![leg[@"origin"] isEqual:leg[@"destination"]]);
            wrap+=(to==0);longer+=([leg[@"chord"] floatValue]>280.f);[coaches addObject:leg[@"bus"]];
            printf("LEGAL service %s stop %lu -> %lu/%lu, anchors %ld -> %ld, chord %.1fm\n",[leg[@"bus"] UTF8String],(unsigned long)i,(unsigned long)to,(unsigned long)n,(long)[leg[@"origin"] integerValue],(long)[leg[@"destination"] integerValue],[leg[@"chord"] floatValue]);
        }
        Require(legs.count>4&&coaches.count>=4&&wrap>0&&longer>0);
        NSUInteger companion=0,different=0;
        for(NSDictionary *a in legs)for(NSDictionary *b in legs){
            if([a[@"bus"] isEqual:b[@"bus"]])continue;
            HWalkTransitOffer *one=[HWalkTransitOffer new],*two=[HWalkTransitOffer new];
            one.vehicle=a[@"bus"];one.serviceNumber=a[@"service"];one.origin=a[@"origin"];one.destination=a[@"destination"];
            two.vehicle=b[@"bus"];two.serviceNumber=b[@"service"];two.origin=b[@"origin"];two.destination=b[@"destination"];
            Require(one.serviceNumber.length&&two.serviceNumber.length);
            BOOL compatible=[a[@"service"] isEqual:b[@"service"]]&&[a[@"origin"] isEqual:b[@"origin"]]&&[a[@"destination"] isEqual:b[@"destination"]];
            Require([one servesSameLegAs:two]==compatible);
            if(compatible){companion++;id prior=two.origin;two.origin=two.destination;two.destination=prior;Require(![one servesSameLegAs:two]);}
            else different++;
        }
        Require(companion==legs.count&&different>0);
        printf("PASS physical service tickets: %lu alternative original coach assignments accepted only for identical directed legs; %lu wrong-service/stop coach pairs rejected. No passenger motion claimed.\n",(unsigned long)companion,(unsigned long)different);
        printf("PASS physical service topology: %lu supported native coach/stop combinations, %lu circular seam, %lu genuine longer-than-280m, no dwell/route/actor changes\n",(unsigned long)legs.count,(unsigned long)wrap,(unsigned long)longer);
        return 0;
    }
    printf("Schedule opt-in %d, pole bends %d\n",world.transitSchedulePilotEnabled,world.transitBendConnectorsEnabled);
    NSUInteger originalBuses=0;NSMutableDictionary *paths=[NSMutableDictionary dictionary],*flows=[NSMutableDictionary dictionary];
    for(HCar *c in world.cars)if(c.bus){++originalBuses;paths[c.identifier]=c.patrol.route;flows[c.identifier]=c.flow;}
    Require(originalBuses==6);
    HPerson *person=nil;HWalkAgenda *agenda=nil;NSString *identity=nil,*appearance=nil,*vehicle=nil;
    NSInteger seed=0;NSUInteger trips=0;BOOL planned=NO;float distance=0;simd_float2 previous={0};BOOL previousFoot=NO;HCar *observedCoach=nil;
    NSUInteger lastPhase=0,previousBoarded=0,clearFrames=0;
    float minGap=INFINITY,prevGap=0,prevYaw=0;simd_float2 prevCoach={0},prevPark={0};BOOL nearBefore=NO;
    BOOL approachedOldPark=NO,passedOldPark=NO;
    NSMutableDictionary *signatures=[NSMutableDictionary dictionary];
    for(int tick=0;tick<seconds*30;++tick) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];
        HCar *co=nil,*park=nil;for(HCar *c in world.cars){if([c.identifier isEqual:@"bus-1-1"])co=c;else if([c.identifier isEqual:@"parked-897"])park=c;}
        if(co&&park&&simd_distance(park.position,co.position)<20) {
            float gap=NativeHullGap(co,park),bound=gap;
            if(nearBefore){float travel=simd_distance(prevCoach,co.position)+simd_distance(prevPark,park.position)
                +simd_length(co.model.halfSize)*fabsf(HShortAngle(co.yaw-prevYaw));
                bound=fminf(gap,prevGap)-.5f*travel;}
            minGap=fminf(minGap,bound);Require(bound>.15f);clearFrames++;
            float longitudinal=simd_dot(park.position-co.position,HForward(park.yaw));
            if(longitudinal>6)approachedOldPark=YES;
            if(approachedOldPark&&longitudinal < -6)passedOldPark=YES;
            if(tick%30==0||(!nearBefore)){printf("CURBCLEAR t=%.2f bus=%s parked=%s bodies=%.3f interframe=%.3f minimum=%.3f samples=%lu passed=%d\n",world.elapsed,co.identifier.UTF8String,park.identifier.UTF8String,gap,bound,minGap,(unsigned long)clearFrames,passedOldPark);fflush(stdout);}
            prevYaw=co.yaw;prevCoach=co.position;prevPark=park.position;prevGap=gap;nearBefore=YES;
        }else nearBefore=NO;
        if(survey&&tick==209*30+29){NSDictionary *at=world.transitDiagnostics;printf("CHECKPOINT 210 actual scheduled %lu arrived %lu boarded %lu; new short approaches %lu\n",(unsigned long)[at[@"scheduledTrips"] unsignedIntegerValue],(unsigned long)[at[@"scheduledArrivals"] unsignedIntegerValue],(unsigned long)[at[@"scheduledBoarded"] unsignedIntegerValue],(unsigned long)[at[@"scheduleChoices"][@"scheduledShortApproaches"] unsignedIntegerValue]);}
        NSUInteger buses=0;
        for(HCar *c in world.cars)if(c.bus){++buses;Require(c.patrol.route==paths[c.identifier]&&[c.flow isEqual:flows[c.identifier]]);}
        Require(buses==originalBuses);
        if(world.transitPilotFault){fprintf(stderr,"FAULT: real pilot failed closed at stage %ld, time %.1fs (not acceptance)\n",(long)world.transitPilotPhase,world.elapsed);return 1;}
        if(world.transitPilotResident) {
            HPerson *actual=nil;for(HPerson *p in world.npcs)if([p.identifier isEqual:world.transitPilotResident]){Require(!actual);actual=p;}
            Require(actual&&actual.agenda&&actual.transitPilot);
            if(!person){person=actual;agenda=actual.agenda;identity=actual.identifier.copy;appearance=actual.appearance.copy;
                seed=agenda.seed;trips=agenda.completedTrips;planned=agenda.plannedTransit;vehicle=world.transitPilotBus.copy;previous=person.position;previousFoot=YES;
                Require([identity hasPrefix:@"resident-"]&&agenda.destination==HWalkTransit);
            }
            if(!observedCoach)for(HCar *b in world.cars)if([b.identifier isEqual:vehicle]){observedCoach=b;break;}Require(observedCoach);
            if(survey&&seconds<1500)seconds=1500; // follow a genuine physical transfer, never extend the bus's dwell
            /* A rider remains the very same HPerson across the loop boundary. */
            Require(person==actual&&agenda==actual.agenda&&agenda.seed==seed&&[identity isEqual:actual.identifier]&&[appearance isEqual:actual.appearance]&&
                agenda.completedTrips==trips&&[vehicle isEqual:world.transitPilotBus]);
            float moved=simd_distance(previous,person.position);
            if(previousFoot&&person.activity==HActivityOnFoot)Require(moved<.09f); // no position snap at door or curb
            else Require(moved<1.1f);
            distance+=moved;previous=person.position;previousFoot=person.activity==HActivityOnFoot;
            if(world.transitBoardedCount>previousBoarded){Require(person.activity==HActivityRiding&&[person.vehicleIdentifier isEqual:vehicle]);
                previousBoarded=world.transitBoardedCount;printf("Real resident %s boarded %s at t=%.1f planned=%d\n",identity.UTF8String,vehicle.UTF8String,world.elapsed,planned);}
            if(lastPhase!=(NSUInteger)world.transitPilotPhase){lastPhase=world.transitPilotPhase;if(evidence)CaptureRealTransit(world,person,observedCoach,[NSString stringWithFormat:@"stage-%lu",(unsigned long)lastPhase],evidence,&captureView,&captureRenderer);printf("Stage %lu xz %.2f %.2f at %.1f\n",(unsigned long)lastPhase,person.position.x,person.position.y,world.elapsed);fflush(stdout);}
        } else if(person) {
            if(world.transitAlightedCount){Require(person.activity==HActivityOnFoot&&!person.transitPilot&&!person.vehicleIdentifier&&person.agenda==agenda&&agenda.seed==seed);
                Require(simd_distance(previous,person.position)<.09f&&distance>40);
                // Resumes same real network agenda; a failed individual path
                // selection can briefly retry, but must actually walk again.
                BOOL resumed=person.patrol!=nil;
                for(int j=0;j<90&&!resumed;++j){[world tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];resumed=person.patrol!=nil;}
                if(survey){simd_float2 left=person.position;BOOL walked=NO;
                    for(int j=0;j<30*18&&!walked;j++){simd_float2 old=person.position;[world tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];Require(simd_distance(old,person.position)<.09f);walked=simd_distance(person.position,left)>.75f;}
                    Require(walked&&[world.npcs containsObject:person]&&person.agenda==agenda&&[person.appearance isEqual:appearance]);
                    CaptureRealTransit(world,person,observedCoach,@"resumed",evidence,&captureView,&captureRenderer);
                }
                Require(resumed);printf("PASS: same resident %s completed actual ride %.1fm, alighted, rejoined real graph; planned=%d\n",identity.UTF8String,distance,planned);if(world.transitSchedulePilotEnabled&&!planned){fprintf(stderr,"Natural ride passed, scheduled preference not yet proven\n");return 3;}return 0;
            }
            // Cancelled pre-door approach: same resident physically returned
            // to its anchor. Another actual waiter may later qualify.
            person=nil;agenda=nil;identity=nil;appearance=nil;vehicle=nil;observedCoach=nil;distance=0;lastPhase=0;
        }
        // A 0.1s native trace captures the brief actual door-open window;
        // print transitions only, plus 15s checkpoints for persistent goals.
        if(survey&&watch.count&&tick%900==0)ObserveCoachQueue(world,watch);
        if(person&&observedCoach&&tick%900==0){HBusRun *b=observedCoach.bus;HBusStop *stop=b.stops[b.next];simd_float2 d=stop.sign-observedCoach.position;
            printf("OCCUPIED same=%s ride=%s t=%.1f path=%ld/%lu nextStop=%ld at=%.2f,%.2f nextSign=%.2f,%.2f chord=%.1f speed=%.2f traveled=%.1f phase=%ld\n",person.identifier.UTF8String,observedCoach.identifier.UTF8String,world.elapsed,(long)observedCoach.patrol.next,(unsigned long)observedCoach.patrol.route.count,(long)b.next,observedCoach.position.x,observedCoach.position.y,stop.sign.x,stop.sign.y,simd_length(d),observedCoach.speed,distance,(long)world.transitPilotPhase);
        }
        if(survey&&tick%600==0){
            for(HPerson *person in world.npcs) {
                HWalkAgenda *a=person.agenda;
                if(!a||person.activity!=HActivityOnFoot||a.destination!=HWalkTransit||(a.blockedAge<4.f&&a.retreat<0))continue;
                printf("REALTARGET OBS %.1fs %s goal%ld planned%d blocked%.1f retreat%ld next%ld current%ld last%ld beneficiary%s\n",world.elapsed,person.identifier.UTF8String,(long)a.goal,a.plannedTransit,a.blockedAge,(long)a.retreat,(long)person.patrol.next,(long)a.current,(long)a.lastNode,a.yieldTo.identifier.UTF8String?:"-");
                TraceBlockers(@"bus",person,world.elapsed);
            }
        }
        if(tick%3==0){
            NSMutableSet *present=[NSMutableSet set];
            for(NSDictionary *row in world.transitTrace){
                BOOL resident=[row[@"kind"] isEqual:@"resident"];
                NSString *key=resident?row[@"resident"]:[NSString stringWithFormat:@"%@/%@",row[@"vehicle"],row[@"stop"]];
                [present addObject:key];
                NSArray *sig=resident?@[row[@"state"],row[@"plannedVehicle"],row[@"waiting"],row[@"trafficHolding"],row[@"retreat"],row[@"yieldTo"]]:
                    @[row[@"open"],row[@"earlyWindow"],row[@"exactWaiters"],row[@"acceptedWaiters"],row[@"next"]];
                if(![sig isEqual:signatures[key]]||tick%450==0){
                    NSData *bytes=[NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:NULL];
                    Require(bytes);printf("TRACE t=%.3f %s\n",world.elapsed,[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding].UTF8String);signatures[key]=sig;
                }
            }
            for(NSString *key in signatures.allKeys)if(![present containsObject:key]){printf("TRACE t=%.3f ended=%s\n",world.elapsed,key.UTF8String);[signatures removeObjectForKey:key];}
        }
        if(tick%1800==0){NSData *diagnostics=[NSJSONSerialization dataWithJSONObject:world.transitDiagnostics options:0 error:NULL];printf("Diagnostic t=%.0f %s\n",world.elapsed,[[NSString alloc]initWithData:diagnostics encoding:NSUTF8StringEncoding].UTF8String);printf("t=%.0f waits=%lu geometryReject=%lu timeReject=%lu boarded=%lu alighted=%lu\n",world.elapsed,(unsigned long)world.transitMatchedWaits,(unsigned long)world.transitRejectedGeometry,(unsigned long)world.transitRejectedTime,(unsigned long)world.transitBoardedCount,(unsigned long)world.transitAlightedCount);fflush(stdout);}
    }
    NSData *diagnostics=[NSJSONSerialization dataWithJSONObject:world.transitDiagnostics options:0 error:NULL];printf("Final diagnostic %s\n",[[NSString alloc]initWithData:diagnostics encoding:NSUTF8StringEncoding].UTF8String);fflush(stdout);
    fprintf(stderr,"UNAVAILABLE: no complete natural resident+scheduled bus+later-stop ride in %ld simulated seconds (matches=%lu geometry=%lu time=%lu boarded=%lu alighted=%lu)\n",(long)seconds,(unsigned long)world.transitMatchedWaits,(unsigned long)world.transitRejectedGeometry,(unsigned long)world.transitRejectedTime,(unsigned long)world.transitBoardedCount,(unsigned long)world.transitAlightedCount);return 2;
}}
