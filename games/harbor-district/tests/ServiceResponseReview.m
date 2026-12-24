#import "Checks.h"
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
static BOOL Ordinary(HPerson *person) {
    return person.activity==HActivityOnFoot&&(person.agenda||person.patrol);
}
static HPerson *NearPerson(HWorld *world, NSMutableSet *attempted) {
    HPerson *candidate=nil;float distance=16;
    for(HPerson *p in world.npcs) {
        if(!Ordinary(p)||[attempted containsObject:p.identifier])continue;
        float d=simd_distance(world.player.position,p.position);
        if(d>1.3f&&d<distance){
            NSNumber *floor=[world.city groundSurfaceAt:p.position];
            if(floor&&fabsf(floor.floatValue-world.playerBase)<1.5f){
                BOOL clear=YES;
                int steps=MAX(1,(int)ceilf(d*3));
                for(int i=1;i<=steps;i++)if(![world clear:world.player.position+(p.position-world.player.position)*((float)i/steps) radius:.38f]){clear=NO;break;}
                if(clear){distance=d;candidate=p;}
            }
        }
    }
    return candidate;
}
static void Run(HWorld *world) {
    Print(@"BEFORE",world.serviceResponseReview);
    NSMutableSet *attempted=[NSMutableSet set];
    HPerson *target=nil;NSUInteger age=0;
    NSUInteger lastReports=0, lastContacts=0;
    for(NSUInteger tick=0;tick<30*90;tick++) @autoreleasepool {
        NSDictionary *before=world.serviceResponseReview;
        // Allow the ordinary assigned vehicle to continue without a player
        // command after a matched event. Merely choosing one is not passing.
        HarborInput input={0};
        if(![before[@"assignment"] length]&&![before[@"passed"] unsignedIntegerValue]){
            if(!target||age>120||!Ordinary(target)||![world.npcs containsObject:target]||target.bumpedByPlayerInContact){
                if(target)[attempted addObject:target.identifier];
                target=NearPerson(world,attempted);age=0;
            }
            if(target){
                simd_float2 dir=target.position-world.player.position;
                if(simd_length(dir)>.05f){
                    simd_float2 f=HForward(world.cameraYaw),r={-f.y,f.x};dir=simd_normalize(dir);
                    input.move=(simd_float2){simd_dot(dir,r),simd_dot(dir,f)};
                }
                ++age;
            }
        }
        [world tick:input dt:1.f/30 aspect:16.f/9];
        NSDictionary *after=world.serviceResponseReview;
        NSUInteger reports=[after[@"reports"] unsignedIntegerValue],contacts=[after[@"contacts"] unsignedIntegerValue];
        if(reports!=lastReports||contacts!=lastContacts){
            Print(@"REAL-TICK CONTACT",after);
            lastReports=reports;lastContacts=contacts;
        }
        if([after[@"passed"] unsignedIntegerValue])break;
    }
    Print(@"AFTER",world.serviceResponseReview);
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
    }Print(@"ROUTINE not proved",w.serviceResponseReview);return 2;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HWorld *stock=World(NO),*pilot=World(YES);
        CompareStartup(stock,pilot);
        PrintStartupRoster(pilot);
        if(argc==3&&!strcmp(argv[1],"round"))return Round(pilot,[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]);
        if(argc>1&&strcmp(argv[1],"roster")==0)return 0; // diagnostic only, never a matched-event claim
        // Actual city-area fixture from the cooked network audit. Derive
        // point from immutable route rather than bake a witness/car pose.
        if(argc>1&&strcmp(argv[1],"park409")==0){
            NSArray *walk=[pilot.city walkPoints:287];
            HCheck(walk.count>13);
            simd_float2 start=HVec(walk[12]),next=HVec(walk[13]);
            HCheck(simd_distance(start,(simd_float2){-145.184f,112.f})<.1f);
            HCheck([pilot.city groundSurfaceAt:start]&&[pilot clear:start radius:.38f]);
            pilot.player.position=start;
            pilot.player.yaw=pilot.cameraYaw=HBearing(next-start);
            printf("REVIEW PLAYER start=actual walk287 point12 (%.3f,%.3f), no NPC/vehicle mutations\n",start.x,start.y);
        }
        Run(pilot);
        NSDictionary *row=pilot.serviceResponseReview;
        if(![row[@"passed"] unsignedIntegerValue]){
            printf("DEFERRED/UNVERIFIED: no physical matched passage in this bounded actual-world run; not a positive pilot proof.\n");
            return 2;
        }
        HCheck([row[@"reports"] unsignedIntegerValue]>0);
        printf("PASS physical matched passage of actual witnessed game contact, normal traffic update.\n");
        return 0;
    }
}
