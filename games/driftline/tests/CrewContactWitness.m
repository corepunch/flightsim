// Native regression for actual player-versus-crew reciprocal swept contact.
// No actor relocations or intermediate player poses.
#import "../cgame/Driftline.h"
#import "../cgame/DHumanContact.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface ContactWorld:DWorld @end
@implementation ContactWorld
- (NSURL *)saveURL{static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()]URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"
int main(void){@autoreleasepool{
  setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
  float fraction=0;simd_float3 normal=0;
  CHECK(DHumanContact((simd_float3){-2,0,0},(simd_float3){2,0,0},.05,1.65,0,DHumanPairGap,&fraction,&normal));
  CHECK(fabsf(fraction-(2-DHumanPairGap)/4)<.00001&&normal.x<-.999);
  CHECK(DHumanContact((simd_float3){-2,0,.4},(simd_float3){2,0,.4},.05,1.65,0,DHumanPairGap,&fraction,&normal)&&normal.z>.2&&normal.x<-.5);
  CHECK(!DHumanContact((simd_float3){-2,3,0},(simd_float3){2,3,0},.05,1.65,0,DHumanPairGap,&fraction,&normal));
  CHECK(DHumanContact((simd_float3){0,3,0},(simd_float3){0,0,0},.05,1.65,0,DHumanPairGap,&fraction,&normal)&&fabsf(fraction-(3-1.6f)/3)<.00001&&normal.y>.999);
  CHECK(DHumanContact((simd_float3){DHumanPairGap,0,0},(simd_float3){0,0,0},.05,1.65,0,DHumanPairGap,&fraction,&normal)&&fraction<.00001&&normal.x>.999);
  CHECK(!DHumanContact((simd_float3){DHumanPairGap,0,0},(simd_float3){DHumanPairGap,0,1},.05,1.65,0,DHumanPairGap,&fraction,&normal));
  CHECK(!DHumanContact((simd_float3){DHumanPairGap,0,0},(simd_float3){2,0,0},.05,1.65,0,DHumanPairGap,&fraction,&normal));
  CHECK(!DHumanContact((simd_float3){.5,0,0},(simd_float3){2,0,0},.05,1.65,0,DHumanPairGap,&fraction,&normal));
  CHECK(DHumanContact((simd_float3){.5,0,0},(simd_float3){0,0,0},.05,1.65,0,DHumanPairGap,&fraction,&normal)&&fraction==0&&normal.x>.999);
  DWorld *w=[[ContactWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w&&w.crew.count==16);
  DPerson *broker=nil;for(DPerson *p in w.crew)if([p.identifier isEqual:@"drift-duty-broker"])broker=p;CHECK(broker&&[broker.dutyState isEqual:@"working"]);
  const simd_float3 goals[]={{0,0,45},{0,0,54},{9,0,54},{17,1.15,54},{24,1.15,54},{24,1.15,60.9}};Walk(w,goals,sizeof(goals)/sizeof(*goals));
  simd_float3 origin=w.player.position, npc=broker.position;float closest=INFINITY;int index=-1;
  simd_float3 d=npc-origin;d.y=0;d=simd_normalize(d);float a=w.lookYaw;DInput held={.move={.74f*(d.x*cosf(a)-d.z*sinf(a)),.74f*(d.x*sinf(a)+d.z*cosf(a))}};
  for(int k=0;k<120;k++){[w step:1.f/60 input:held];CHECK(simd_distance(broker.position,npc)<.001);float gap=hypotf(w.player.position.x-npc.x,w.player.position.z-npc.z);if(gap<closest){closest=gap;index=k;}}
  float moved=simd_dot(w.player.position-origin,d);printf("ACTUAL ordinary held approach to stationary broker: axial %.3fm traversed, closest center gap %.4fm at tick%d; original actor remained fixed, final gap %.3fm; expected pair diameter .64m\n",moved,closest,index,hypotf(w.player.position.x-npc.x,w.player.position.z-npc.z));
  CHECK(closest>=.695f&&closest<=.73f&&moved>1.f&&moved<2.f);CHECK([w.prompt isEqual:@"driftline.prompt.broker"]);
  [w step:1.f/60 input:(DInput){.confirm=true}];CHECK(w.dialogue.length&&!w.marketOpen&&!w.shipyardOpen&&!w.contractsOpen);
  // Actual normal tangent movement must escape contact, not freeze or warp.
  simd_float3 before=w.player.position;simd_float3 side={d.z,0,-d.x};
  DInput glide={.move={.74f*(side.x*cosf(a)-side.z*sinf(a)),.74f*(side.x*sinf(a)+side.z*cosf(a))}};
  for(int k=0;k<30;k++){[w step:1.f/60 input:glide];CHECK(hypotf(w.player.position.x-npc.x,w.player.position.z-npc.z)>=.695f);}
  CHECK(simd_distance(before,w.player.position)>.5f&&simd_distance(broker.position,npc)<.001f);
  printf("PASS actual broker held contact %.4fm, real dialogue, ordinary tangential release %.2fm, no NPC movement; floor-separated and old-overlap unit traces\n",closest,simd_distance(before,w.player.position));return 0;
}}
