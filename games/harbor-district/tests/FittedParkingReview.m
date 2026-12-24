// Actual stock player and original parked-car interactions. The initial
// observer is a legal public ingress; no vehicle or actor is created by
// this witness and all subsequent movement uses game input and fixed ticks.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
#import <objc/runtime.h>

// Review-only passive receipt of the actual traffic controller's own
// snapshot and returned brake/drive demand. No actor, input or signal
// is changed by the observer.
static HCarControls (*ObservedTraffic)(HCar*,SEL,float,simd_float2,HTrafficSnapshot,NSNumber*);
static float ActualClock;
static HCarControls ObserveDrivenConflict(HCar* car,SEL sel,float dt,simd_float2 player,HTrafficSnapshot street,NSNumber*approach) {
    HCarControls result=ObservedTraffic(car,sel,dt,player,street,approach);
    if(!street.driver||street.driver==car)return result;
    for(NSUInteger i=0;i<street.carCount;++i){
        HCarObstacle other=street.cars[i];if(other.car!=street.driver)continue;
        simd_float2 to=other.position-car.position;if(simd_length_squared(to)>16*16)continue;
        simd_float2 nose=HForward(car.yaw),right={-nose.y,nose.x},n=HForward(other.car.yaw),r={-n.y,n.x};
        float along=simd_dot(to,nose),side=fabsf(simd_dot(to,right));
        float oldWidth=car.model.halfSize.x+(car.patrol.flow?.2f:.7f)+other.halfSize.x;
        float transverse=fabsf(simd_dot(n,right))*other.halfSize.y+fabsf(simd_dot(r,right))*other.halfSize.x;
        float ahead=fabsf(simd_dot(n,nose))*other.halfSize.y+fabsf(simd_dot(r,nose))*other.halfSize.x;
        float gap=along-car.model.halfSize.y-ahead;BOOL old=along>0&&side<oldWidth,actual=along>0&&side<car.model.halfSize.x+transverse;
        printf("CONTROLLER\t%.4f\t%s\t%s\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%d\t%d\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\n",
               ActualClock,car.identifier.UTF8String,other.car.identifier.UTF8String,
               car.position.x,car.position.y,car.yaw,car.speed,other.position.x,other.position.y,other.car.yaw,other.car.speed,
               along,side,oldWidth,car.model.halfSize.x+transverse,gap,old,actual,result.drive,result.brake,result.clearance,
               car.model.halfSize.y,other.halfSize.y);
    }
    return result;
}
static void InstallDrivenConflictTrace(void){
    Method m=class_getInstanceMethod(HCar.class,@selector(trafficControls:player:traffic:approach:));HCheck(m);
    ObservedTraffic=(HCarControls (*)(HCar*,SEL,float,simd_float2,HTrafficSnapshot,NSNumber*))method_getImplementation(m);
    method_setImplementation(m,(IMP)ObserveDrivenConflict);
}

@interface HWorld (FittedParkingSaveReview)
- (nullable NSDictionary *)makeCompletedCheckpoint;
- (BOOL)checkpointCarID:(NSString *)identifier model:(HCarModel *)model style:(NSUInteger)style generations:(NSMutableDictionary *)generations;
@end
static BOOL Free(HWorld*w,simd_float2 p){
    NSNumber *g=[w.city groundSurfaceAt:p];if(!g||[w.city blocks:p radius:.38f altitude:-INFINITY travelHeight:g])return NO;
    for(HCar*c in w.cars)if([c bodyDistanceTo:p]<.40f)return NO;
    return YES;
}
static void Step(HWorld*w,HarborInput input){ActualClock=w.elapsed;[w tick:input dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);}
static BOOL Walk(HWorld*w,NSArray *route){
    for(NSUInteger i=1;i<route.count;++i){
        simd_float2 target;HCheck(HPoint(route[i],&target));float best=INFINITY,stuck=0;
        for(int tick=0;tick<60*48;++tick){
            float d=simd_distance(w.player.position,target);if(d<.32f)break;
            if(d+.02f<best){best=d;stuck=0;}else stuck+=1.f/60;
            if(stuck>12)return NO;
            simd_float2 u=simd_normalize(target-w.player.position);
            float delta=HClamp(HShortAngle(HBearing(u)-w.cameraYaw),-.045f,.045f);
            simd_float2 f=HForward(w.cameraYaw+delta),r={-f.y,f.x};float strength=fminf(.30f,fmaxf(.07f,d*.4f));
            simd_float2 before=w.player.position;Step(w,(HarborInput){.move={simd_dot(u,r)*strength,simd_dot(u,f)*strength},.lookDelta={delta,0}});
            HCheck(simd_distance(before,w.player.position)<.115f);
        }
        if(simd_distance(w.player.position,target)>.40f)return NO;
    }
    return YES;
}
// Test player uses a real gap acceptance decision before moving a
// fitted vehicle out across the sidewalk and onto a live road. The old
// fixed one-pose probe missed moving cars crossing the driveway laterally.
static BOOL Threat(HWorld*w,HCar*c,simd_float2 direction,float remaining) {
    simd_float2 half=c.model.halfSize+(simd_float2){.18f,.18f};
    float level=[w.city surface:c.position from:c.travelHeight];
    for(HCar *other in w.cars)if(other!=c&&simd_distance(c.position,other.position)<30&&fabsf([w.city surface:other.position from:other.travelHeight]-level)<2.25f){
        simd_float2 velocity=HForward(other.yaw)*other.speed;
        for(int sample=0;sample<=12;++sample){
            float t=sample*.20f;
            float moving=fminf(1.38f*t,fabsf(c.speed)*t+.65f*t*t);
            simd_float2 next=c.position+direction*(fminf(fmaxf(0,remaining),moving)+.12f);
            simd_float2 incoming=other.position+velocity*t;
            if(HFootprintsOverlap(next,c.yaw,half,incoming,other.yaw,other.model.halfSize,.10f)){
                // If already in near contact, backing away must still be
                // allowed. Do not wait while an actual incoming car closes.
                BOOL clearing=simd_dot(other.position-c.position,direction)<0&&
                    simd_distance_squared(incoming,next)+.001f>=simd_distance_squared(other.position,c.position)&&
                    !HFootprintsOverlap(next,c.yaw,c.model.halfSize,incoming,other.yaw,other.model.halfSize,.01f);
                if(clearing)continue;
                return YES;
            }
        }
    }
    for(HPerson*p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(c.position,p.position)<10){
        simd_float2 velocity=HForward(p.yaw)*p.speed;
        for(int sample=0;sample<=8;++sample){
            float t=sample*.20f;
            float moving=fminf(1.38f*t,fabsf(c.speed)*t+.65f*t*t);
            simd_float2 next=c.position+direction*fminf(fmaxf(0,remaining),moving);
            simd_float2 d=p.position+velocity*t-next;
            float ahead=simd_dot(d,direction);
            if(ahead>-.2f&&ahead<c.model.halfSize.y+.75f&&fabsf(d.x*direction.y-d.y*direction.x)<c.model.halfSize.x+.63f)return YES;
        }
    }
    return NO;
}
static void DriveFailure(HWorld*w,HCar*c,float remaining,float side,uint32_t damage,const char *reason){
    printf("ACTUAL DRIVE BLOCK %s %s t%.3f x%.3f z%.3f gap%.3f lateral%.3f speed%.3f yaw%.3f steer%.3f damage%u/%u\n",
           c.identifier.UTF8String,reason,w.elapsed,c.position.x,c.position.y,remaining,side,c.speed,c.yaw,c.steering,c.damage,damage);
    for(HCar *o in w.cars)if(o!=c&&simd_distance(c.position,o.position)<8.0f)
        printf(" ACTUAL NEAR CAR %s model%s x%.3f z%.3f yaw%.3f speed%.3f flow%ld separation%.3f overlap%d\n",o.identifier.UTF8String,o.model.identifier.UTF8String,o.position.x,o.position.y,o.yaw,o.speed,(long)o.flow.integerValue,[o bodyDistanceTo:c.position],[c overlaps:o margin:0]);
    for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(c.position,p.position)<6)
        printf(" ACTUAL NEAR WALKER %s x%.3f z%.3f yaw%.3f speed%.3f distance%.3f\n",p.identifier.UTF8String,p.position.x,p.position.y,p.yaw,p.speed,[c bodyDistanceTo:p.position]);
}
static BOOL Drive(HWorld*w,HCar*c,simd_float2 start,simd_float2 mouth,BOOL reverse,float *travel){
    simd_float2 u=simd_normalize(mouth-start),v={-u.y,u.x},goal=reverse?start:mouth;float dir=reverse?-1:1,maxLateral=0,initial=fabsf(c.speed);
    uint32_t damage=c.damage;
    for(int tick=0;tick<60*75;++tick){
        simd_float2 diff=c.position-goal;float remaining=-dir*simd_dot(diff,u),side=simd_dot(c.position-start,v);
        maxLateral=fmaxf(maxLateral,fabsf(side));
        if(remaining<.22f&&fabsf(c.speed)<.10f&&simd_distance(c.position,goal)<.55f){
            printf("DRIVE PHYSICAL %s %s %.2fm endpoint error%.3f max lateral%.3f damage%u\n",c.identifier.UTF8String,reverse?"return":"out",*travel,simd_distance(c.position,goal),maxLateral,c.damage);return c.damage==damage;
        }
        if(remaining<-.60f||fabsf(side)>.42f||c.damage!=damage){
            DriveFailure(w,c,remaining,side,damage,c.damage!=damage?"damage":fabsf(side)>.42f?"lateral":"overshoot");return NO;}

        float speed=dir*c.speed,desired=fminf(1.38f,sqrtf(fmaxf(0,remaining-.12f)*2*.9f));
        BOOL blocked=Threat(w,c,u*dir,remaining);if(blocked)desired=0;
        float yaw=HBearing(simd_normalize(u-dir*side*.75f*v));float angle=HShortAngle(yaw-c.yaw);
        HarborInput input={.move={HClamp(dir*angle/.50f,-.45f,.45f),0}};
        if(blocked&&speed>.11f){if(reverse)input.gas=.36f;else input.brake=.36f;}
        else if(speed<desired-.10f&&remaining>.18f&&!blocked){if(reverse)input.brake=.15f;else input.gas=.13f;}
        else if(speed>desired+.16f&&speed>.36f){if(reverse)input.gas=.22f;else input.brake=.22f;}
        simd_float2 before=c.position;Step(w,input);float d=simd_distance(before,c.position);HCheck(d<.14f);*travel+=d;
        if(tick%600==0)printf("DRIVE STEP %s %s t%.1f gap%.3f lateral%.3f speed%.3f blocked%d initial%.3f\n",c.identifier.UTF8String,reverse?"return":"out",w.elapsed,remaining,side,c.speed,blocked,initial);
    }
    simd_float2 diff=c.position-goal;DriveFailure(w,c,-dir*simd_dot(diff,u),simd_dot(c.position-start,v),damage,"bounded safe-gap wait");
    return NO;
}
static void ParkingSnapshot(SCNRenderer*r,HRenderer*v,HWorld*w,NSURL*out,NSString *filename){
    CGSize size={1280,720};for(int i=0;i<8;i++){[v updateWorld:w dt:1.f/60 viewport:size];[SCNTransaction flush];}
    NSBitmapImageRep *b=[NSBitmapImageRep imageRepWithData:[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone].TIFFRepresentation];
    NSData *jpg=[b representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.82}];HCheck([jpg writeToURL:[out URLByAppendingPathComponent:filename] atomically:YES]);
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc>=4);FSSetGame(@"HarborDistrict");InstallDrivenConflictTrace();
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*spec=[NSURL fileURLWithPath:@(argv[2])],*out=[NSURL fileURLWithPath:@(argv[3]) isDirectory:YES];
    NSArray *rows=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:spec] options:0 error:nil];HCheck(rows.count);
    NSFileManager*fm=NSFileManager.defaultManager;HCheck([fm createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    NSUInteger failed=0,picked=0,restored=0;
    for(NSDictionary*q in rows)@autoreleasepool{
        NSString *identifier=[NSString stringWithFormat:@"sitepark-%@",q[@"address"]];
        SCNScene*scene=SCNScene.scene;SCNNode*camera=SCNNode.node;[scene.rootNode addChildNode:camera];
        WorldScene*gallery=[[WorldScene alloc]initWithParent:scene.rootNode];
        __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:camera parent:scene.rootNode worldScene:gallery];
        HWorld*w=[session valueForKey:@"game"];HRenderer*v=[session valueForKey:@"renderer"];HCheck(w&&v&&w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled);
        NSArray *walk=q[@"walk"];simd_float2 ingress,target;
        HCheck(HPoint(walk[0],&ingress)&&HPoint(walk.lastObject,&target));if(!Free(w,ingress)){printf("UNAVAILABLE real ingress %s\n",identifier.UTF8String);failed++;continue;}
        // A test-only quest uses an existing real parking pose, not a
        // manufactured saved car. Completing the ordinary arrive rule over
        // a genuinely seated player exercises the public checkpoint writer
        // while all normal ambient traffic and original quests remain live.
        NSArray *pose=q[@"pose"];
        NSArray *quest=@[@{@"id":@"real-fitted-parking-boundary",@"title":@"Fitted parking proof",@"steps":@[
            @{@"kind":@"arrive",@"objective":@"Stop in acquired vehicle",@"zone":@[pose[0],pose[1]],@"radius":@1.2,@"requireVehicle":@YES,@"stop":@YES}
        ]}];
        NSError *questError=nil;NSData *questData=[NSJSONSerialization dataWithJSONObject:quest options:0 error:&questError];
        HCheck(questData&&!questError&&[w installQuestPack:questData error:&questError]&&!questError);
        NSData *fullPack=[NSJSONSerialization dataWithJSONObject:w.missions.definitions options:0 error:&questError];HCheck(fullPack&&!questError);
        [w.player enter:HActivityOnFoot vehicle:nil at:ingress];w.player.yaw=w.cameraYaw=HBearing(target-ingress);w.checkpointingEnabled=YES;
        if(!Walk(w,walk)){printf("FAILED ACTUAL WALK %s %.2f %.2f intended %.2f %.2f\n",identifier.UTF8String,w.player.position.x,w.player.position.y,target.x,target.y);failed++;continue;}
        HCar *car=nil;for(HCar*c in w.cars)if([c.identifier isEqual:identifier])car=c;
        if(!car){printf("EXPECTED PARKED SITE ABSENT after normal walk %s\n",identifier.UTF8String);failed++;continue;}
        HCheck(!car.flow&&!car.civilianDriver&&car.speed==0&&[car.model.identifier isEqual:q[@"model"]]);
        simd_float2 original=car.position;uint32_t damage=car.damage;BOOL home=[q[@"kind"] isEqual:@"home"];
        SCNRenderer*r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];r.scene=scene;r.pointOfView=camera;
        w.cameraYaw=HBearing(car.position-w.player.position);
        ParkingSnapshot(r,v,w,out,[identifier stringByAppendingString:@"-01-approach.jpg"]);
        Step(w,(HarborInput){.interact=true});
        for(int t=0;t<60*22&&(![w.occupiedCar isEqual:identifier]||[w valueForKey:@"carTransition"]);t++){
            Step(w,(HarborInput){0});
            if(t==55)ParkingSnapshot(r,v,w,out,[identifier stringByAppendingString:@"-02-real-door.jpg"]);
        }
        if(![w.occupiedCar isEqual:identifier]||w.currentCar!=car||[w valueForKey:@"carTransition"]){printf("FAILED REAL ENTRY %s toast %s\n",identifier.UTF8String,w.toast.UTF8String);failed++;continue;}
        picked++;
        NSMutableDictionary *gens=[NSMutableDictionary dictionary];
        HCheck([w checkpointCarID:car.identifier model:car.model style:car.style generations:gens]);
        BOOL boundary=NO;NSDictionary *record=nil;
        for(int tick=0;tick<120&&!record;++tick){
            record=[w takeCompletedCheckpoint:&boundary];if(record)break;
            Step(w,(HarborInput){0});
        }
        if(!record||!boundary||![record[@"current"] isEqual:identifier]){printf("FAILED ACTUAL QUEST BOUNDARY %s\n",identifier.UTF8String);failed++;continue;}
        HCheck([record[@"cars"] count]&&w.missions.missionIndex==1);
        NSError *coldError=nil;
        HWorld *cold=[[HWorld alloc]initWithDirectory:map content:fullPack deferTraffic:YES error:&coldError];
        HCheck(cold&&!coldError&&[cold restoreCompletedCheckpoint:record error:&coldError]&&!coldError);
        HCheck(cold.currentCar&&[cold.occupiedCar isEqual:identifier]&&[cold.currentCar.model.identifier isEqual:car.model.identifier]&&cold.currentCar.style==car.style&&simd_distance(cold.currentCar.position,car.position)<.02f);
        HCheck([cold startTraffic:&coldError]&&!coldError);[cold startScheduledPassengers];
        NSArray *allIDs=[cold.cars valueForKey:@"identifier"];HCheck([NSSet setWithArray:allIDs].count==allIDs.count);
        restored++;w.checkpointingEnabled=NO; // no user save is written by this standalone witness
        if(home){
            simd_float2 mouth;HCheck(HPoint(q[@"access"][2],&mouth));
            float length=0;if(!Drive(w,car,original,mouth,NO,&length)){printf("FAILED PRIVATE OUT %s at %.3f %.3f\n",identifier.UTF8String,car.position.x,car.position.y);failed++;continue;}
            ParkingSnapshot(r,v,w,out,[identifier stringByAppendingString:@"-03-real-out.jpg"]);
            if(!Drive(w,car,original,mouth,YES,&length)){printf("FAILED PRIVATE RETURN %s at %.3f %.3f\n",identifier.UTF8String,car.position.x,car.position.y);failed++;continue;}
        }
        for(int t=0;t<60;++t)Step(w,(HarborInput){0});
        HCheck(fabsf(car.speed)<.35f&&car.damage==damage);
        Step(w,(HarborInput){.interact=true});
        for(int t=0;t<60*18&&(w.occupiedCar||[w valueForKey:@"carTransition"]);t++)Step(w,(HarborInput){0});
        if(w.player.activity!=HActivityOnFoot||w.occupiedCar||[w valueForKey:@"carTransition"]){printf("FAILED REAL EXIT %s toast %s\n",identifier.UTF8String,w.toast.UTF8String);failed++;continue;}
        HCheck(car.damage==damage);ParkingSnapshot(r,v,w,out,[identifier stringByAppendingString:@"-04-real-exit.jpg"]);
        printf("PASS REAL VEHICLE %s district %s model %s home%d original %.3f,%.3f actual final %.3f,%.3f real door in/out damage%u\n",identifier.UTF8String,[q[@"district"] UTF8String],car.model.identifier.UTF8String,home,original.x,original.y,car.position.x,car.position.y,damage);
    }
    printf("ACTUAL FITTED CARS %lu attempted, %lu entered, %lu physical cold boundaries restored, %lu failures\n",(unsigned long)rows.count,(unsigned long)picked,(unsigned long)restored,(unsigned long)failed);
    return failed?1:0;
}}