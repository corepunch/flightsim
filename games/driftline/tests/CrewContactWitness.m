// Diagnostic ONLY. Establish the exact production player-versus-crew contact
// before any gameplay fix. No actor relocations or intermediate player poses.
#import "../cgame/Driftline.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface ContactWorld:DWorld @end
@implementation ContactWorld
- (NSURL *)saveURL{static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()]URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"
int main(void){@autoreleasepool{
  setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
  DWorld *w=[[ContactWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w&&w.crew.count==16);
  DPerson *broker=nil;for(DPerson *p in w.crew)if([p.identifier isEqual:@"drift-duty-broker"])broker=p;CHECK(broker&&[broker.dutyState isEqual:@"working"]);
  const simd_float3 goals[]={{0,0,45},{0,0,54},{9,0,54},{17,1.15,54},{24,1.15,54},{24,1.15,60.9}};Walk(w,goals,sizeof(goals)/sizeof(*goals));
  simd_float3 origin=w.player.position, npc=broker.position;float closest=INFINITY;int index=-1;
  simd_float3 d=npc-origin;d.y=0;d=simd_normalize(d);float a=w.lookYaw;DInput held={.move={.74f*(d.x*cosf(a)-d.z*sinf(a)),.74f*(d.x*sinf(a)+d.z*cosf(a))}};
  for(int k=0;k<120;k++){[w step:1.f/60 input:held];CHECK(simd_distance(broker.position,npc)<.001);float gap=hypotf(w.player.position.x-npc.x,w.player.position.z-npc.z);if(gap<closest){closest=gap;index=k;}}
  float moved=simd_dot(w.player.position-origin,d);printf("ACTUAL ordinary held approach to stationary broker: axial %.3fm traversed, closest center gap %.4fm at tick%d; original actor remained fixed, final gap %.3fm; expected pair diameter .64m\n",moved,closest,index,hypotf(w.player.position.x-npc.x,w.player.position.z-npc.z));
  // Probe returns success when it reproduces the observed defect; not a claim
  // that the current player collision is correct. Future regression inverts it.
  CHECK(closest<.10&&moved>2.7f);return 0;
}}
