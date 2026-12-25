// The actual Driftline game/controller, native BSP collision and renderer.
// Setup enters one existing named interior at its authored spawn. Every
// subsequent centimetre of travel and all camera settling uses DInput.
#import "../cgame/Driftline.h"
#import "World.h"
#import <Cocoa/Cocoa.h>

#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); exit(1); } } while(0)
static const CGSize vp={1280,720};
@interface DWorld (HelixFixtureEntry)
- (void)enterInterior:(NSString *)name spawn:(NSString *)spawn;
- (NSDictionary *)nearTerminal:(NSString *)kind;
@end
@interface HelixWorld : DWorld @end
@implementation HelixWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end

typedef struct { __unsafe_unretained DWorld *w; __unsafe_unretained DRenderer *r; __unsafe_unretained SCNRenderer *shot; __unsafe_unretained SCNNode *cam; float time; } Replay;
static void tick(Replay *f,DInput input){
    [f->w step:1.f/60 input:input];f->time+=1.f/60;
    if(f->r)[f->r sync:1.f/60 viewport:vp];
}
static void go(Replay *f,simd_float3 dest) {
    for(int k=0;k<2000;k++){
        simd_float3 delta=dest-f->w.player.position;delta.y=0;
        if(simd_length(delta)<.07f) {
            tick(f,(DInput){0});
            float h=f->w.player.position.y;
            if(fabsf(dest.y-h)>.13f){fprintf(stderr,"wrong y at %.2f %.2f: actual %.3f expected %.3f\n",dest.x,dest.z,h,dest.y);exit(1);}
            return;
        }
        float yaw=atan2f(delta.x,delta.z),dy=atan2f(sinf(yaw-f->w.lookYaw),cosf(yaw-f->w.lookYaw));
        tick(f,(DInput){.move={0,.65},.lookDelta={dy,0}});
    }
    simd_float3 p=f->w.player.position;
    fprintf(stderr,"Blocked: wanted %.2f %.2f %.2f; actual %.3f %.3f %.3f\n",dest.x,dest.y,dest.z,p.x,p.y,p.z);exit(1);
}
static void look(Replay *f,float yaw,float pitch){
    float dy=atan2f(sinf(yaw-f->w.lookYaw),cosf(yaw-f->w.lookYaw));
    tick(f,(DInput){.lookDelta={dy,pitch-f->w.lookPitch}});
    for(int i=0;i<60;i++)tick(f,(DInput){0});
}
static void snap(Replay *f,NSString *filename,float yaw,float pitch){
    if(!f->shot)return;
    look(f,yaw,pitch);
    NSString *base=NSProcessInfo.processInfo.environment[@"HELIX_SHOTS"];
    CHECK(base.length);
    NSImage *img=[f->shot snapshotAtTime:f->time withSize:vp antialiasingMode:SCNAntialiasingModeMultisampling4X];
    CHECK(img && img.TIFFRepresentation.length);
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
    NSData *jpg=[bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.93}];
    CHECK([jpg writeToFile:[base stringByAppendingPathComponent:filename] atomically:YES]);
}

int main(void){@autoreleasepool {
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    DTrade *trade=[DTrade loadDefault:NULL];DWorld *w=[[HelixWorld alloc]initWithTrade:trade];CHECK(trade&&w);
    w.activity=DOnFoot;[w enterInterior:@"helix" spawn:@"start"];
    CHECK([w.interior isEqualToString:@"helix"]);CHECK(simd_distance(w.player.position,(simd_float3){0,.05,2})<.12f);
    Replay f={.w=w};SCNScene *scene=nil;SCNNode *root=nil,*cam=nil;WorldScene *sw=nil;DRenderer *r=nil;SCNRenderer *shot=nil;
    if(NSProcessInfo.processInfo.environment[@"HELIX_SHOTS"].length){
        scene=[SCNScene scene];root=[SCNNode node];cam=[SCNNode node];cam.camera=[SCNCamera camera];
        [scene.rootNode addChildNode:cam];[scene.rootNode addChildNode:root];
        sw=[[WorldScene alloc]initWithParent:root];r=[[DRenderer alloc]initWithWorld:w scene:scene camera:cam parent:root worldScene:sw device:nil];
        shot=[SCNRenderer rendererWithDevice:nil options:nil];shot.scene=scene;shot.pointOfView=cam;f.r=r;f.shot=shot;f.cam=cam;
    }
    for(int i=0;i<12;i++)tick(&f,(DInput){0});
    CHECK([w.zoneName isEqualToString:@"driftline.zone.dock"]);
    snap(&f,@"01-arrival.jpg",0,-.2);
    go(&f,(simd_float3){0,0,-6.0});CHECK([w nearTerminal:@"ship"]!=nil);
    go(&f,(simd_float3){0,0,2});go(&f,(simd_float3){0,0,11.3});
    go(&f,(simd_float3){0,0,14});CHECK([w.zoneName isEqualToString:@"driftline.zone.helix_exchange"]);snap(&f,@"02-exchange.jpg",0,.05);
    go(&f,(simd_float3){3.2,0,15.4});CHECK([w nearTerminal:@"contracts"]!=nil);
    go(&f,(simd_float3){0,0,17});go(&f,(simd_float3){-3.1,0,17});CHECK([w nearTerminal:@"security"]!=nil);
    go(&f,(simd_float3){0,0,18.1});CHECK([w nearTerminal:@"market"]!=nil);

    // Take the west pressure door and the gallery with safe bridge crossing.
    go(&f,(simd_float3){-4.6,0,18.1});go(&f,(simd_float3){-4.6,0,26.1});
    CHECK([w.zoneName isEqualToString:@"driftline.zone.research_gallery"]);
    snap(&f,@"03-containment-gallery.jpg",.38,.05);
    go(&f,(simd_float3){0,0,26.1});go(&f,(simd_float3){0,0,27.2});
    // A real held-forward input cannot fall through the physical rail into
    // the 3.2m-deep plant void. No invisible floor under the pit.
    look(&f,0,-.1);for(int i=0;i<120;i++)tick(&f,(DInput){.move={0,.65}});
    CHECK(w.player.position.z<28.0 && fabsf(w.player.position.y)<.13f);
    go(&f,(simd_float3){0,0,26.1});go(&f,(simd_float3){-8.05,0,26.1});
    go(&f,(simd_float3){-8.05,0,33.4});go(&f,(simd_float3){0,0,33.4});
    snap(&f,@"04-transverse-bridge.jpg",0,.18);
    go(&f,(simd_float3){8.05,0,33.4});go(&f,(simd_float3){8.05,0,40});
    go(&f,(simd_float3){0,1.0,40});CHECK([w.zoneName isEqualToString:@"driftline.zone.research_gallery"]);snap(&f,@"05-raised-observation.jpg",M_PI,.03);
    // The operator works at the actual console-side alcove rather than
    // occupying the only narrow transverse pedestrian lane in front of it.
    // Verify the ordinary cross-deck traverses while that real worker stays.
    DPerson *operator=nil;for(DPerson *p in w.crew)if([p.identifier isEqualToString:@"helix-duty-control-operator"])operator=p;
    CHECK(operator&&[operator.dutyDestination isEqualToString:@"control-operator-work"]&&[operator.dutyState isEqualToString:@"working"]);
    printf("ACTUAL raised deck operator at %.3f %.3f %.3f\n",operator.position.x,operator.position.y,operator.position.z);
    CHECK(simd_distance(operator.position,(simd_float3){-.5,.95,41.05})<.18f);
    simd_float3 operatorStart=operator.position;
    go(&f,(simd_float3){-8.05,0,40});
    CHECK(simd_distance(operator.position,operatorStart)<.18f);
    printf("PASS real raised deck crossing with stationary research operator at console-side alcove\n");
    go(&f,(simd_float3){-8.05,0,33.4});
    go(&f,(simd_float3){8.05,0,33.4});go(&f,(simd_float3){8.05,0,26.1});
    go(&f,(simd_float3){4.6,0,26.1});go(&f,(simd_float3){4.6,0,18.1});go(&f,(simd_float3){0,0,18.1});
    // Actual shipyard branch and normal route to original receiving bay.
    go(&f,(simd_float3){0,0,17});go(&f,(simd_float3){13,0,17.2});go(&f,(simd_float3){15.2,0,16.3});
    CHECK([w nearTerminal:@"shipyard"]!=nil);
    go(&f,(simd_float3){13,0,17.2});go(&f,(simd_float3){0,0,17});
    go(&f,(simd_float3){-7,0,17});go(&f,(simd_float3){-15.9,0,16.75});go(&f,(simd_float3){-16.5,0,18.9});
    CHECK([w.zoneName isEqualToString:@"driftline.zone.sample_receiving"]);
    go(&f,(simd_float3){-22,0,18.9});CHECK([w.zoneName isEqualToString:@"driftline.zone.infirmary"]);snap(&f,@"06-infirmary.jpg",-M_PI_2,-.08);
    go(&f,(simd_float3){-22,0,16.6});go(&f,(simd_float3){-22,0,18.9});
    go(&f,(simd_float3){-16.5,0,18.9});go(&f,(simd_float3){-15.9,0,16.75});
    go(&f,(simd_float3){-7,0,17});go(&f,(simd_float3){0,0,17});go(&f,(simd_float3){0,0,2});
    printf("PASS Helix native DInput: 5 unchanged terminals, both pressure doors, transverse bridge in both directions, actual 1.0m ramp ascent/descent, held input stopped by guard, isolation infirmary and return; grounded semantic labels verified. %s\n",f.shot?"6 native game-renderer screenshots":"movement-only");
    return 0;
}}
