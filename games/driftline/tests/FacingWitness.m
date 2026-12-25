// Observe real scene-published character orientation against actual movement,
// and the occupied ship's real physics pose during a normal hangar departure.
// Stock public CI can use the registered test-only capsule when art is absent;
// the private run explicitly requires and identifies its true player profile.
#import "../cgame/Driftline.h"
#import "World.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);return 1;}}while(0)

static NSURL *scratch;
@interface FacingWorld:DWorld @end
@implementation FacingWorld
- (NSURL *)saveURL {return [scratch URLByAppendingPathComponent:@"career.json"];}
@end
static simd_float2 WorldNose(SCNNode *node) {
    simd_float2 horizontal=simd_act(node.simdWorldOrientation,(simd_float3){0,0,1}).xz;
    return simd_normalize(horizontal);
}
static void Frame(SCNRenderer *r,SCNNode *cam,NSString *directory,NSString *name,float elapsed) {
    if(!r)return;
    r.pointOfView=cam;[SCNTransaction flush];
    NSImage *im=[r snapshotAtTime:elapsed withSize:NSMakeSize(800,450) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if(![png writeToFile:[directory stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:YES])exit(2);
}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc<=2);setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];
    scratch=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:scratch withIntermediateDirectories:YES attributes:nil error:NULL]);
    FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    FacingWorld *w=[[FacingWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    CHECK(w&&w.activity==DOnFoot&&[w.interior isEqual:@"drift"]);
    SCNScene *scene=SCNScene.scene;SCNNode *root=SCNNode.node,*camera=SCNNode.node;
    [scene.rootNode addChildNode:root];[scene.rootNode addChildNode:camera];camera.camera=SCNCamera.camera;
    WorldScene *ws=[[WorldScene alloc]initWithParent:root];
    DRenderer *view=[[DRenderer alloc]initWithWorld:w scene:scene camera:camera parent:root worldScene:ws device:nil];
    CHECK(view&&!view.stationLoadError);
    SCNRenderer *r=nil;NSString *folder=nil;
    if(argc==2){r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(r);r.scene=scene;folder=@(argv[1]);}
    BOOL local=[DPeople localPackRequested];
    NSString *expected=NSProcessInfo.processInfo.environment[@"DRIFT_EXPECT_FACING_MODEL"];
    if(expected.length)CHECK(local);
    simd_float2 controls[]={{0,.45},{.45,0},{0,-.45},{-.45,0}};
    const char *names[]={"forward","right","back","left"};BOOL good=YES;
    for(int i=0;i<4;i++){
        float projection=0,minDot=1,travel=0;NSString *semantic=nil,*asset=nil,*provider=nil;
        for(int tick=0;tick<54;tick++)@autoreleasepool{
            simd_float3 old=w.player.position;[w step:1.f/60 input:(DInput){.move=controls[i]}];[view sync:1.f/60 viewport:CGSizeMake(800,450)];
            SCNNode *node=[view valueForKey:@"people"][w.player.identifier];CHECK(node&&!node.hidden&&!view.stationLoadError);
            NSDictionary *motion=[DPeople animationReceipt:node];if(local)CHECK([motion[@"provider"] isEqual:@"external"]&&[motion[@"model"] length]);
            if(expected.length)CHECK([motion[@"model"] isEqual:expected]);
            if(tick==46){provider=motion[@"provider"]?:@"public-fixture";asset=motion[@"model"]?:w.player.appearance;semantic=motion[@"semantic"]?:@"fixture";}
            simd_float2 moved=(w.player.position-old).xz;float length=simd_length(moved);travel+=length;
            if(tick>=42){CHECK(length>.01f);float dot=simd_dot(WorldNose(node),moved/length);minDot=fminf(minDot,dot);projection+=dot/12.f;}
            if(i==0&&tick==46)Frame(r,camera,folder,@"station-walk",tick/60.f);
        }
        printf("FOOT %s model=%s provider=%s semantic=%s physical=%.3fm rendered nose dot velocity mean=%+.5f min=%+.5f\n",names[i],asset.UTF8String,provider.UTF8String,semantic.UTF8String,travel,projection,minDot);
        good&=travel>1&&minDot>.995f;
    }
    DCraft *ship=[w craftNamed:w.trade.ledger.ship];CHECK(ship&&ship.parked);
    // Fixture starts at the real hull and helm interaction sockets. No pose
    // writes to the ship; the full departure is driven by the normal game.
    w.player.position=ship.position+(simd_float3){0,0,4};[w step:1.f/60 input:(DInput){.confirm=true}];CHECK(w.aboard);
    w.player.position=(simd_float3){0,.75f,26.4f};[w step:1.f/60 input:(DInput){.confirm=true}];CHECK(w.activity==DFlying&&w.parkingTransit);
    float side=0,noseFirst=0,turn=0,movingTurn=0,worstYaw=0;NSUInteger ticks=0;BOOL shot=NO;
    SCNNode *bay=SCNNode.node;bay.camera=SCNCamera.camera;bay.camera.fieldOfView=54;bay.simdPosition=(simd_float3){0,10,0};[scene.rootNode addChildNode:bay];[bay simdLookAt:(simd_float3){-11,6,-28}];
    for(;ticks<1800&&w.parkingTransit;ticks++)@autoreleasepool{
        simd_float3 before=ship.position;simd_quatf last=ship.orientation;
        [w step:1.f/60 input:(DInput){0}];simd_float3 d=ship.position-before;float dist=simd_length(d);CHECK(dist<.24f);
        simd_quatf delta=simd_mul(simd_inverse(last),ship.orientation);
        float angle=2*atan2f(simd_length(simd_imag(delta)),fabsf(simd_real(delta)));
        worstYaw=fmaxf(worstYaw,angle);turn+=angle;if(dist>.0001f)movingTurn+=angle;
        if(fabsf(d.x)>.0001f){
            side+=fabsf(d.x);float projection=simd_dot(QuatForward(ship.orientation).xz,simd_normalize(d.xz));
            if(projection>.995f)noseFirst+=fabsf(d.x);
            if(!shot&&side>7){[view sync:1.f/60 viewport:CGSizeMake(800,450)];Frame(r,bay,folder,@"berth-transfer",ticks/60.f);shot=YES;}
        }
    }
    CHECK(!w.parkingTransit&&w.activity==DFlying&&side>20);
    printf("BERTH %s port=drift sideways travel %.3fm nose-aligned %.3fm angular travel %.2f deg (%.2f in motion) peak %.3f deg/tick release dot %.5f ticks %lu\n",ship.identifier.UTF8String,side,noseFirst,turn*180/M_PI,movingTurn*180/M_PI,worstYaw*180/M_PI,simd_dot(QuatForward(ship.orientation),(simd_float3){0,0,-1}),(unsigned long)ticks);
    good&=noseFirst>side-.02f&&turn>M_PI*.9&&movingTurn>turn*.95f&&worstYaw<.035f&&simd_dot(QuatForward(ship.orientation),(simd_float3){0,0,-1})>.999f;
    [NSFileManager.defaultManager removeItemAtURL:scratch error:NULL];CHECK(good);return 0;
}}
