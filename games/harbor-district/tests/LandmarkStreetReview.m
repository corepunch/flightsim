#import "Checks.h"
#import "Shared.h"
#import <Metal/Metal.h>

// Actual normal Harbor host and renderer, camera placed at a legal street eye.
// A matched baseline/candidate uses the exact same eye, target and lens.
typedef struct { const char *name; simd_float2 eye; simd_float3 target; float field; } LandmarkShot;
static const LandmarkShot views[]={
    {"01-cathedral-from-park",{315,44},{356.5f,23,82},72},
    {"02-cathedral-square",{365,30},{356.5f,20,74},73},
    {"03-fortune-crown-avenue",{300,-318},{341,58,-201},62},
    {"04-fortune-crown-street",{341,-260},{341,55,-201},78},
    {"05-hotel-street",{-55,128},{-54,18,91},70},
    {"06-hotel-corner",{-115,135},{-54,20,91},62}
};
static void Shot(HWorld *w,HRenderer *view,SCNRenderer *r,NSURL *out,LandmarkShot shot,BOOL place) {
    @autoreleasepool {
        HCheck([w clear:shot.eye radius:.38f]);
        simd_float2 forward=simd_normalize(shot.target.xz-shot.eye),side={-forward.y,forward.x};
        if(place) {
            // A legal documentary camera is in front of the observer, never
            // inside a still-visible third-person head or through a wall.
            const simd_float2 offsets[]={-forward*2.5f,-forward*4.f,-forward*2.f+side*2.f,-forward*2.f-side*2.f};
            BOOL found=NO;
            for(NSUInteger i=0;i<sizeof(offsets)/sizeof(*offsets);i++) {
                simd_float2 position=shot.eye+offsets[i];
                if([w clear:position radius:.38f]) { [w.player enter:HActivityOnFoot vehicle:nil at:position];found=YES;break; }
            }
            HCheck(found);
        }
        HCheck(simd_distance(w.player.position,shot.eye)>1.5f && simd_distance(w.player.position,shot.eye)<4.2f);
        w.cameraYaw=HBearing(shot.target.xz-shot.eye);
        CGSize size=CGSizeMake(1280,768);
        [view updateWorld:w dt:.05f viewport:size];
        float ground=[w.city bed:shot.eye];
        HCheck(isfinite(ground));
        SCNNode *cam=r.pointOfView;cam.camera.fieldOfView=shot.field;
        cam.simdPosition=(simd_float3){shot.eye.x,ground+1.7f,shot.eye.y};
        [cam lookAt:SCNVector3Make(shot.target.x,shot.target.y,shot.target.z)];
        [SCNTransaction flush];
        NSImage *image=[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
        NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        HCheck(bitmap);NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSString *file=[NSString stringWithFormat:@"%s.png",shot.name];
        HCheck([png writeToURL:[out URLByAppendingPathComponent:file] atomically:YES]);
        printf("ACTUAL native eye %s %.3f %.3f %.3f target %.3f %.3f %.3f FOV %.1f observer %.3f %.3f\n",shot.name,
               cam.simdPosition.x,cam.simdPosition.y,cam.simdPosition.z,shot.target.x,shot.target.y,shot.target.z,shot.field,w.player.position.x,w.player.position.y);fflush(stdout);
    }
}
int main(int argc,char **argv) { @autoreleasepool {
    HCheck(argc==4);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    BOOL candidate=!strcmp(argv[3],"candidate");HCheck(candidate||!strcmp(argv[3],"baseline"));
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    NSError *error=nil;HWorld *w=[[HWorld alloc]initWithDirectory:map content:nil error:&error];HCheck(w&&!error);
    // Build actual host once per case. No extra scene/mesh or local fake models.
    HRenderer *view=HTestRenderer(w);id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];HCheck(r);r.scene=view.scene;r.pointOfView=view.camera;
    for(NSUInteger i=0;i<sizeof(views)/sizeof(*views);i++) Shot(w,view,r,out,views[i],YES);
    if(candidate) {
        // Real on-foot input along the existing path across new civic paving
        // to the closed cathedral doorstep. No teleport during this walk.
        simd_float2 start={356.5f,50},finish={356.5f,58.4f};
        HCheck([w clear:start radius:.38f]&&[w clear:finish radius:.38f]);
        [w.player enter:HActivityOnFoot vehicle:nil at:start];w.cameraYaw=HBearing(finish-start);
        float travelled=0,maximumLateral=0;simd_float2 previous=start;
        for(int tick=0;tick<480&&simd_distance(w.player.position,finish)>.13f;tick++) @autoreleasepool {
            simd_float2 delta=finish-w.player.position,forward=HForward(w.cameraYaw),right={-forward.y,forward.x};
            simd_float2 motion=simd_normalize(delta)*fminf(1,simd_length(delta)*3);
            [w tick:(HarborInput){.move={simd_dot(motion,right),simd_dot(motion,forward)}} dt:1.f/60 aspect:16.f/9];
            travelled+=simd_distance(previous,w.player.position);previous=w.player.position;
            maximumLateral=fmaxf(maximumLateral,fabsf(previous.x-start.x));
        }
        HCheck(simd_distance(w.player.position,finish)<.16f && travelled>8 && maximumLateral<.22f);
        // Closed architectural entrance remains an actual physical wall; no
        // invented inside-space teleport or advertised open hotel/cathedral.
        HCheck(![w clear:(simd_float2){356.5f,60.1f} radius:.38f]);
        printf("PASS actual civic walk %.3fm to closed cathedral doorstep, max lateral %.3fm\n",travelled,maximumLateral);
        LandmarkShot entrance={"07-civic-doorstep",w.player.position-(simd_float2){0,2.5f},{356.5f,6,59.2f},72};
        Shot(w,view,r,out,entrance,NO);
    }
    r.pointOfView=nil;r.scene=nil;[SCNTransaction flush];
    puts("PASS actual native landmark street review");return 0;
} }
