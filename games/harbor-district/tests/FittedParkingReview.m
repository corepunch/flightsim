// Actual stock player and original parked-car interactions. The initial
// observer is a legal public ingress; no vehicle or actor is created by
// this witness and all subsequent movement uses game input and fixed ticks.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
@interface HWorld (FittedParkingSaveReview)
- (nullable NSDictionary *)makeCompletedCheckpoint;
- (BOOL)checkpointCarID:(NSString *)identifier model:(HCarModel *)model style:(NSUInteger)style generations:(NSMutableDictionary *)generations;
@end
static BOOL Free(HWorld*w,simd_float2 p){
    NSNumber *g=[w.city groundSurfaceAt:p];if(!g||[w.city blocks:p radius:.38f altitude:-INFINITY travelHeight:g])return NO;
    for(HCar*c in w.cars)if([c bodyDistanceTo:p]<.40f)return NO;
    return YES;
}
static void Step(HWorld*w,HarborInput input){[w tick:input dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);}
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
static BOOL Threat(HWorld*w,HCar*c,simd_float2 direction,float remaining,float cruise) {
    simd_float2 half=c.model.halfSize+(simd_float2){.18f,.18f};
    float level=[w.city surface:c.position from:c.travelHeight];
    for(HCar *other in w.cars)if(other!=c&&simd_distance(c.position,other.position)<30&&fabsf([w.city surface:other.position from:other.travelHeight]-level)<2.25f){
        simd_float2 velocity=HForward(other.yaw)*other.speed;
        for(int sample=0;sample<=12;++sample){
            float t=sample*.20f;
            float moving=fminf(cruise*t,fabsf(c.speed)*t+.65f*t*t);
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
            float moving=fminf(cruise*t,fabsf(c.speed)*t+.65f*t*t);
            simd_float2 next=c.position+direction*fminf(fmaxf(0,remaining),moving);
            simd_float2 d=p.position+velocity*t-next;
            float ahead=simd_dot(d,direction);
            if(ahead>-.2f&&ahead<c.model.halfSize.y+.75f&&fabsf(d.x*direction.y-d.y*direction.x)<c.model.halfSize.x+.63f)return YES;
        }
    }
    return NO;
}
// The actual cabin crosses a real live lane for several seconds, not
// one predicted pose. Look along each actual active vehicle's remaining
// authored path, conservatively at its current/route speed. Wait on the
// certified private staging centre until the complete out/return roadway
// window is free. No NPC route, speed, light or position is changed.
static BOOL GapForManeuver(HWorld*w,HCar*c,simd_float2 roadStart,simd_float2 mouth,float seconds,NSString **blocker){
    simd_float2 u=simd_normalize(mouth-roadStart),center=(roadStart+mouth)*.5f;
    float yaw=HBearing(u),span=simd_distance(roadStart,mouth);
    simd_float2 envelope=c.model.halfSize+(simd_float2){.20f,.20f+span*.5f};
    float level=[w.city surface:c.position from:c.travelHeight];
    for(HCar *o in w.cars)if(o!=c&&fabsf([w.city surface:o.position from:o.travelHeight]-level)<2.25f){
        HPatrol *route=o.patrol;
        float speed=fmaxf(fabsf(o.speed),route?route.speed:0);
        float budget=speed*seconds+o.model.halfSize.y+.5f;
        if(simd_distance(o.position,center)>budget+simd_length(envelope)+simd_length(o.model.halfSize)+1)continue;
        if(HFootprintsOverlap(center,yaw,envelope,o.position,o.yaw,o.model.halfSize,.22f)){
            if(blocker)*blocker=o.identifier;return NO;
        }
        simd_float2 at=o.position;
        if(!route||route.next<1||route.next>=(NSInteger)route.route.count){
            if(fabsf(o.speed)<.10f)continue;
            simd_float2 dir=HForward(o.yaw)*(o.speed<0?-1:1);
            for(float travel=.35f;travel<=budget;travel+=.35f)
                if(HFootprintsOverlap(center,yaw,envelope,at+dir*travel,o.yaw,o.model.halfSize,.22f)){if(blocker)*blocker=o.identifier;return NO;}
            continue;
        }
        NSInteger next=route.next;
        for(int leg=0;leg<512&&budget>.001f;++leg){
            if(next>=(NSInteger)route.route.count){
                if(!route.circuit)break;next=1;
            }
            simd_float2 end=HVec(route.route[next]),d=end-at;float length=simd_length(d);
            if(length<.015f){at=end;next++;continue;}
            float travel=fminf(length,budget);simd_float2 direction=d/length;float directionYaw=HBearing(direction);
            int steps=MAX(1,(int)ceilf(travel/.35f));
            for(int j=1;j<=steps;++j){
                simd_float2 probe=at+direction*(travel*j/steps);
                if(HFootprintsOverlap(center,yaw,envelope,probe,directionYaw,o.model.halfSize,.22f)){
                    if(blocker)*blocker=o.identifier;return NO;
                }
            }
            if(travel<length)break;budget-=length;at=end;next++;
        }
    }
    return YES;
}
static BOOL WaitRealGap(HWorld*w,HCar*c,simd_float2 stage,simd_float2 roadStart,simd_float2 mouth,float cruise){
    // A real driver cannot reserve an empty arterial for an entire
    // out-and-back manoeuvre while still waiting on private land. Prefer
    // that complete clear interval when available. Otherwise require a
    // real safe OUTBOUND interval, including the private approach,
    // acceleration and the braked end pose. The return begins at once;
    // its actual motion hazard checks stay in force each native tick.
    float expected=(simd_distance(stage,roadStart)+2*simd_distance(roadStart,mouth))/(cruise*.80f)+3.0f;
    float departure=simd_distance(stage,mouth)/(cruise*.80f)+2.f;
    NSString *last=nil;
    for(int tick=0;tick<60*75;++tick){
        if(tick%12==0){
            NSString *blocker=nil;
            BOOL whole=GapForManeuver(w,c,roadStart,mouth,expected,&blocker);
            if(whole||GapForManeuver(w,c,roadStart,mouth,departure,NULL)){
                printf("ACTUAL SAFE ROAD GAP %s %s t%.3f waiting%.2fs window%.2fs previous%s\n",c.identifier.UTF8String,whole?"complete":"outbound",w.elapsed,tick/60.f,whole?expected:departure,last?last.UTF8String:"-");return YES;
            }
            last=blocker;
            if(tick%600==0)printf("ACTUAL GAP WAIT %s t%.3f %s outbound%.2fs complete%.2fs\n",c.identifier.UTF8String,w.elapsed,last?last.UTF8String:"-",departure,expected);
        }
        Step(w,(HarborInput){0});
        if(fabsf(c.speed)>.15f||simd_distance(c.position,stage)>.55f)return NO;
    }
    printf("NO ACTUAL SAFE OUTBOUND GAP %s last %s\n",c.identifier.UTF8String,last?last.UTF8String:"-");return NO;
}
typedef struct {simd_float2 edge,outward;float total,stationary,maxStationary;} HRoadTrip;
static void RoadTripSample(HRoadTrip *trip,HCar *car){
    if(!trip)return;simd_float2 nose=HForward(car.yaw),right={-nose.y,nose.x},half=car.model.halfSize;
    // Actual oriented body over the surveyed driveway-to-road boundary,
    // not the intended centerline progress.
    float support=fabsf(simd_dot(nose,trip->outward))*half.y+fabsf(simd_dot(right,trip->outward))*half.x;
    BOOL onRoad=simd_dot(car.position-trip->edge,trip->outward)+support>0;
    if(onRoad){
        trip->total+=1.f/60;
        if(fabsf(car.speed)<.10f){trip->stationary+=1.f/60;trip->maxStationary=fmaxf(trip->maxStationary,trip->stationary);}
        else trip->stationary=0;
    }else trip->stationary=0;
}
static void DriveFailure(HWorld*w,HCar*c,float remaining,float side,uint32_t damage,const char *reason){
    printf("ACTUAL DRIVE BLOCK %s %s t%.3f x%.3f z%.3f gap%.3f lateral%.3f speed%.3f yaw%.3f steer%.3f damage%u/%u\n",
           c.identifier.UTF8String,reason,w.elapsed,c.position.x,c.position.y,remaining,side,c.speed,c.yaw,c.steering,c.damage,damage);
    for(HCar *o in w.cars)if(o!=c&&simd_distance(c.position,o.position)<8.0f)
        printf(" ACTUAL NEAR CAR %s model%s x%.3f z%.3f yaw%.3f speed%.3f flow%ld separation%.3f overlap%d\n",o.identifier.UTF8String,o.model.identifier.UTF8String,o.position.x,o.position.y,o.yaw,o.speed,(long)o.flow.integerValue,[o bodyDistanceTo:c.position],[c overlaps:o margin:0]);
    for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(c.position,p.position)<6)
        printf(" ACTUAL NEAR WALKER %s x%.3f z%.3f yaw%.3f speed%.3f distance%.3f\n",p.identifier.UTF8String,p.position.x,p.position.y,p.yaw,p.speed,[c bodyDistanceTo:p.position]);
}
static BOOL Drive(HWorld*w,HCar*c,simd_float2 start,simd_float2 mouth,BOOL reverse,float cruise,float *travel,HRoadTrip *roadTrip){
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

        float speed=dir*c.speed,desired=fminf(cruise,sqrtf(fmaxf(0,remaining-.12f)*2*.9f));
        BOOL blocked=Threat(w,c,u*dir,remaining,cruise);if(blocked)desired=0;
        float yaw=HBearing(simd_normalize(u-dir*side*.75f*v));float angle=HShortAngle(yaw-c.yaw);
        HarborInput input={.move={HClamp(dir*angle/.50f,-.45f,.45f),0}};
        if(blocked&&speed>.11f){if(reverse)input.gas=.36f;else input.brake=.36f;}
        else if(speed<desired-.10f&&remaining>.18f&&!blocked){if(reverse)input.brake=cruise>1.5f?.20f:.15f;else input.gas=cruise>1.5f?.19f:.13f;}
        else if(speed>desired+.16f&&speed>.36f){if(reverse)input.gas=.22f;else input.brake=.22f;}
        simd_float2 before=c.position;Step(w,input);RoadTripSample(roadTrip,c);float d=simd_distance(before,c.position);HCheck(d<.14f);*travel+=d;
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
    HCheck(argc>=4);FSSetGame(@"HarborDistrict");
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
            simd_float2 mouth,edge,stage;HCheck(HPoint(q[@"roadEdge"],&edge)&&HPoint(q[@"access"][2],&mouth)&&HPoint(q[@"staging"],&stage));
            simd_float2 u=simd_normalize(mouth-original),roadStart=edge-u*(car.model.halfSize.y+.20f);
            float length=0;BOOL privatePart=simd_distance(stage,original)>.45f;HRoadTrip roadTrip={.edge=edge,.outward=u};
            if(!privatePart)stage=original;
            if(privatePart&&!Drive(w,car,original,stage,NO,1.38f,&length,NULL)){printf("FAILED PRIVATE STAGE %s\n",identifier.UTF8String);failed++;continue;}
            HCheck(fabsf(car.speed)<.10f);
            if(!WaitRealGap(w,car,stage,roadStart,mouth,2.0f)){printf("FAILED REAL ROAD GAP %s\n",identifier.UTF8String);failed++;continue;}
            if(!Drive(w,car,stage,mouth,NO,2.0f,&length,&roadTrip)){printf("FAILED PRIVATE OUT %s at %.3f %.3f\n",identifier.UTF8String,car.position.x,car.position.y);failed++;continue;}
            ParkingSnapshot(r,v,w,out,[identifier stringByAppendingString:@"-03-real-out.jpg"]);
            if(!Drive(w,car,stage,mouth,YES,2.0f,&length,&roadTrip)){printf("FAILED PRIVATE ROAD RETURN %s at %.3f %.3f\n",identifier.UTF8String,car.position.x,car.position.y);failed++;continue;}
            if(privatePart&&!Drive(w,car,original,stage,YES,1.38f,&length,NULL)){printf("FAILED PRIVATE RETURN %s at %.3f %.3f\n",identifier.UTF8String,car.position.x,car.position.y);failed++;continue;}
            printf("ACTUAL ROAD OCCUPATION %s seconds%.3f longest real stopped%.3f damage%u\n",identifier.UTF8String,roadTrip.total,roadTrip.maxStationary,car.damage);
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