// Actual native local character path through the ordinary Harbor session.
// A surveyed starting stance may be selected to exercise both physical doors;
// no vehicle, agenda, motion progress, suspension, or actor identity is edited.
// Output is a private, explicitly opted-in diagnostic (no raw assets in CI).
#import "Checks.h"
#import "Common.h"
#import "../cgame/HAction.h"
#import "../cgame/HCharacterAnimation.h"
#import <Metal/Metal.h>
#import <AppKit/AppKit.h>

@interface HWorld (PlayerActionsReview)
- (BOOL)entryClear:(simd_float2)point excluding:(HCar *)car;
@end

static const CGSize Viewport={960,540};

@interface PlayerWitness : NSObject
@property(nonatomic,strong) HSession *session;
@property(nonatomic,strong) HWorld *world;
@property(nonatomic,strong) HRenderer *renderer;
@property(nonatomic,strong) SCNRenderer *metal;
@property(nonatomic,strong) SCNScene *scene;
@property(nonatomic,strong) SCNNode *camera,*visual;
@property(nonatomic,strong) NSURL *output;
@property(nonatomic,copy) NSString *model;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSNumber *> *seen;
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *receiptRows,*privatePoseRows;
@property(nonatomic) NSUInteger frames,ticks;
@property(nonatomic) BOOL stock;
@property(nonatomic) double stoppedSeconds;
@property(nonatomic,copy) NSString *previousSemantic;
@property(nonatomic,strong) HPerson *rideActor;
@property(nonatomic,strong) SCNNode *rideVisual;
@property(nonatomic,copy) NSString *rideModel;
@property(nonatomic) NSUInteger rideSeatedTicks,rideGroundTicks;
@property(nonatomic) float rideSeatAnchorError;
@property(nonatomic) BOOL rideWasSeated,rideReturned;
@end
@implementation PlayerWitness
@end

static PlayerWitness *Start(NSURL *map,NSURL *output,NSData *questPack) {
    PlayerWitness *q=[PlayerWitness new];q.output=output;q.seen=[NSMutableDictionary dictionary];q.receiptRows=[NSMutableArray array];
    q.stock=[NSProcessInfo.processInfo.environment[@"HARBOR_ACTIONS_STOCK"]isEqual:@"1"];
    if(NSProcessInfo.processInfo.environment[@"HARBOR_ACTIONS_TRACE_PRIVATE"]){HCheck(!q.stock);q.privatePoseRows=[NSMutableArray array];}
    q.scene=SCNScene.scene;q.camera=SCNNode.node;[q.scene.rootNode addChildNode:q.camera];
    WorldScene *gallery=[[WorldScene alloc]initWithParent:q.scene.rootNode];
    q.session=[[HSession alloc]initWithMapDirectory:map questPack:questPack checkpoints:NO checkpointDirectory:nil scene:q.scene camera:q.camera parent:q.scene.rootNode worldScene:gallery];
    HCheck(q.session);[q.session setSoundEnabled:NO];q.world=[q.session valueForKey:@"game"];q.renderer=[q.session valueForKey:@"renderer"];
    HCheck(q.world&&q.renderer&&q.world.ambientPopulationEnabled);HCheck(!q.world.checkpointingEnabled);
    q.metal=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];HCheck(q.metal);
    q.metal.scene=q.scene;q.metal.pointOfView=q.camera;
    // The ordinary native session still updates its real HUD. A SceneKit
    // offscreen SpriteKit overlay snapshot can deadlock on some macOS builds;
    // keep the actual published game camera as the default capture path.
    if(NSProcessInfo.processInfo.environment[@"HARBOR_ACTIONS_HUD_SNAPSHOT"])q.metal.overlaySKScene=q.session.hud;
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:nil]);
    return q;
}

static BOOL HasStockSkin(SCNNode *node){
    if(node.skinner&&node.geometry)return YES;
    for(SCNNode *child in node.childNodes)if(HasStockSkin(child))return YES;
    return NO;
}
static NSString *ModelReceipt(PlayerWitness *q,NSDictionary *receipt,SCNNode *root,NSString *appearance){
    HCheck(root&&!root.hidden&&root.childNodes.count==1);
    SCNNode *visual=root.childNodes.firstObject;
    if(q.stock){
        HCheck([receipt[@"provider"]isEqual:@"stock"]&&[receipt[@"tracks"]count]&&HasStockSkin(visual));
        return [@"stock:" stringByAppendingString:appearance];
    }
    HCheck([receipt[@"provider"]isEqual:@"external"]&&[receipt[@"visible"]boolValue]&&
           [receipt[@"worldPose"]length]&&[receipt[@"model"]length]&&visual.geometry);
    return receipt[@"model"];
}
static NSDictionary *Receipt(PlayerWitness *q) {
    NSDictionary *r=[q.renderer characterReceiptForIdentity:@"player"];
    SCNNode *root=[q.scene.rootNode childNodeWithName:@"Harbor:pedestrian:player" recursively:YES];
    NSString *model=ModelReceipt(q,r,root,q.world.player.appearance);
    if(!q.model){q.model=model;q.visual=root.childNodes.firstObject;}
    HCheck([model isEqual:q.model]&&root.childNodes.firstObject==q.visual);
    HCarPose *vehiclePose=q.world.driverPose;
    HCharacterAction action=HCharacterActionForActor(q.world.player);
    if(vehiclePose){
        HCar *car=q.world.currentCar;
        if(!car)for(HCar *candidate in q.world.cars)if([candidate.identifier isEqual:vehiclePose.identifier]){car=candidate;break;}
        HCheck(car);action=HCharacterActionForVehiclePose(vehiclePose,car.model);
    }
    NSString *expected=HCharacterActionSemantic(action),*semantic=r[@"semantic"];
    BOOL settledRequest=action.kind==HCharacterActionIdle&&action.anchor==HCharacterAnchorGround;
    BOOL sameGait=([semantic isEqual:@"walk"]||[semantic isEqual:@"run"])&&[semantic isEqual:q.previousSemantic];
    float actualAnimationSpeed=[r[@"animationSpeedMps"]floatValue];
    HCheck([r[@"requestedSemantic"]isEqual:expected]);
    if(settledRequest&&actualAnimationSpeed<=1e-5f)q.stoppedSeconds+=1.0/30;
    else q.stoppedSeconds=0;
    // A one-frame simulation stop must not restart the source gait. Only the
    // same outgoing distance gait, with actual movement or within the common
    // stationary settle window, may remain during the idle request.
    BOOL legitimateSettle=settledRequest&&sameGait&&(actualAnimationSpeed>1e-5f||q.stoppedSeconds<SkeletalMotionTransitionSeconds+1e-6);
    if(!expected||(![semantic isEqual:expected]&&!legitimateSettle))NSLog(@"Action mismatch tick=%lu world=%.3f expected=%@ actual=%@ previous=%@ simulationSpeed=%.6f actualSpeed=%.6f stopped=%.6f",(unsigned long)q.ticks,q.world.elapsed,expected,semantic,q.previousSemantic,action.speed,actualAnimationSpeed,q.stoppedSeconds);
    HCheck(expected&&([semantic isEqual:expected]||legitimateSettle));
    if(!settledRequest||!sameGait)q.stoppedSeconds=0;
    q.previousSemantic=semantic;
    q.seen[semantic]=@([q.seen[semantic]unsignedIntegerValue]+1);
    simd_float4x4 rootMatrix;NSData *transform=r[@"rootTransform"];HCheck(transform.length==sizeof(rootMatrix));[transform getBytes:&rootMatrix length:sizeof(rootMatrix)];
    if(q.world.player.jumpElapsed)HCheck(fabsf(rootMatrix.columns[3].y-q.world.playerBase-[q.world.player jumpHeight])<.015f);
    if(q.world.driverPose&&!q.world.driverPose.seated){
        float phase=[r[@"phase"]floatValue];HCheck(fabsf(phase-action.progress)<.003f);
    }
    [q.receiptRows addObject:@{@"tick":@(q.ticks),@"worldTime":@(q.world.elapsed),@"model":q.model,@"semantic":semantic,
       @"actionKind":@(action.kind),@"actionAnchor":@(action.anchor),@"sourceProgress":@(action.progress),
       @"phase":r[@"phase"]?:@0,@"blend":r[@"blend"]?:@0,@"travel":r[@"travelMetres"]?:@0,
       @"x":@(q.world.player.position.x),@"z":@(q.world.player.position.y),@"jump":@([q.world.player jumpHeight]),
       @"yaw":@(q.world.player.yaw),@"speed":@(q.world.player.speed),@"anchorY":@(rootMatrix.columns[3].y)}];
    // Explicit owner-local QA only. Never publish per-bone source matrices in
    // a source repository, hosted CI artifact or external report.
    if(q.privatePoseRows)[q.privatePoseRows addObject:@{@"tick":@(q.ticks),@"worldPose":r[@"worldPose"],@"rootTransform":transform,
         @"scale":r[@"scale"],@"semantic":semantic,@"actionKind":@(action.kind),@"phase":r[@"phase"],@"blend":r[@"blend"],
         @"playerBase":@(q.world.playerBase),@"jump":@([q.world.player jumpHeight])}];
    return r;
}

static void RiderReceipt(PlayerWitness *q,NSDictionary *playerReceipt) {
    HPerson *p=q.rideActor;if(!p)return;
    NSDictionary *receipt=[q.renderer characterReceiptForIdentity:p.identifier];
    SCNNode *root=[q.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:p.identifier] recursively:YES];
    BOOL visible=receipt&&root&&!root.hidden&&(q.stock||[receipt[@"visible"]boolValue]);
    if(p.activity==HActivityRiding)HCheck(visible);
    if(!visible)return;
    NSString *model=ModelReceipt(q,receipt,root,p.appearance);
    if(!q.rideVisual){q.rideVisual=root.childNodes.firstObject;q.rideModel=model;}
    HCheck(q.rideVisual==root.childNodes.firstObject&&[q.rideModel isEqual:model]);
    if(p.activity==HActivityRiding){
        HCar *car=q.world.currentCar;HCheck(car&&[p.vehicleIdentifier isEqual:car.identifier]&&q.world.driverPose.seated);
        NSString *seat=HVehicleTake(@"seat-passenger",car.model.seatProfile);
        HCheck([receipt[@"semantic"]isEqual:seat]&&[receipt[@"phase"]floatValue]==1);
        simd_float4x4 driver,rider;NSData *a=playerReceipt[@"rootTransform"],*b=receipt[@"rootTransform"];
        HCheck(a.length==sizeof(driver)&&b.length==sizeof(rider));[a getBytes:&driver length:sizeof(driver)];[b getBytes:&rider length:sizeof(rider)];
        simd_float4x4 relative=simd_mul(simd_inverse(driver),rider);
        float driverHeight=HAppearanceHeight(@"player"),passengerHeight=HAppearanceHeight(p.appearance);
        simd_float3 expected={-2*car.model.seat.x,HVehicleSeatReferenceCushion*(driverHeight-passengerHeight)/HVehicleSeatReferenceHeight,0};
        float error=simd_distance(relative.columns[3].xyz,expected);q.rideSeatAnchorError=fmaxf(q.rideSeatAnchorError,error);HCheck(error<.005f);
        for(int i=0;i<3;i++)HCheck(simd_distance(relative.columns[i].xyz,matrix_identity_float4x4.columns[i].xyz)<.001f);
        q.rideWasSeated=YES;++q.rideSeatedTicks;
    }else if(p.activity==HActivityOnFoot){
        HCheck(![receipt[@"semantic"]hasPrefix:@"seat-"]);++q.rideGroundTicks;
        if(q.rideWasSeated)q.rideReturned=YES;
    }
}

static NSDictionary *Tick(PlayerWitness *q,HarborInput input,BOOL capture) {
    @autoreleasepool {
        [q.session tick:1.f/30 input:input viewport:Viewport];q.ticks++;
        NSDictionary *r=Receipt(q);RiderReceipt(q,r);
        if(capture&&q.ticks%2==0&&!NSProcessInfo.processInfo.environment[@"HARBOR_ACTIONS_NO_CAPTURE"]){
            // Fixed 15fps time base, ordinary published gameplay camera.
            q.metal.sceneTime=q.world.elapsed;
            NSImage *image=[q.metal snapshotAtTime:q.world.elapsed withSize:Viewport antialiasingMode:SCNAntialiasingModeNone];
            NSData *png=[[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation]representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            HCheck(png.length>1000&&[png writeToURL:[q.output URLByAppendingPathComponent:[NSString stringWithFormat:@"frame-%05lu.png",(unsigned long)q.frames++]] atomically:NO]);
        }
        return r;
    }
}

static void Finish(PlayerWitness *q) {
    NSMutableDictionary *result=[@{@"model":q.model,@"provider":q.stock?@"stock":@"external",@"ticks":@(q.ticks),@"frames":@(q.frames),@"semantics":q.seen,@"samples":q.receiptRows} mutableCopy];
    if(q.rideActor)result[@"rider"]=@{@"identity":q.rideActor.identifier,@"model":q.rideModel?:@"",@"seatedTicks":@(q.rideSeatedTicks),@"groundTicks":@(q.rideGroundTicks),@"maxRelativeSeatAnchorError":@(q.rideSeatAnchorError),@"returnedToGround":@(q.rideReturned)};
    NSData *data=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil];
    HCheck(data&&[data writeToURL:[q.output URLByAppendingPathComponent:@"receipt.json"] atomically:YES]);
    if(q.privatePoseRows){
        NSData *local=[NSPropertyListSerialization dataWithPropertyList:@{@"privateLocalOnly":@YES,@"model":q.model,@"rows":q.privatePoseRows} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        HCheck(local&&[local writeToURL:[q.output URLByAppendingPathComponent:@"private-mixed-pose-trace.plist"] atomically:YES]);
    }
    NSLog(@"Actual ordinary session one model %@ %lu published ticks; actions %@",q.model,(unsigned long)q.ticks,q.seen);
}

static float FreeDistance(HWorld *w,simd_float2 start,float yaw) {
    float distance=0;
    for(float d=.25f;d<=12;d+=.25f) {
        simd_float2 p=start+HForward(yaw)*d;
        if(![w clear:p radius:.40f])break;
        BOOL car=NO;
        for(HCar *c in w.cars)if([c bodyDistanceTo:p]<.45f){car=YES;break;}
        if(car)break;
        distance=d;
    }
    return distance;
}

static void Locomotion(PlayerWitness *q) {
    HWorld *w=q.world;simd_float2 start=w.player.position;
    float best=0,yaw=w.cameraYaw;
    for(int i=0;i<32;i++){float angle=i*(2*M_PI/32);float d=FreeDistance(w,start,angle);if(d>best){best=d;yaw=angle;}}
    HCheck(best>=5);w.cameraYaw=yaw;
    for(int i=0;i<30;i++)Tick(q,(HarborInput){0},YES);
    for(int i=0;i<40;i++)Tick(q,(HarborInput){.move={0,.20f}},YES);
    for(int i=0;i<30;i++)Tick(q,(HarborInput){.move={0,1}},YES);
    for(int i=0;i<15;i++)Tick(q,(HarborInput){0},YES);
    HCheck(q.seen[@"walk"].intValue>=10&&q.seen[@"run"].intValue>=10&&simd_distance(w.player.position,start)>3);
    float apex=0;for(int i=0;i<30;i++){Tick(q,(HarborInput){.jump=i==0},YES);apex=fmaxf(apex,[w.player jumpHeight]);}
    HCheck(apex>.395f&&!w.player.jumpElapsed&&q.seen[@"jump"].intValue>=24);
    for(int i=0;i<15;i++)Tick(q,(HarborInput){.shutter=i==0},YES);
    HCheck(!w.player.swingAge&&q.seen[@"punch"].intValue>=9);
    Finish(q);
}

static HCar *ChooseCar(PlayerWitness *q,HCarSide side,HCarTracks **trackOut,BOOL oppositeBlocked) {
    NSArray<HCarTracks *> *tracks=[HCarTracks entryTracksWithError:nil];HCheck(tracks.count==2);
    HCar *best=nil;float distance=INFINITY;
    for(HCar *car in q.world.cars) {
        if(car.bus||car.patrol||car.civilianDriver||car.civilianPassenger||fabsf(car.speed)>.01f)continue;
        HCarTracks *track=[tracks[side]fittedTo:car.model];simd_float2 stance=[car worldPoint:track.stance];
        float d=simd_distance(stance,q.world.player.position);if(d>=distance||d>115)continue;
        if(fabsf([q.world.city surface:car.position from:car.travelHeight]-q.world.playerBase)>1.5f)continue;
        BOOL (^clear)(simd_float2)=^BOOL(simd_float2 p){return [q.world entryClear:p excluding:car];};
        if(!clear(stance)||![track doorClearOn:car free:clear])continue;
        if(oppositeBlocked){
            HCarSide opposite=side==HCarSideLeft?HCarSideRight:HCarSideLeft;
            HCarTracks *otherTrack=[tracks[opposite]fittedTo:car.model];
            // Only a real static world obstacle qualifies (a passing
            // traffic car may disappear before the exit is requested).
            BOOL (^staticClear)(simd_float2)=^BOOL(simd_float2 p){return [q.world clear:p radius:.38f];};
            if(staticClear([car worldPoint:otherTrack.stance])&&[otherTrack doorClearOn:car free:staticClear])continue;
            best=car;distance=d;*trackOut=track;continue;
        }
        // A genuine parking departure must have space ahead; no obstacle is removed.
        BOOL ahead=YES;for(float t=2.2;t<7;t+=.4f){simd_float2 p=car.position+HForward(car.yaw)*t;
            if(![q.world clear:p radius:.8f]){ahead=NO;break;}
            for(HCar *other in q.world.cars)if(other!=car&&[other bodyDistanceTo:p]<.8f){ahead=NO;break;}
            if(!ahead)break;}
        if(!ahead)continue;best=car;distance=d;*trackOut=track;
    }
    return best;
}

static void DoorAndDrive(PlayerWitness *q,HCarSide side) {
    HWorld *w=q.world;HCarTracks *track=nil;HCar *car=ChooseCar(q,side,&track,NO);HCheck(car&&track);NSString *carID=car.identifier.copy;simd_float2 stance=[car worldPoint:track.stance];
    // Explicit deterministic start on the actual surveyed empty parked car's
    // validated stance. The actor is moved once before input begins; the car
    // and all other actors retain their real production world state.
    [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.cameraYaw=car.yaw;
    NSLog(@"Actual %@ door fixture car=%@ model=%@ stance %.3f %.3f",side==HCarSideLeft?@"left":@"right",carID,car.model.identifier,stance.x,stance.y);
    for(int i=0;i<12;i++)Tick(q,(HarborInput){0},YES);
    Tick(q,(HarborInput){.interact=true},YES);
    HCheck(w.carTransition&&[w.carTransition.identifier isEqual:carID]&&w.carTransition.side==side);
    BOOL opened=NO,closed=NO;NSUInteger entryTicks=0;
    for(int i=0;i<240&&w.carTransition;i++){
        HCarPose *p=w.driverPose;if(p){opened|=p.sample.opening>.99f;closed|=opened&&p.sample.opening<.01f;++entryTicks;}
        Tick(q,(HarborInput){0},YES);
    }
    HCheck(opened&&closed&&entryTicks>=30&&[w.occupiedCar isEqual:carID]&&w.driverPose.seated);
    for(int i=0;i<18;i++)Tick(q,(HarborInput){0},YES);
    simd_float2 start=car.position;
    for(int i=0;i<50;i++)Tick(q,(HarborInput){.gas=.42f},YES);
    for(int i=0;i<45;i++){Tick(q,(HarborInput){.brake=.85f},YES);if(fabsf(car.speed)<.10f&&i>4)break;}
    HCheck([w.occupiedCar isEqual:carID]&&simd_distance(car.position,start)>1.0f);
    NSLog(@"Actual car travelled %.3f m under normal input",simd_distance(car.position,start));
    for(int i=0;i<45&&fabsf(car.speed)>.15f;i++)Tick(q,(HarborInput){.brake=1},YES);
    HCheck(fabsf(car.speed)<.2f);
    Tick(q,(HarborInput){.interact=true},YES);HCheck(w.carTransition&&w.carTransition.direction==HCarExit);
    NSUInteger exitTicks=0;for(int i=0;i<240&&w.carTransition;i++){Tick(q,(HarborInput){0},YES);exitTicks++;}
    HCheck(exitTicks>=30&&!w.occupiedCar&&w.player.activity==HActivityOnFoot);
    for(int i=0;i<15;i++)Tick(q,(HarborInput){0},YES);
    Finish(q);
}

static BOOL RightExit(PlayerWitness *q) {
    HWorld *w=q.world;HCarTracks *track=nil;HCar *car=ChooseCar(q,HCarSideRight,&track,YES);
    // Search only genuine active authored parking, never inject a blocker or
    // reorder the door-choice rule. Each viewpoint is a deterministic fresh
    // surveyed fixture start, before any door interaction is attempted.
    const simd_float2 viewpoints[]={{-120,58},{-465,75.727f},{-70.4,-112.4},{878,-207},{-778.35f,660.513f}};
    for(int i=0;!car&&i<sizeof(viewpoints)/sizeof(*viewpoints);i++){
        simd_float2 p=viewpoints[i];if(![w clear:p radius:.38f])continue;
        [w.player enter:HActivityOnFoot vehicle:nil at:p];Tick(q,(HarborInput){0},NO);
        car=ChooseCar(q,HCarSideRight,&track,YES);
    }
    if(!car||!track){NSLog(@"SKIP no naturally statically blocked opposite door in the surveyed fixture viewpoints; no car or obstacle was injected.");return NO;}
    NSString *carID=car.identifier.copy;simd_float2 stance=[car worldPoint:track.stance];
    [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.cameraYaw=car.yaw;
    NSLog(@"Actual naturally blocked-left car=%@ model=%@ right stance %.3f %.3f",carID,car.model.identifier,stance.x,stance.y);
    for(int i=0;i<12;i++)Tick(q,(HarborInput){0},YES);
    Tick(q,(HarborInput){.interact=true},YES);HCheck(w.carTransition&&w.carTransition.side==HCarSideRight);
    for(int i=0;i<240&&w.carTransition;i++)Tick(q,(HarborInput){0},YES);
    HCheck(w.driverPose.seated&&[w.occupiedCar isEqual:carID]);
    for(int i=0;i<12;i++)Tick(q,(HarborInput){0},YES);
    Tick(q,(HarborInput){.interact=true},YES);
    NSLog(@"Actual exit selection side %@, notice %@",w.carTransition?@(w.carTransition.side):@(-1),w.toast);
    HCheck(w.carTransition&&w.carTransition.direction==HCarExit&&w.carTransition.side==HCarSideRight);
    NSUInteger exitTicks=0;for(int i=0;i<240&&w.carTransition;i++){Tick(q,(HarborInput){0},YES);exitTicks++;}
    HCheck(exitTicks>=30&&!w.occupiedCar&&w.player.activity==HActivityOnFoot);
    for(int i=0;i<12;i++)Tick(q,(HarborInput){0},YES);
    Finish(q);return YES;
}

static simd_float2 RidePoint(id row){simd_float2 p;HCheck(HPoint(row,&p));return p;}
static void RideWalk(PlayerWitness *q,simd_float2 target){
    HWorld *w=q.world;
    for(int tick=0;tick<600;tick++){simd_float2 delta=target-w.player.position;float range=simd_length(delta);
        if(range<.18f){for(int i=0;i<5;i++)Tick(q,(HarborInput){0},NO);return;}
        simd_float2 f=HForward(w.cameraYaw),r={-f.y,f.x},move=delta/range*fminf(.50f,range*.8f),before=w.player.position;
        Tick(q,(HarborInput){.move={simd_dot(move,r),simd_dot(move,f)}},NO);
        HCheck(w.player.activity==HActivityOnFoot&&simd_distance(before,w.player.position)<.3f);
    }
    NSLog(@"Actual mission walk blocked at %.2f %.2f toward %.2f %.2f",w.player.position.x,w.player.position.y,target.x,target.y);HCheck(NO);
}
static float RideDrive(PlayerWitness *q,NSArray *rows,NSInteger expected){
    HWorld *w=q.world;HCar *car=w.currentCar;HCheck(car&&[car.identifier isEqual:@"parked-0"]);
    NSMutableArray *points=[NSMutableArray array];for(id row in rows)[points addObject:HBox(RidePoint(row))];
    HPatrol *path=[HPatrol new];path.route=points;path.next=1;path.flow=@0;path.speed=4.5f;
    simd_float2 end=HVec(points.lastObject),previous=car.position;float length=0,travel=0;
    for(NSUInteger i=1;i<points.count;i++)length+=simd_distance(HVec(points[i-1]),HVec(points[i]));
    for(int tick=0;tick<(int)((length/.8f+35)*30);tick++)@autoreleasepool{
        float speed=car.speed,range=simd_distance(car.position,end);
        simd_float2 aim=[path lookAheadFrom:car.position metres:fmaxf(2.5f,1.8f+.4f*speed)];
        float error=HShortAngle(HBearing(aim-car.position)-car.yaw),goal=fminf(path.speed,[path safeSpeedFrom:car.position brake:4]);
        goal=fminf(goal,fmaxf(1,4.5f-3*fabsf(error)));if(path.lastLeg||range<8)goal=fminf(goal,sqrtf(3*fmaxf(0,range-.25f)));
        HarborInput input={.move={HClamp(error*2.7f,-1,1),0},.gas=HClamp((goal-speed)*.55f,0,1),.brake=speed>.4f?HClamp((speed-goal)*.55f,0,1):0};
        if(range<.65f)input=(HarborInput){.brake=speed>.4f?1:0};
        Tick(q,input,NO);float step=simd_distance(previous,car.position);travel+=step;previous=car.position;
        HCheck(w.currentCar==car&&car.damage==0&&step<.6f&&isfinite(w.playerBase));
        if(fabsf(car.speed)<.25f&&simd_distance(car.position,end)<.85f){
            // In the final leg an unblocked authored drop may complete the
            // optional mission immediately; never inject or remove a blocker.
            BOOL reached=w.missions.missionIndex==0&&w.missions.stepIndex==expected;
            if(expected==3&&q.rideWasSeated&&q.rideActor.activity==HActivityOnFoot)reached|=w.missions.missionIndex==1;
            HCheck(reached&&travel>length*.86f&&travel<length*1.18f);NSLog(@"Actual mission drove %.1fm, expected %.1fm, stop %.3f",travel,length,car.speed);return travel;
        }
        if(!(tick%300))NSLog(@"Mission native t%.1f next%ld/%lu pos %.2f %.2f remaining %.1f",w.elapsed,(long)path.next,points.count,car.position.x,car.position.y,range);
    }
    HCheck(NO);return 0;
}
static void CabinSnapshot(PlayerWitness *q,HCar *car){
    if(NSProcessInfo.processInfo.environment[@"HARBOR_ACTIONS_NO_CAPTURE"])return;
    HCheck(q.rideActor.activity==HActivityRiding&&q.world.currentCar==car);
    NSDictionary *receipt=[q.renderer characterReceiptForIdentity:q.rideActor.identifier];simd_float4x4 rider;
    NSData *transform=receipt[@"rootTransform"];HCheck(transform.length==sizeof(rider));[transform getBytes:&rider length:sizeof(rider)];
    SCNNode *observer=SCNNode.node;observer.camera=SCNCamera.camera;observer.camera.fieldOfView=43;observer.camera.zNear=.05;[q.scene.rootNode addChildNode:observer];
    SCNNode *normal=q.metal.pointOfView;q.metal.pointOfView=observer;
    // Diagnostic camera looks through the real passenger-side glass, keeping
    // every physical vehicle/actor face and actual lighting. No geometry is
    // hidden or replaced; this is separately named, not a gameplay camera.
    float passengerSign=car.model.seat.x>0?-1:1;
    simd_float3 target=simd_mul(rider,(simd_float4){0,1.05f,0,1}).xyz;
    const float longitudinal[]={-1.6f,1.6f};
    for(int i=0;i<2;i++){
        simd_float3 eye=simd_mul(rider,(simd_float4){passengerSign*(car.model.halfSize.x+1.05f),1.25f,longitudinal[i],1}).xyz;
        simd_float3 back=simd_normalize(eye-target),right=simd_normalize(simd_cross((simd_float3){0,1,0},back)),up=simd_cross(back,right);
        observer.simdTransform=(simd_float4x4){.columns={{right.x,right.y,right.z,0},{up.x,up.y,up.z,0},{back.x,back.y,back.z,0},{eye.x,eye.y,eye.z,1}}};
        NSImage *image=[q.metal snapshotAtTime:q.world.elapsed withSize:Viewport antialiasingMode:SCNAntialiasingModeNone];
        NSData *png=[[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation]representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        HCheck(png.length>1000&&[png writeToURL:[q.output URLByAppendingPathComponent:[NSString stringWithFormat:@"actual-cabin-review-%d.png",i]] atomically:NO]);
    }
    q.metal.pointOfView=normal;[observer removeFromParentNode];
}
static void MissionRide(PlayerWitness *q,NSDictionary *fixture){
    HWorld *w=q.world;HCheck([w.missions.mission[@"id"]isEqual:@"late-shift-ride"]);
    for(HPerson *p in w.npcs)if([p.identifier isEqual:@"walker-150"]){q.rideActor=p;break;}
    HCar *taxi=nil;for(HCar *c in w.cars)if([c.identifier isEqual:@"parked-0"]){taxi=c;break;}
    HCheck(q.rideActor&&taxi&&[taxi.model.identifier isEqual:@"bahia"]&&simd_distance(taxi.position,(simd_float2){[fixture[@"startCar"][0]floatValue],[fixture[@"startCar"][1]floatValue]})<.03f);
    RideWalk(q,(simd_float2){w.player.position.x,-112});RideWalk(q,(simd_float2){-62,-112});
    Tick(q,(HarborInput){.interact=true},YES);HCheck(w.missions.stepIndex==1&&q.rideActor.activity==HActivityOnFoot&&q.rideVisual);
    RideWalk(q,(simd_float2){taxi.position.x,-112});Tick(q,(HarborInput){.interact=true},YES);HCheck(w.carTransition);
    for(int i=0;i<450&&w.carTransition;i++)Tick(q,(HarborInput){0},NO);
    HCheck(!w.carTransition&&w.currentCar==taxi&&w.missions.stepIndex==2);
    float distance=RideDrive(q,fixture[@"pickup"],3);HCheck(q.rideActor.activity==HActivityRiding&&q.rideSeatedTicks);
    for(int i=0;i<12;i++)Tick(q,(HarborInput){0},YES);
    CabinSnapshot(q,taxi);
    distance+=RideDrive(q,fixture[@"ride"],3);
    for(int i=0;i<30*20&&q.rideActor.activity==HActivityRiding;i++)Tick(q,(HarborInput){0},NO);
    HCheck(distance>190&&w.currentCar==taxi&&q.rideActor.activity==HActivityOnFoot&&!q.rideActor.vehicleIdentifier&&w.missions.missionIndex==1);
    for(int i=0;i<12;i++)Tick(q,(HarborInput){0},YES);
    HCheck(q.rideReturned&&q.rideGroundTicks&&q.rideSeatedTicks>100&&q.rideSeatAnchorError<.005f);
    NSLog(@"Actual mission same rider %@ model %@ boarded/drove/dropped %.1fm; %lu native seated ticks, max relative anchor %.6fm, returned same node",q.rideActor.identifier,q.rideModel,distance,(unsigned long)q.rideSeatedTicks,q.rideSeatAnchorError);Finish(q);
}

int main(int argc,char **argv){@autoreleasepool{
    HCheck(argc==4||argc==6);[NSApplication sharedApplication];HCheck(MTLCreateSystemDefaultDevice());
    FSSetGame(@"HarborDistrict");NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSURL *out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];NSString *mode=@(argv[3]);
    NSData *questPack=argc==6?[NSData dataWithContentsOfFile:@(argv[4])]:nil;HCheck(([mode isEqual:@"mission-ride"]&&questPack)||(![mode isEqual:@"mission-ride"]&&argc==4));
    PlayerWitness *q=Start(map,out,questPack);
    if([mode isEqual:@"locomotion"])Locomotion(q);
    else if([mode isEqual:@"left"])DoorAndDrive(q,HCarSideLeft);
    else if([mode isEqual:@"right"])DoorAndDrive(q,HCarSideRight);
    else if([mode isEqual:@"right-exit"]){if(!RightExit(q))return 77;}
    else if([mode isEqual:@"mission-ride"]){NSDictionary *fixture=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[5])]options:0 error:nil];HCheck(fixture);MissionRide(q,fixture);}
    else HCheck(NO);
    return 0;
}}
