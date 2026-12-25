// Actual DWorld + DRenderer + shipped BSP. Only test save storage is isolated.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import <Cocoa/Cocoa.h>

#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } } while(0)
static const CGSize view={1920,1080};
@interface CameraWitnessWorld : DWorld @end
@implementation CameraWitnessWorld
- (NSURL *)saveURL { static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u; }
@end
static id<WorldCollisionV1> Collision(NSString *name) {
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world") interface:@protocol(WorldLoaderV1) version:1 error:NULL];
    NSURL *url=FSURL(@"maps",name,@"bsp");CHECK(url && loader);
    return [loader loadWorldAtURL:url unitsPerMeter:32 error:NULL].collision;
}
static void Safe(SCNNode *cam,simd_float3 focus,id<WorldCollisionV1> bsp) {
    CHECK(bsp && isfinite(simd_length(cam.simdPosition)) && isfinite(simd_length(cam.simdOrientation.vector)));
    float n=cam.camera.zNear,y=n*tanf(cam.camera.fieldOfView*M_PI/360),x=y*view.width/view.height;
    simd_float3 p=cam.simdPosition;simd_quatf q=cam.simdOrientation;
    WorldTrace center=[bsp traceFrom:focus to:p mins:0 maxs:0 purpose:WorldTraceSolid];
    CHECK(!center.hit);
    for(int sx=-1;sx<=1;sx+=2)for(int sy=-1;sy<=1;sy+=2){
        simd_float3 corner=p+simd_act(q,(simd_float3){sx*x,sy*y,-n});
        WorldTrace t=[bsp traceFrom:p to:corner mins:0 maxs:0 purpose:WorldTraceSolid];
        CHECK(!t.hit);
    }
}
static simd_float3 Goal(simd_float3 focus,float yaw,float pitch,BOOL ship) {
    simd_float3 f={sinf(yaw),0,cosf(yaw)},right={f.z,0,-f.x};
    return focus-f*(ship?2.8f:5.f)+right*(ship?.38f:.62f)+(simd_float3){0,.58f+pitch*1.15f,0};
}
static BOOL FindCorner(DWorld *w,DRenderer *r,SCNNode *cam,id<WorldCollisionV1> bsp,BOOL ship) {
    BOOL found=NO;float radius=.15f, alpha=1-expf(-11.f/30);
    // Find a genuine non-convex visibility case amongst traversable eye positions
    // in the actual ship. Two individually safe camera endpoints are not enough.
    for(float z=ship?-1:38;z<(ship?30:82)&&!found;z+=.4f)
      for(float x=ship?-9:-19;x<(ship?9:19)&&!found;x+=.4f) {
        simd_float3 focus={x,ship?2.2f:1.55f,z},half={.24f,.2f,.24f};
        if([bsp traceFrom:focus to:focus+(simd_float3){0,.01f,0} mins:-half maxs:half purpose:WorldTraceSolid].hit)continue;
        simd_float3 dest[16];for(int i=0;i<16;++i) dest[i]=[w pullCameraFrom:focus to:Goal(focus,i*M_PI/8,w.lookPitch,ship) radius:radius];
        for(int i=0;i<16&&!found;++i)for(int j=0;j<16&&!found;++j){
            simd_float3 trial=dest[i]+(dest[j]-dest[i])*alpha;
            if(simd_distance([w pullCameraFrom:focus to:trial radius:radius],trial)<.08)continue;
            w.player.position=focus-(simd_float3){0,1.45f,0};w.lookYaw=i*M_PI/8;
            [r sync:2 viewport:view];Safe(cam,focus,bsp);
            w.lookYaw=j*M_PI/8;
            for(int t=0;t<45;++t){[r sync:1.f/30 viewport:view];Safe(cam,focus,bsp);}
            printf("PASS physical concave corner in %s at (%.2f %.2f %.2f), yaw %d->%d, 45 applied transforms\n",w.interior.UTF8String,x,focus.y,z,i*225/10,j*225/10);found=YES;
        }
    }
    return found;
}
static void Confirm(DWorld *w){[w step:1.f/60 input:(DInput){.confirm=true}];}
int main(void){@autoreleasepool {
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    DTrade *trade=[DTrade loadDefault:NULL];CHECK(trade);
    DWorld *w=[[CameraWitnessWorld alloc]initWithTrade:trade];SCNScene *scene=[SCNScene scene];SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];
    SCNNode *root=[SCNNode node];[scene.rootNode addChildNode:cam];[scene.rootNode addChildNode:root];
    WorldScene *sw=[[WorldScene alloc]initWithParent:root];DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:scene camera:cam parent:root worldScene:sw device:nil];
    id<WorldCollisionV1> hangar=Collision(@"drift"), ship=Collision(@"ship");CHECK(hangar && ship && sw.renderer);
    [r sync:1.f/60 viewport:view];Safe(cam,w.cameraFocus,hangar);
    BOOL corner=FindCorner(w,r,cam,hangar,NO);
    DCraft *own=[w craftNamed:w.trade.ledger.ship];CHECK(own);
    w.player.position=own.position+(simd_float3){0,0,4};Confirm(w);
    CHECK(w.aboard && [w.interior isEqualToString:@"ship"]);[r sync:1.f/60 viewport:view];Safe(cam,w.cameraFocus,ship);
    if(!corner)corner=FindCorner(w,r,cam,ship,YES);CHECK(corner);
    // Authored ramp opens the exterior again; board using the real interaction.
    w.player.position=(simd_float3){0,.05f,.2f};Confirm(w);CHECK([w.interior isEqualToString:@"drift"]);
    [r sync:1.f/60 viewport:view];Safe(cam,w.cameraFocus,hangar);
    w.player.position=own.position+(simd_float3){0,0,4};Confirm(w);CHECK(w.aboard);
    [r sync:1.f/60 viewport:view];
    w.player.position=(simd_float3){0,.75f,26.4f};w.lookYaw=0;[r sync:2 viewport:view];
    // Deliberately leave camera in a live, easing pose (different from its raw ideal).
    w.lookYaw=2.2f;[r sync:.0125 viewport:view];Safe(cam,w.cameraFocus,ship);
    simd_float3 boom=cam.simdPosition-w.cameraFocus;simd_quatf look=cam.simdOrientation;
    CHECK(simd_distance(Goal(w.cameraFocus,w.lookYaw,w.lookPitch,YES)-w.cameraFocus,boom)>.12f);
    Confirm(w);CHECK(w.activity==DFlying);
    [r sync:0 viewport:view];Safe(cam,w.cameraFocus,hangar);
    CHECK(simd_distance(cam.simdPosition-w.cameraFocus,boom)<.015);
    CHECK(fabsf(simd_dot(cam.simdOrientation.vector,look.vector))>.999f);
    for(int k=0;k<1800&&w.parkingTransit;k++){[w step:1.f/60 input:(DInput){0}];[r sync:1.f/60 viewport:view];Safe(cam,w.cameraFocus,hangar);}
    CHECK(!w.parkingTransit&&w.activity==DFlying);
    Confirm(w);CHECK(w.parkingTransit);
    for(int k=0;k<1800&&w.parkingTransit;k++){[w step:1.f/60 input:(DInput){0}];[r sync:1.f/60 viewport:view];if(w.parkingTransit)Safe(cam,w.cameraFocus,hangar);}
    CHECK(w.activity==DOnFoot && w.aboard && [w.interior isEqualToString:@"ship"]);
    for(int k=0;k<50;++k){[r sync:1.f/60 viewport:view];Safe(cam,w.cameraFocus,ship);}
    printf("PASS actual airlock, board, launch and land; focus/near-plane corners against corresponding BSP; launch preserved actual final transform\n");
    return 0;
}}
