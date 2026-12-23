#import "Review.h"

static HarborCameraFrame Frame(HWorld *world, float yaw) {
    simd_float2 p=world.player.position, f=HForward(yaw);
    return HarborFollowCameraFrame(world.followCamera,LCAtHeight(p,world.playerBase),
                                   LCAtHeight(f,0),world.cameraPitch);
}

static void Save(SCNRenderer *renderer, HWorld *world, NSURL *output, NSString *name) {
    NSImage *image=[renderer snapshotAtTime:world.elapsed withSize:CGSizeMake(1280,720)
                           antialiasingMode:SCNAntialiasingModeMultisampling4X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    ReviewSavePNG(bitmap,[output URLByAppendingPathComponent:name]);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==3,@"Expected MAP_DIRECTORY OUTPUT");
        NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*output=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        HWorld *world=ReviewWorld(map);
        LCCityMap *city=(LCCityMap *)world.city;
        WorldScene *scene;
        HRenderer *view=ReviewRenderer(world,&scene);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        ReviewRequire(view && device,@"Missing renderer");
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene=view.scene; renderer.pointOfView=view.camera;
        simd_float2 best={0}, direction={0};
        float score=INFINITY;
        for (LCCitySolid *solid in city.buildings) {
            if (solid.top-solid.bottom<5 || simd_distance((solid.high+solid.low)*.5f,world.player.position)>150) continue;
            for (int i=0;i<4;i++) {
                simd_float2 outward=(simd_float2){i==0?1:i==1?-1:0,i==2?1:i==3?-1:0};
                simd_float2 p=(solid.low+solid.high)*.5f+outward*(simd_dot(simd_abs(outward),(solid.high-solid.low)*.5f)+1.85f);
                float y=[city bed:p];
                if (y<0 || ![city contains:p margin:.4f] || [city blocks:p radius:.4f altitude:-INFINITY travelHeight:@(y)]) continue;
                HarborCameraFrame tight=HarborFollowCameraFrame(HarborFollowCameraMake(),LCAtHeight(p,y),LCAtHeight(outward,0),0);
                HarborCameraFrame open=HarborFollowCameraFrame(HarborFollowCameraMake(),LCAtHeight(p,y),LCAtHeight(-outward,0),0);
                float a=[city cameraScale:tight.focus boom:tight.boom],b=[city cameraScale:open.focus boom:open.boom];
                if (a>.55f || b<.99f) continue;
                float d=simd_distance(world.player.position,p);
                if (d>=score) continue;
                best=p;direction=outward;score=d;
            }
        }
        ReviewRequire(isfinite(score),@"No actual storefront wall with a clear reverse camera");
        world.player.position=best; world.player.yaw=world.cameraYaw=HBearing(direction);
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        [view updateWorld:world dt:1.f/60 viewport:CGSizeMake(1280,720)];
        for(int i=0;i<300;++i) {
            [view updateWorld:world dt:1.f/60 viewport:CGSizeMake(1280,720)];
            if ([scene.renderer isKindOfClass:LCCityScenery.class] && ((LCCityScenery *)scene.renderer).buildingsReady) break;
            [NSThread sleepForTimeInterval:.02];
        }
        HarborCameraFrame tight=Frame(world,world.cameraYaw);
        float start=simd_distance(view.camera.simdPosition.xz,tight.focus.xz);
        Save(renderer,world,output,@"01-near-wall.png");
        [world tick:(HarborInput){.lookDelta={(float)M_PI,0}} dt:1.f/60 aspect:16.f/9];
        HarborCameraFrame free=Frame(world,world.cameraYaw);
        float full=simd_distance([view followEye:free world:world].xz,free.focus.xz);
        ReviewRequire(full-start>2,@"No meaningful camera contraction");
        float previous=start;
        for(int i=1;i<=40;++i) {
            [view updateWorld:world dt:1.f/60 viewport:CGSizeMake(1280,720)];
            float distance=simd_distance(view.camera.simdPosition.xz,free.focus.xz);
            ReviewRequire(distance>=previous-.001f && distance<=full+.001f,@"Camera crossed safe limit or moved backwards");
            if (i==1) {
                ReviewRequire(distance<start+(full-start)*.2f,@"Camera snapped open in one frame");
                Save(renderer,world,output,@"02-release-first-frame.png");
            }
            if (i==6) Save(renderer,world,output,@"03-release-sixth-frame.png");
            if (i==40) {
                ReviewRequire(distance>full-.08f,@"Camera did not recover");
                Save(renderer,world,output,@"04-release-settled.png");
            }
            previous=distance;
        }
        printf("PASS: actual wall (%.1f,%.1f) contracted %.2fm, smoothly recovered to %.2fm of %.2fm.\n",best.x,best.y,start,previous,full);
    }
}
