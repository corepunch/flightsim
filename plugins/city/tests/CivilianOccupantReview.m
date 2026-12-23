#import "Review.h"

static NSArray<SCNNode *> *Seats(HRenderer *view) {
    return [view.scene.rootNode childNodesPassingTest:^BOOL(SCNNode *node,BOOL *stop) {
        return [node.name hasPrefix:@"Harbor:civilian-occupant:"];
    }];
}

static void Capture(HWorld *world,HRenderer *view,SCNRenderer *renderer,WorldScene *scene,HCar *car,
                    NSURL *output,NSString *name) {
    simd_float2 f=HForward(car.yaw),r={f.y,-f.x};
    float ground=[world.city surface:car.position from:nil];
    simd_float3 target=LCAtHeight(car.position+f*.15f,ground+1.05f);
    SCNNode *observer=[SCNNode node];
    observer.simdPosition=LCAtHeight(car.position+f*4.4f+r*2.7f,ground+1.85f);
    [observer simdLookAt:target up:LC3(0,1,0) localFront:LC3(0,0,-1)];
    simd_float4x4 pose=observer.simdTransform;
    const CGSize size={1280,720};
    for(int i=0;i<200;++i) {
        [view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];
        if([scene.renderer isKindOfClass:LCCityScenery.class] && ((LCCityScenery *)scene.renderer).buildingsReady)break;
        [NSThread sleepForTimeInterval:.01];
    }
    NSArray *seats=Seats(view);
    ReviewRequire(seats.count>0 && seats.count<=24,@"Invalid occupant LOD cap");
    for(HVehicleOccupant *p in @[car.civilianDriver,car.civilianPassenger?:car.civilianDriver]) {
        NSArray *nodes=ReviewNodes(view.scene.rootNode,[@"Harbor:civilian-occupant:" stringByAppendingString:p.identifier]);
        ReviewRequire(nodes.count==1 && ((SCNNode *)nodes.firstObject).childNodes.count>0,@"Missing original occupant rig");
    }
    double start=CACurrentMediaTime();
    for(int i=0;i<30;++i)[view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];
    printf("%s %s: %lu mounts, total presentation %.2f ms/frame; %s/%s\n",name.UTF8String,car.identifier.UTF8String,
      (unsigned long)seats.count,(CACurrentMediaTime()-start)*1000/30,
      car.civilianDriver.appearance.UTF8String,car.civilianPassenger.appearance.UTF8String?: "-");
    fflush(stdout);
    NSImage *image=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    ReviewSavePNG([[NSBitmapImageRep alloc]initWithData:image.TIFFRepresentation],[output URLByAppendingPathComponent:name]);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==3,@"Expected MAP_DIRECTORY OUTPUT");
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        NSURL *output=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        HCar *pair=nil,*compact=nil;
        float near=INFINITY,small=INFINITY;
        for(HCar *car in world.cars) {
            if(!car.civilianDriver)continue;
            simd_float2 f=HForward(car.yaw),r={f.y,-f.x};
            simd_float2 camera=car.position+f*4.4f+r*2.7f;
            float y=[world.city surface:camera from:nil];
            if([world.city blocks:camera radius:.4f altitude:-INFINITY travelHeight:@(y)])continue;
            float d=simd_distance(car.position,world.player.position);
            if(car.civilianPassenger && d<near){pair=car;near=d;}
            if(car.model.height<=1.55f&&d<small){compact=car;small=d;}
        }
        ReviewRequire(pair && compact,@"No actual occupied traffic within the survey");
        WorldScene *scene; HRenderer *view=ReviewRenderer(world,&scene);
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        ReviewRequire(renderer.device!=nil,@"Metal missing");
        renderer.scene=view.scene; renderer.pointOfView=view.camera;renderer.playing=YES;
        world.photoMode=YES;
        Capture(world,view,renderer,scene,pair,output,@"01-two-civilians.png");
        Capture(world,view,renderer,scene,compact,output,@"02-low-roof.png");
    }
}
