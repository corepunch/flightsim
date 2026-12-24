// QA-only native observations: never add/assign/move vehicles or occupants.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
static void Capture(SCNRenderer *r,HRenderer *v,HWorld*w,NSURL*where,NSString *name){
    CGSize size={1280,720};
    for(int k=0;k<8;k++){[v updateWorld:w dt:1.f/60 viewport:size];[SCNTransaction flush];}
    NSImage *img=[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *rep=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
    NSData *jpg=[rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.82}];
    HCheck([jpg writeToURL:[where URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"jpg"]] atomically:YES]);
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc>=3);FSSetGame(@"HarborDistrict");
    const CGSize size={1280,720};NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSDictionary *audit=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"parking-audit.json"]] options:0 error:nil];HCheck(audit);
    [[NSFileManager defaultManager] createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil];
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *gallery=[[WorldScene alloc]initWithParent:scene.rootNode];__attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:gallery];
    HWorld *w=[session valueForKey:@"game"];HRenderer *v=[session valueForKey:@"renderer"];HCheck(w&&v&&w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];r.scene=scene;r.pointOfView=cam;HCheck(r.device);
    NSUInteger seen=0;
    for(NSDictionary *site in audit[@"views"])@autoreleasepool{
        simd_float2 stance=0,target=0;HCheck(HPoint(site[@"target"],&target));float bearing=0;BOOL found=NO;
        for(NSArray *opt in site[@"options"]){
            HCheck(HPoint(opt[0],&stance));NSNumber *y=[w.city groundSurfaceAt:stance];
            if(!y||[w.city blocks:stance radius:.42f altitude:y.floatValue travelHeight:nil])continue;
            BOOL occupied=NO;for(HCar*c in w.cars)if([c bodyDistanceTo:stance]<.65f){occupied=YES;break;}if(occupied)continue;
            bearing=[opt[1] floatValue];found=YES;break;
        }
        if(!found){printf("UNVIEWED %s %s no safe street eye\n",[site[@"label"] UTF8String],[site[@"district"] UTF8String]);continue;}
        // Test harness chooses a new survey eye between views, outside the
        // close streaming radius. Once set, actual simulation runs unmodified.
        [w.player enter:HActivityOnFoot vehicle:nil at:stance];w.cameraYaw=bearing;w.cameraPitch=0;
        for(int tick=0;tick<600;tick++) @autoreleasepool {[w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);}
        NSUInteger parked=0,drivers=0,stopped=0,active=0,reserved=0,expected=0,total=[site[@"slots"] count],actual=0,unloaded=0;float nativeNearest=INFINITY;
        for (HCar *c in w.cars) if(simd_distance(c.position,target)<40){
            active++;if(c.civilianDriver)drivers++;if(!c.flow&&fabsf(c.speed)<.04)parked++;if(fabsf(c.speed)<.04)stopped++;
            nativeNearest=fminf(nativeNearest,[c bodyDistanceTo:target]);
        }
        for(NSDictionary *slot in site[@"slots"]){
            NSArray *pose=slot[@"pose"];simd_float2 a={[pose[0] floatValue],[pose[1] floatValue]};BOOL has=slot[@"index"]!=NSNull.null;
            NSDictionary *added=slot[@"fitted"];if(added){NSArray *away=added[@"away"];float hour=[w.city hourAtSimulationTime:w.elapsed];
                float lo=away.count?[away[0] floatValue]:0,hi=away.count?[away[1] floatValue]:0;
                has=away.count?(lo<hi?(hour<lo||hour>=hi):(hour>=hi&&hour<lo)):YES;}
            if(has)expected++;if([slot[@"destination"] boolValue])reserved++;
            BOOL present=NO;for(HCar *c in w.cars)if(simd_distance(a,c.position)<.70f&&fabsf(c.speed)<.2f){present=YES;break;}
            if(present)actual++;else if(has)unloaded++;
        }
        NSUInteger nearbyPeople=0,movers=0;for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(p.position,target)<40){nearbyPeople++;if(p.speed>.2f)movers++;}
        printf("NATIVE PARKING %s district=%s selected/capacity=%lu/%lu present=%lu reservedJourney=%lu missingSelected=%lu nearbyCars=%lu parkedCars=%lu stopped=%lu drivers=%lu walkers=%lu moving=%lu nearestToTarget=%.2f\n",[site[@"label"] UTF8String],[site[@"district"] UTF8String],expected,total,actual,reserved,unloaded,active,parked,stopped,drivers,nearbyPeople,movers,nativeNearest);fflush(stdout);
        Capture(r,v,w,out,site[@"label"]);seen++;
    }
    HCheck(seen>=8);return 0;
}}