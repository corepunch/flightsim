// QA-only real native same-camera Cinder production art review. The initial
// supported legacy career fixture selects Cinder; every subsequent player
// centimetre, aim and camera settling uses ordinary DInput. Hosted public
// resource staging intentionally omits owner-only actor appearance packs.
#import "../cgame/Driftline.h"
#import "World.h"
#import "Common.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface CinderArtWorld:DWorld @end
@implementation CinderArtWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"
#define WALK(w,...) do{const simd_float3 a[]={__VA_ARGS__};Walk(w,a,sizeof(a)/sizeof(*a));}while(0)
static const CGSize vp={1280,720};
static void Frame(DWorld *w,DRenderer *r,DHUD *hud,SCNRenderer *metal,SCNNode *cam,NSURL *out,simd_float3 target,float pitch,NSString *name) {
    simd_float3 d=target-w.player.position;float yaw=atan2f(d.x,d.z),angle=atan2f(sinf(yaw-w.lookYaw),cosf(yaw-w.lookYaw));
    [w step:1.f/60 input:(DInput){.lookDelta={angle,pitch-w.lookPitch}}];
    for(int i=0;i<75;i++){[w step:1.f/60 input:(DInput){0}];[r sync:1.f/60 viewport:vp];}
    [hud refresh];CHECK(!r.stationLoadError);
    [SCNTransaction flush];NSImage *im=[metal snapshotAtTime:1 withSize:vp antialiasingMode:SCNAntialiasingModeMultisampling4X];CHECK(im);
    NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];NSData *png=[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}];CHECK(png.length>10000);
    CHECK([png writeToURL:[out URLByAppendingPathComponent:name] atomically:YES]);
    simd_float3 p=w.player.position,c=cam.simdPosition;printf("FOUNDRY_POSE %s player %.4f %.4f %.4f camera %.4f %.4f %.4f yaw %.4f pitch %.4f\n",name.UTF8String,p.x,p.y,p.z,c.x,c.y,c.z,w.lookYaw,w.lookPitch);
}
int main(int argc,const char *argv[]){@autoreleasepool{
    [NSApplication sharedApplication];setvbuf(stdout,NULL,_IONBF,0);FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    CHECK(argc==2);NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];CHECK([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    DWorld *w=[[CinderArtWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    NSMutableDictionary *st=[[w careerState] mutableCopy];[st removeObjectForKey:@"fleetWorld"];st[@"dock"]=@"cinder";st[@"lastDock"]=@"cinder";
    CHECK([w loadCareer:st]&&[w.interior isEqual:@"cinder"]&&w.crew.count==11);
    SCNScene *scene=[SCNScene scene];SCNNode *root=[SCNNode node],*cam=[SCNNode node];cam.camera=[SCNCamera camera];[scene.rootNode addChildNode:cam];[scene.rootNode addChildNode:root];
    WorldScene *sw=[[WorldScene alloc]initWithParent:root];DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:scene camera:cam parent:root worldScene:sw];CHECK(r&&!r.stationLoadError);
    DHUD *hud=[[DHUD alloc]initWithWorld:w];hud.size=vp;SCNRenderer *metal=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(metal);metal.scene=scene;metal.pointOfView=cam;metal.overlaySKScene=hud;
    // Explicit actual accessible catwalk path (not an orbit camera or model
    // montage). No collision/source model is removed for the new pictures.
    WALK(w,{0,0,7},{0,0,13},{-2.8,0,17.1},{-6.7,0,17.1},{-7.3,0,15},{-9.3,0,15},{-12,0,18},{-18,0,18},{-18,0,24.5});
    Frame(w,r,hud,metal,cam,out,(simd_float3){-11.72,2.1,32},.24f,@"foundry-reveal.png");
    WALK(w,{-18,0,30.6});
    Frame(w,r,hud,metal,cam,out,(simd_float3){-11.72,2.4,32},.26f,@"foundry-crucible.png");
    Frame(w,r,hud,metal,cam,out,(simd_float3){-23.795,1.68,30.5},.02f,@"foundry-pressure-panel.png");
    // On the far accessible platform stay short of the working foreman.
    WALK(w,{-18,0,37.25},{-15.15,0,37.25});
    Frame(w,r,hud,metal,cam,out,(simd_float3){-11.72,2.3,32},.18f,@"foundry-service-deck.png");
    WALK(w,{-18,0,37.25},{-22,0,38.0});
    Frame(w,r,hud,metal,cam,out,(simd_float3){-23.795,1.68,37.3},.02f,@"foundry-reachable-panel.png");
    WALK(w,{-18,0,37.25},{-18,0,30.6},{-18,0,24.5},{-18,0,18},{-12,0,18},{-9.3,0,15},{-7.3,0,15},{-6.7,0,17.1},{-2.8,0,17.1},{0,0,13},{0,0,7});
    puts("PASS actual Cinder normal input catwalk and return, five native Metal camera/HUD frames including real accessible service control");
    return 0;
}}
