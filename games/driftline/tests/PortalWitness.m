// Production DWorld, renderer-independent gameplay entry, actual native IBSP and ship data.
#import "../cgame/Driftline.h"
#import "../cgame/DGate.h"
#import "World.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface PortalSaveWorld:DWorld @end
@implementation PortalSaveWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
static simd_quatf Heading(BOOL inward) {return LookRotation((simd_float3){0,0,inward?1:-1},(simd_float3){0,1,0});}
static void Reset(DCraft *c,simd_float3 p,BOOL inward,float speed) {
    c.orientation=Heading(inward);c.position=p;ShipMoveState m=c.move;ShipMoveReset(&m,p,c.orientation);m.velocity=QuatForward(c.orientation)*speed;c.move=m;
}
static void Confirm(DWorld *w){[w step:1.f/60 input:(DInput){.confirm=true}];}
#include "ParkingTransitWitness.h"
int main(void){@autoreleasepool {
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    DTrade *trade=[DTrade loadDefault:NULL];CHECK(trade);DWorld *w=[[PortalSaveWorld alloc]initWithTrade:trade];
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world") interface:@protocol(WorldLoaderV1) version:1 error:NULL];CHECK(loader);
    for(NSString *sid in @[@"drift",@"sluice",@"cinder",@"helix",@"freeport"]){
        NSDictionary *file=FSJSON(FSURL(@"maps",sid,@"json"));NSDictionary *record=file[@"dockingPortal"];
        DGate g=DGateRead(record);CHECK(g.valid);
        id<WorldCollisionV1> c=[loader loadWorldAtURL:FSURL(@"maps",sid,@"bsp") unitsPerMeter:32 error:NULL].collision;CHECK(c);
        simd_float3 inside=JSONVec3(record,@"interior",0),outside=JSONVec3(record,@"exterior",0);
        CHECK(DGateContains(g,g.center,0,0)&& DGateContains(g,inside,0,0)&& DGateContains(g,outside,0,0));
        CHECK(!DGateContains(g,g.center+g.out*3000,0,0)&&!DGateContains(g,inside-g.out,0,0)&&!DGateContains(g,outside+g.out,0,0));
        for(DShipFit *ship in trade.fleet)for(int rev=0;rev<2;rev++){
            simd_float3 lo,hi;DRotatedHull(ship.hullMin,ship.hullMax,Heading(rev),&lo,&hi);
            CHECK(lo.x<-3 && hi.x>3);CHECK(DGateContains(g,g.center,lo,hi));
            simd_float3 a=rev?outside:inside,b=rev?inside:outside;
            WorldTrace center=[c traceFrom:a to:b mins:lo maxs:hi purpose:WorldTraceSolid];
            CHECK(!center.hit);
            // Real walls on both sides, real roof and floor. Only the opening is clear.
            for(int i=0;i<4;i++){simd_float3 offset=i<2?g.right*((i?1:-1)*(g.width-.35f)):g.up*((i==2?-1:1)*(g.height-.1f));
                CHECK(!DGateContains(g,g.center+offset,lo,hi));
                WorldTrace obstruction=[c traceFrom:a+offset to:b+offset mins:lo maxs:hi purpose:WorldTraceSolid];
                CHECK(obstruction.hit);}
        }
        printf("PASS %s actual BSP: %zu hulls both directions, 4 off-centre contacts each, finite aperture ends\n",sid.UTF8String,trade.fleet.count);
    }
    NSDictionary *sector=FSJSON(FSURL(@"data",@"sector",@"json"));
    for(NSDictionary *row in sector[@"corridors"]){
        NSString *sid=row[@"station"];simd_float3 a=JSONVec3(row,@"entry",0),b=JSONVec3(row,@"gate",0);
        DGate g=DGateRead(FSJSON(FSURL(@"maps",sid,@"json"))[@"dockingPortal"]);
        for(int i=0;i<3;i++){DBody *buoy=[w bodyNamed:[NSString stringWithFormat:@"%@-gate%d",sid,i]];
            CHECK(buoy.beacon && buoy.radius>0);
            float t=clampf(simd_dot(buoy.position-a,b-a)/simd_length_squared(b-a),0,1);
            CHECK(simd_distance(buoy.position,a+t*(b-a))>=g.width+buoy.radius+6.48f);
        }
    }
    DCraft *player=[w craftNamed:w.trade.ledger.ship];CHECK(player);
    w.player.position=player.position+(simd_float3){0,0,4};Confirm(w);CHECK(w.aboard);
    w.player.position=(simd_float3){0,.75f,26.4f};Confirm(w);CHECK(w.activity==DFlying);
    float start=player.position.z,previous=start;
    for(int k=0;k<900 && player.position.z>-70;++k){[w step:1.f/60 input:(DInput){.throttle=1}];CHECK(isfinite(player.position.z));CHECK(player.position.z<=previous+.002f);previous=player.position.z;}
    CHECK(start> -48 && player.position.z< -64 && !w.dockedStation.length);
    // Reverse approach using a real game flight step and land while inside the actual hall.
    Reset(player,(simd_float3){0,6,-65},YES,13);
    for(int k=0;k<600 && player.position.z< -40;++k)[w step:1.f/60 input:(DInput){.throttle=.09f}];
    CHECK(player.position.z> -47);Reset(player,player.position,YES,0);Confirm(w);CHECK(w.parkingTransit);ParkingTransit(w);CHECK(w.activity==DOnFoot&&w.aboard);
    w.player.position=(simd_float3){0,.75f,26.4f};Confirm(w);CHECK(w.activity==DFlying);ParkingTransit(w);
    Reset(player,(simd_float3){0,5,-3000},NO,0);w.dockedStation=@"drift";[w step:1.f/60 input:(DInput){0}];CHECK(!w.dockedStation.length);
    // No synthetic rock/body: this is the existing stock JumpGate at (0,0,-3600).
    DBody *gate=[w bodyNamed:@"gate"];CHECK(gate.radius>0);
    Reset(player,gate.position+(simd_float3){0,5,10},NO,0);
    [w step:1.f/60 input:(DInput){0}];
    CHECK(simd_distance(player.position,gate.position)>=gate.radius+6-.02f);
    // A real head-on contact must still resolve both the overlap and inward
    // normal velocity. This is not a global collision-disable improvement.
    Reset(player,gate.position+(simd_float3){0,0,gate.radius+6-.1f},NO,70);
    [w step:1.f/60 input:(DInput){.throttle=.4f}];
    CHECK(simd_distance(player.position,gate.position)>=gate.radius+6-.02f);
    CHECK(player.move.velocity.z>0&&fabsf(player.move.velocity.z)<20);
    // Exact real sphere body, tangent flight along the outside edge. The old
    // full velocity reversal artificially killed this tangential movement.
    Reset(player,gate.position+(simd_float3){gate.radius+6-.1f,0,0},NO,70);
    [w step:1.f/60 input:(DInput){.throttle=.4f}];
    CHECK(simd_distance(player.position,gate.position)>=gate.radius+6-.02f);
    CHECK(simd_dot(player.move.velocity,(simd_float3){0,0,-1})>60);
    printf("PASS DWorld actual board + launch + fly out/in + land; true stock JumpGate contact preserves tangential velocity; no stale dock state at z=-3000\n");
    return 0;
}}
