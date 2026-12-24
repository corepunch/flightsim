#import "Checks.h"
#import "Common.h"
@interface HSession (ResponseReviewHUD)
- (void)updateHUD:(CGSize)viewport aspect:(float)aspect;
@end
#include <string.h>
#import <Metal/Metal.h>
#import <AppKit/AppKit.h>

// This is a read-only city-service scene pilot. Only the player's initial
// review start may be set to a real cooked sidewalk station before tick 0.
// No witness, vehicle, itinerary, traffic control or incident is fabricated.
static HWorld *World(BOOL pilot) {
    NSError *error=nil;
    HWorld *world=[[HWorld alloc] initWithDirectory:HTestMapDirectory() content:nil deferTraffic:YES error:&error];
    HCheck(world);
    if(pilot)HCheck([world enableServiceResponsePilot]);
    HCheck([world startTraffic:&error]);
    return world;
}
static void Print(NSString *label,NSDictionary *row) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:NULL];
    printf("%s %s\n",label.UTF8String,[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    fflush(stdout);
}
// Test-only declaration of the exact native eligibility predicate. Never
// duplicate a subset of its ownership/driver/route rules in the review.
@interface HWorld (ServiceRosterReview)
- (BOOL)serviceEligible:(HCar *)car;
- (nullable HCar *)carNamed:(nullable NSString *)name;
@end
static void PrintStartupRoster(HWorld *world) {
    NSMutableArray *candidates=[NSMutableArray array];
    for(HCar *car in world.cars){
        if(![world serviceEligible:car])continue;
        NSNumber *ground=[world.city groundSurfaceAt:car.position];
        BOOL initialGround=ground&&(!car.travelHeight||fabsf(car.travelHeight.floatValue-ground.floatValue)<=.5f);
        if(!initialGround)continue;
        [candidates addObject:@{@"id":car.identifier,@"style":@(car.style),@"flow":car.flow,
            @"next":@(car.patrol.next),@"x":@(car.position.x),@"z":@(car.position.y),
            @"bed":@([world.city trafficGround:car.position]),@"physicalHeight":car.travelHeight?:ground,
            @"role":@(car.cityServiceRole)}];
    }
    Print(@"STARTUP-ROSTER",@{@"existingCandidates":candidates,@"roles":world.serviceResponseReview[@"roles"],
        @"actualFleet":@(world.cars.count),@"actualPedestrians":@(world.npcs.count)});
}
static void CompareStartup(HWorld *stock,HWorld *pilot) {
    HCheck(stock.cars.count==pilot.cars.count&&stock.npcs.count==pilot.npcs.count);
    NSUInteger roles=0;
    for(NSUInteger i=0;i<stock.cars.count;i++){
        HCar *a=stock.cars[i],*b=pilot.cars[i];
        HCheck([a.identifier isEqual:b.identifier]&&a.style==b.style&&simd_distance(a.position,b.position)<1e-5f&&a.yaw==b.yaw&&a.speed==b.speed);
        HCheck((!a.patrol&&!b.patrol)||([a.patrol.route isEqual:b.patrol.route]&&a.patrol.next==b.patrol.next&&a.patrol.speed==b.patrol.speed));
        if(b.cityServiceRole){HCheck([b.model.identifier isEqual:@"regent"]&&b.civilianDriver&&b.flow&&!b.bus);++roles;}
        HCheck(!a.cityServiceRole);
    }
    HCheck(roles<10&&roles==[pilot.serviceResponseReview[@"roles"] count]);
    HCheck(![pilot enableServiceResponsePilot]&&![stock enableServiceResponsePilot]);
    printf("STARTUP original actors=%lu, roles=%lu, physical/route state identical\n",(unsigned long)pilot.cars.count,(unsigned long)roles);
}
static void Evidence(HWorld *w,HRenderer *view,SCNRenderer *r,simd_float2 q,NSURL *dir,NSString *name){
    CGSize size=CGSizeMake(1066,600);[view updateWorld:w dt:.05f viewport:size];float y=[w.city bed:q];
    // Photography camera only: every car and pedestrian retains normal poses.
    SCNNode *cam=r.pointOfView;cam.simdPosition=(simd_float3){q.x+5,y+4.5f,q.y+9};[cam lookAt:SCNVector3Make(q.x,y+.7,q.y)];
    [SCNTransaction flush];NSImage *im=[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSData *jpg=[[[NSBitmapImageRep alloc] initWithData:im.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.78}];
    HCheck(jpg.length&&[jpg writeToURL:[dir URLByAppendingPathComponent:name] atomically:YES]);
}
static int Round(HWorld *w,NSURL *dir){
    HCheck([w.city respondsToSelector:@selector(serviceBays)]&&w.city.serviceBays.count>=1);
    HRenderer *view=HTestRenderer(w);id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=view.scene;
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.fieldOfView=57;camera.camera.zFar=400;[renderer.scene.rootNode addChildNode:camera];renderer.pointOfView=camera;
    NSString *identity=nil;HCar *observed=nil;simd_float2 position={0},bay={0};BOOL captured=NO;float lastSpeed=0,maxStep=0,total=0;NSUInteger nearStop=0,overlaps=0;
    for(int tick=0;tick<30*300;tick++)@autoreleasepool{
        [w tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];NSDictionary *state=w.serviceResponseReview;
        if(!identity&&[state[@"assignment"] length]&&[state[@"routineBay"] count]==2){identity=state[@"assignment"];observed=[w carNamed:identity];HCheck(observed&&[w.cars containsObject:observed]);bay=(simd_float2){[state[@"routineBay"][0] floatValue],[state[@"routineBay"][1] floatValue]};position=observed.position;lastSpeed=observed.speed;
            simd_float2 best={0};float distance=INFINITY;
            for(NSInteger n=0;n<w.city.walkCount;n++)for(NSValue *node in [w.city walkPoints:n]){simd_float2 p=HVec(node);float d=simd_distance(p,bay);if(d>4.5f&&d<distance&&d<23&&[w clear:p radius:.38f]){distance=d;best=p;}}
            HCheck(isfinite(distance));[w.player enter:HActivityOnFoot vehicle:nil at:best];w.cameraYaw=HBearing(bay-best);
            printf("ROUTINE initial existing ID=%s selected without any incident, through=%ld target=%.3f,%.3f legal observer %.3f,%.3f\n",identity.UTF8String,(long)observed.flow.integerValue,bay.x,bay.y,best.x,best.y);fflush(stdout);
            Evidence(w,view,renderer,bay,dir,@"before.jpg");}
        if(!observed)continue;
        HCheck([w carNamed:identity]==observed&&[w.cars containsObject:observed]);
        float step=simd_distance(position,observed.position);maxStep=fmaxf(maxStep,step);total+=step;
        HCheck(step<=fmaxf(fabsf(observed.speed),fabsf(lastSpeed))/30.f+.15f);position=observed.position;lastSpeed=observed.speed;
        if(simd_distance(position,bay)<1.0f){for(HCar *other in w.cars)if(other!=observed&&[observed overlaps:other margin:0])++overlaps;
            if(fabsf(observed.speed)<.10f&&simd_distance(position,bay)<.46f)++nearStop;}
        if(!captured&&[state[@"dockStops"] unsignedIntegerValue]){Evidence(w,view,renderer,bay,dir,@"dwell.jpg");captured=YES;}
        if([state[@"dockReturns"] unsignedIntegerValue]){Evidence(w,view,renderer,bay,dir,@"rejoin.jpg");
            printf("ROUTINE actual ID=%s metres %.2f maximum tick %.3f stationary ticks %lu overlap samples %lu return speed %.2f incidents %lu\n",identity.UTF8String,total,maxStep,(unsigned long)nearStop,(unsigned long)overlaps,observed.speed,(unsigned long)[state[@"reports"] unsignedIntegerValue]);fflush(stdout);
            HCheck(captured&&nearStop>=90&&!overlaps&&total>20&&observed.speed>.2f&&![state[@"reports"] unsignedIntegerValue]);return 0;}
        if(tick%900==0){Print(@"ROUTINE progress",state);printf("pose %.3f %.3f v %.2f remaining %.2f\n",position.x,position.y,lastSpeed,simd_distance(bay,position));fflush(stdout);}
    }
    Print(@"ROUTINE not proved",w.serviceResponseReview);return 2;
}
static void SurveyWalls(HWorld *w) {
    // All candidate endpoints are native static colliders; look only at the
    // actual level. The player may operate an empty ordinary parked car.
    NSMutableArray *specs=[NSMutableArray array];
    for(NSDictionary *bay in w.city.serviceBays){simd_float2 q=HVec(bay[@"stop"]);NSNumber *flow=bay[@"flow"];
        float urgency=10000;
        for(NSDictionary *role in w.serviceResponseReview[@"roles"])if([role[@"flow"] isEqual:flow]&&[role[@"next"] integerValue]<[bay[@"enter"] integerValue])
            urgency=fminf(urgency,simd_distance(q,(simd_float2){[role[@"x"] floatValue],[role[@"z"] floatValue]}));
        if(urgency>210)continue;
        float level=[w.city trafficGround:q];NSSet *near=[w.city barriersNear:q radius:27 level:level];
        for(NSInteger pi=0;pi<w.city.parkingCount;++pi){simd_float3 pose=[w.city parkingPose:pi];simd_float2 start=pose.xy;
            if(simd_distance(start,q)>75)continue;
            for(NSValue *bv in near){HBarrier b=HBarrierUnbox(bv);if(b.half.x<1.3f)continue;
                simd_float2 tangent={cosf(b.yaw),-sinf(b.yaw)};
                for(int sample=-2;sample<=2;sample++){float side=HClamp(simd_dot(start-b.center,tangent)+3*sample,-b.half.x+.6f,b.half.x-.6f);
                    simd_float2 target=b.center+side*tangent,delta=target-start;float run=simd_length(delta);if(run<15||run>63||simd_distance(target,q)>24)continue;
                    float angle=fabsf(HShortAngle(HBearing(delta)-pose.z));if(angle>.95f||fabsf(simd_dot(delta/run,tangent))>.72f)continue;
                    BOOL clear=YES;for(float t=5;t<run-3;t+=1.3f){simd_float2 p=start+(delta/run)*t;NSNumber *y=[w.city groundSurfaceAt:p];if(!y||[w.city blocks:p radius:.55f altitude:y.floatValue+.75f travelHeight:nil]){clear=NO;break;}}
                    if(!clear)continue;float best=1e6f;NSInteger wr=-1,wi=-1;
                    for(NSInteger j=0;j<w.city.walkCount;j++){NSArray *walk=[w.city walkPoints:j];for(NSInteger n=0;n<walk.count;n++){simd_float2 v=HVec(walk[n]);float d=simd_distance(v,start);if(d<15.2f||d>26||d>=best||![w clear:v radius:.33f])continue;simd_float2 u=simd_normalize(start-v);BOOL go=YES;for(float f=1;f<d-3;f+=1.3){simd_float2 p=v+u*f;if([w.city blocks:p radius:.30f altitude:[w.city bed:p]+.75f travelHeight:nil]){go=NO;break;}}if(go){best=d;wr=j;wi=n;}}}
                    if(wr>=0)[specs addObject:@{@"parking":@(pi),@"target":@[@(target.x),@(target.y)],@"route":@(wr),@"index":@(wi),@"facing":@(angle),@"wallRun":@(run),@"serviceBay":@[ @(q.x),@(q.y) ]}];
                }
            }
        }
    }Print(@"WALL-SURVEY",@{@"fixtures":specs});
}
static int WallRun(HWorld *w,HSession *session,int argc,const char *argv[]) {
    HCheck(argc>=7);HCheck(MTLCreateSystemDefaultDevice());
    NSURL *dir=argc>8?[NSURL fileURLWithPath:@(argv[8]) isDirectory:YES]:nil;HRenderer *view=nil;SCNRenderer *renderer=nil;
    if(dir){view=[session valueForKey:@"renderer"];HCheck(view);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];renderer.scene=view.scene;renderer.overlaySKScene=session.hud;
       SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.fieldOfView=58;cam.camera.zFar=400;[view.scene.rootNode addChildNode:cam];renderer.pointOfView=cam;}
    NSInteger idx=atoi(argv[2]),walkn=atoi(argv[5]),wi=atoi(argv[6]);simd_float2 target={atof(argv[3]),atof(argv[4])};
    simd_float3 park=[w.city parkingPose:idx];simd_float2 start=HVec([w.city walkPoints:walkn][wi]);HCheck(simd_distance(start,park.xy)>14&&simd_distance(start,park.xy)<28&&[w clear:start radius:.33f]);
    [w.player enter:HActivityOnFoot vehicle:nil at:start];w.cameraYaw=HBearing(park.xy-start);
    NSString *identity=[NSString stringWithFormat:@"parked-%ld",(long)idx];BOOL entered=NO;NSUInteger held=0;float maxSpeed=0;HCar *observed=nil;simd_float2 prior=0;BOOL tracking=NO,shotReport=NO,shotStop=NO;float serviceTravel=0;NSString *negative=NSProcessInfo.processInfo.environment[@"HARBOR_RESPONSE_NEGATIVE"];NSUInteger peakHUD=0;
    for(int tick=0;tick<3300;++tick)@autoreleasepool{
        HarborInput in={0};HCar *car=[w carNamed:identity];NSDictionary *state=w.serviceResponseReview;
        if(!entered){if(tick>650){printf("FAIL ordinary car did not board parked %ld distance %.1f toast %s\n",(long)idx,simd_distance(w.player.position,park.xy),w.toast.UTF8String);return 2;}
            if(w.currentCar){if(w.currentCar!=car)return 2;entered=YES;}
            else if(car&&simd_distance(w.player.position,car.position)<4.0f){if(tick%28==0)in.interact=true;}
            else{simd_float2 d=park.xy-w.player.position;float len=simd_length(d);if(len>.05){simd_float2 f=HForward(w.cameraYaw),r={-f.y,f.x};in.move=(simd_float2){simd_dot(d/len,r),simd_dot(d/len,f)};}}
        }else if(![state[@"contacts"] unsignedIntegerValue]&&tick<650){
            if(argc>7 && tick<(int)(atof(argv[7])*30)){/* No trigger: hold parked without engaging reverse. */}else{
            simd_float2 d=target-car.position;float err=HShortAngle(HBearing(d)-car.yaw);in.move.x=HClamp(err*2.7f,-1,1);in.gas=getenv("HARBOR_RESPONSE_COAST_CONTROL") ? HClamp((13.f-car.speed)*.5f,0,1) : 1.f;maxSpeed=fmaxf(maxSpeed,car.speed); }
        }else { /* Releasing drive is neutral; holding reverse can cause a second contact. */ }
        [w tick:in dt:1.f/30 aspect:16.f/9];state=w.serviceResponseReview;peakHUD=MAX(peakHUD,w.civicAlert);
        if(tick==649||tick%450==0){printf("WALL t%.1f entered%d speed%.2f max%.2f targetD%.2f subjects%lu witnessed%lu duty%lu rejoin%lu\n",tick/30.,entered,car.speed,maxSpeed,simd_distance(target,car.position),(unsigned long)[state[@"contacts"] unsignedIntegerValue],(unsigned long)[state[@"reports"] unsignedIntegerValue],(unsigned long)[state[@"dockEvent"] unsignedIntegerValue],(unsigned long)[state[@"reportedDockReturns"] unsignedIntegerValue]);fflush(stdout);}
        if((tick>652&&![state[@"reports"] unsignedIntegerValue])||([state[@"unseen"] unsignedIntegerValue]&&![state[@"reports"] unsignedIntegerValue])){
            Print(@"WALL no witnessed incident",state);if(!negative)return 2;
            HCheck(entered&&maxSpeed>8.0f&&car.damage!=0&&!peakHUD&&![state[@"reports"] unsignedIntegerValue]&&![state[@"dockEvent"] unsignedIntegerValue]);
            if([negative isEqual:@"unseen"])HCheck([state[@"contacts"] unsignedIntegerValue]==1&&[state[@"unseen"] unsignedIntegerValue]==1);
            else {HCheck([negative isEqual:@"coast"]&&![state[@"contacts"] unsignedIntegerValue]);}
            return 0;}
        if([state[@"dockEvent"] unsignedIntegerValue]){
            HCar *c=[w carNamed:state[@"assignment"]];if(!tracking){tracking=YES;observed=c;prior=c.position;
                if(dir&&!shotReport){[session updateHUD:CGSizeMake(1066,600) aspect:16.f/9];Evidence(w,view,renderer,car.position,dir,@"incident.jpg");shotReport=YES;}}HCheck(c==observed);float d=simd_distance(c.position,prior);HCheck(d<.9f);serviceTravel+=d;prior=c.position;
            if([state[@"reportedDockStops"] unsignedIntegerValue]&&fabsf(c.speed)<.10f){++held;
                if(dir&&!shotStop){[session updateHUD:CGSizeMake(1066,600) aspect:16.f/9];Evidence(w,view,renderer,c.position,dir,@"response-stop.jpg");shotStop=YES;}}
        }
        if([state[@"reportedDockReturns"] unsignedIntegerValue]){Print(@"WALL witnessed and served",state);
            printf("served %s stayTicks %lu service travel %.2f actual driver %s\n",observed.identifier.UTF8String,(unsigned long)held,serviceTravel,identity.UTF8String);
            HCheck(!negative&&peakHUD==3&&[state[@"reports"] unsignedIntegerValue]==1&&held>=210&&serviceTravel>8&&observed.speed>.2f);
            if(dir){HCheck(shotReport&&shotStop);[session updateHUD:CGSizeMake(1066,600) aspect:16.f/9];Evidence(w,view,renderer,observed.position,dir,@"ordinary-service-resumed.jpg");}return 0;}
    }
    Print(@"WALL unproved",w.serviceResponseReview);return 2;
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        FSSetGame(@"HarborDistrict");HWorld *stock=World(NO),*pilot=World(YES);
        CompareStartup(stock,pilot);
        PrintStartupRoster(pilot);
        if(argc>1&&!strcmp(argv[1],"walls")){SurveyWalls(pilot);return 0;}
        if(argc>1&&!strcmp(argv[1],"wall")){
            stock=nil;pilot=nil;
            // A real production HSession; neither initial car nor witness is injected.
            FSSetGame(@"HarborDistrict");
            SCNScene *scene=[SCNScene scene];SCNNode *cam=[SCNNode node];[scene.rootNode addChildNode:cam];
            WorldScene *city=[[WorldScene alloc]initWithParent:scene.rootNode];
            HSession *session=[[HSession alloc]initWithMapDirectory:HTestMapDirectory() scene:scene camera:cam parent:scene.rootNode worldScene:city];
            HCheck(session);HWorld *actual=[session valueForKey:@"game"];HCheck([actual.serviceResponseReview[@"enabled"] boolValue]);
            HCheck([L10n(@"harbor.civic.three") length]&&![L10n(@"harbor.civic.three") isEqual:@"harbor.civic.three"]);
            return WallRun(actual,session,argc,argv);
        }
        if(argc==3&&!strcmp(argv[1],"round"))return Round(pilot,[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]);
        if(argc>1&&!strcmp(argv[1],"roster"))return 0;
        fputs("Usage: roster | walls | round DIR | wall PARK WALL_X WALL_Z WALK INDEX [WAIT_SECONDS [EVIDENCE_DIR]]\n",stderr);return 2;
    }
}
