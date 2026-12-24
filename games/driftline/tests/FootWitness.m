// Regression for exact boundary grounding on real baked stairs/ramps. Normal
// input only between spawn and waypoints; no seeded walking poses or fake BSP.
#import "../cgame/Driftline.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface FootSaveWorld : DWorld @end
@implementation FootSaveWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"
int main(void){@autoreleasepool {
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    DWorld *w=[[FootSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    CHECK(w && [w.interior isEqualToString:@"drift"]);
    const simd_float3 lounge[]={{0,0,45},{0,0,54},{9,0,54},{17,1.15,54},{24,1.15,54},{24,1.15,64},{24,1.15,54},{17,1.15,54},{9,0,54},{0,0,54},{0,0,45}};
    Walk(w,lounge,sizeof(lounge)/sizeof(*lounge));
    // Board via a real interaction from the hangar after the walk. This one
    // setup places us beside the parked vessel, not on/through a stair.
    DCraft *ship=[w craftNamed:w.trade.ledger.ship];CHECK(ship);
    w.player.position=ship.position+(simd_float3){0,0,4};[w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(w.aboard && [w.interior isEqualToString:@"ship"]);
    const simd_float3 cabin[]={{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,26.4},{0,.65,24},{0,.65,15},{0,.65,9},{0,0,1.3}};
    Walk(w,cabin,sizeof(cabin)/sizeof(*cabin));return 0;
}}
