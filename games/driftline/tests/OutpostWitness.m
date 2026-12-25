// Playable ingress and egress for each outpost. Setup transfers the ship to the
// outer approach; all crossings, docking, walking doors and departure are real.
#import "../cgame/Driftline.h"
#import "../cgame/DStationFrame.h"
#import "World.h"
#import "Collision.h"
#import <Cocoa/Cocoa.h>

#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
@interface DWorld (WitnessSectorEffect)
- (BOOL)clipSectorEffectFrom:(simd_float3)a to:(simd_float3 *)end;
@end
@interface OutpostWorld:DWorld
@property(nonatomic,strong) NSURL *temporarySave;
@end
@implementation OutpostWorld
- (NSURL *)saveURL {if(!_temporarySave)_temporarySave=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];return _temporarySave;}
@end
static void Place(DCraft *c,simd_float3 p,simd_float3 heading,float speed){
 c.position=p;c.orientation=LookRotation(heading,(simd_float3){0,1,0});ShipMoveState f=c.move;
 ShipMoveReset(&f,p,c.orientation);f.velocity=heading*speed;c.move=f;
}
static void Confirm(DWorld *w){[w step:1.f/60 input:(DInput){.confirm=true}];}
#include "ParkingTransitWitness.h"
static const CGSize vp={1024,640};
static void SameLedger(DTrade *t,NSDictionary *old){
 NSDictionary *now=[t saveState]; for(NSString *k in @[@"credits",@"ship",@"holds",@"owned",@"upgrades",@"trades",@"profit"])
   CHECK([old[k] isEqual:now[k]]);
}
static DWorld *Launch(DTrade **tradeOut,SCNScene **sceneOut,WorldScene **swOut,DRenderer **rendererOut,SCNNode **cameraOut){
 *tradeOut=[DTrade loadDefault:NULL];DWorld *w=[[OutpostWorld alloc]initWithTrade:*tradeOut];CHECK(*tradeOut&&w);
 SCNScene *scene=[SCNScene scene];SCNNode *root=[SCNNode node],*cam=[SCNNode node];cam.camera=[SCNCamera camera];
 [scene.rootNode addChildNode:cam];[scene.rootNode addChildNode:root];
 WorldScene *sw=[[WorldScene alloc]initWithParent:root];DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:scene camera:cam parent:root worldScene:sw device:nil];
 DCraft *ship=[w craftNamed:w.trade.ledger.ship];w.player.position=ship.position+(simd_float3){0,0,4};Confirm(w);CHECK(w.aboard);
 w.player.position=(simd_float3){0,.75,26.4};Confirm(w);CHECK(w.activity==DFlying);ParkingTransit(w);
 *sceneOut=scene;*swOut=sw;*rendererOut=r;*cameraOut=cam;[r sync:.016 viewport:vp];return w;
}
#include "StationWalkWitness.h"
static void WalkRoom(DWorld *w) {
    typedef struct {const char *id; int count; const simd_float3 *goals;} Row;
    const simd_float3 cinder[]={{0,0,7},{0,0,13},{-2.8,0,17.1},{-6.7,0,17.1},{-7.3,0,15},{-9.3,0,15},{-12,0,18},{-18,0,18},{-18,0,24.5},{-18,0,30.6},{-18,0,37.25},{-15.15,0,37.25}};
    // Enter the same actual galley, but pass on the free side of the
    // dishwasher and staffed hot-line; no longer walk through a worker.
    const simd_float3 freeport[]={{0,0,9},{3.5,0,11.8},{4.4,0,20.8},{5.7,0,23.1},{5.7,0,26.2},{3.7,0,26.6},{3.7,0,28.25},{3.7,0,30.25},{3.0,0,31.8},{3.0,0,33.2},{3.0,0,31.8},{3.7,0,30.25},{3.7,0,28.25},{3.6,0,26.5},{-3.55,0,26.5},{-3.55,0,29.3}};
    const simd_float3 sluice[]={{0,0,8},{-3.2,0,12},{-4.1,0,19},{-6,0,24},{-6,0,26},{-6,0,34.8},{6,0,34.8},{6,0,26},{6,0,24}};
    const Row paths[]={{"freeport",sizeof(freeport)/sizeof(*freeport),freeport},{"cinder",12,cinder},{"sluice",9,sluice}};
    for(int i=0;i<3;i++){Row r=paths[i];if(![w.interior isEqualToString:[NSString stringWithUTF8String:r.id]])continue;
       Walk(w,r.goals,r.count);
       simd_float3 back[32]={0};
       for(int n=0;n<r.count-1;n++)back[n]=r.goals[r.count-2-n];
       back[r.count-1]=(simd_float3){0,.05,-6.2};Walk(w,back,r.count);return;}
}

int main(void){@autoreleasepool{
 [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
 // The model is a swept sphere, not an axis-inflated cube: a diagonal
 // corner near-miss stays free, true contact stops, outward travel stays free.
 simd_float3 lo={-1,-1,-1},hi={1,1,1},n={0,0,0};float h=0;
 CHECK(!DLargeContact((simd_float3){1.8,1.8,-2},(simd_float3){1.8,1.8,2},lo,hi,1,&h,&n));
 CHECK(DLargeContact((simd_float3){0,0,-8},(simd_float3){0,0,8},lo,hi,1,&h,&n)&&fabsf(h-.375f)<.00001f);
 CHECK(!DLargeContact((simd_float3){0,0,-2},(simd_float3){0,0,-3},lo,hi,1,&h,&n));
 NSDictionary *sector=FSJSON(FSURL(@"data",@"sector",@"json"));NSUInteger passes=0;
 for(NSDictionary *row in sector[@"corridors"]){
   NSString *sid=row[@"station"];if([sid isEqual:@"drift"])continue;
   DTrade *trade=nil;SCNScene *scene=nil;WorldScene *sw=nil;DRenderer *r=nil;SCNNode *cam=nil;
   DWorld *w=Launch(&trade,&scene,&sw,&r,&cam);DCraft *ship=[w craftNamed:w.trade.ledger.ship];
   DStationDef *st=[trade stationNamed:sid];NSDictionary *fr=row[@"frame"];
   DStationFrame f=DReadFrame(fr,st.asset,st.position);DGate g=DGateRead(FSJSON(FSURL(@"maps",sid,@"json"))[@"dockingPortal"]);CHECK(f.valid&&g.valid);
   simd_float3 outward=simd_act(f.attitude,g.out),want=DSectorPoint(f,g.center);
   CHECK(simd_distance(want,JSONVec3(row,@"gate",0))<.01);CHECK(simd_distance(DSectorPoint(f,g.center+108*g.out),JSONVec3(row,@"entry",0))<.01);
   // Actual stock effects through the open gate and across a solid BSP side wall.
   // Outer sector lines unrelated to the station must remain unchanged.
   simd_float3 a=DSectorPoint(f,g.center+g.out*8),b=DSectorPoint(f,g.center-g.out*8),wantB=b;
   CHECK(![w clipSectorEffectFrom:a to:&b]&&simd_distance(wantB,b)<.001f);
   a=DSectorPoint(f,g.center-g.out*9+g.right*22);b=DSectorPoint(f,g.center-g.out*9);wantB=b;
   CHECK([w clipSectorEffectFrom:a to:&b]&&simd_distance(wantB,b)>15.f);
   a=DSectorPoint(f,g.center+g.out*220);b=DSectorPoint(f,g.center+g.out*210);wantB=b;
   CHECK(![w clipSectorEffectFrom:a to:&b]&&simd_distance(wantB,b)<.001f);
   // Trace the actual packed rendered donor mesh, including child transforms:
   // four separate attachment surfaces exist, not merely a central ray or sphere.
   ModelInfo *donor=[ModelInfo capitalAsset:st.asset];CHECK(donor.nodes.count>0);
   float maxMiss=0;for(NSArray *socket in fr[@"sockets"]){
     simd_float3 s=JSONVec3(@{@"p":socket},@"p",0),hit=0;int part=-1;
     CHECK([donor traceFrom:s+outward*1.f to:s-outward*1.f deadParts:0 point:&hit part:&part]);
     maxMiss=fmaxf(maxMiss,simd_distance(hit,s));CHECK(maxMiss<.03f);
   }
   [r sync:.016 viewport:vp];
   // A jump to the old sphere or directly inside without crossing cannot dock.
   Place(ship,st.position+(simd_float3){0,4,50},-outward,0);Confirm(w);CHECK(w.activity==DFlying);
   Place(ship,DSectorPoint(f,g.center+g.out*(g.inside+.5f)),-outward,0);Confirm(w);CHECK(w.activity==DFlying);
   // An offset approach through true sector flight across a jamb at
   // the actual approach, followed by extra ticks so tunnelling cannot pass.
   Place(ship,DSectorPoint(f,g.center+g.out*(g.outside+.02f)+g.right*(g.width-.4f)),-outward,38);
   for(int k=0;k<120;k++)[w step:1.f/60 input:(DInput){.throttle=.2f}];
   CHECK(simd_dot(DLocalPoint(f,ship.position)-g.center,g.out)>0);
   Confirm(w);CHECK(w.activity==DFlying);
   // Fresh approach: do not leave a hostile body inside the test launch point
   // by teleporting the ship out of a previous collision.
   w=Launch(&trade,&scene,&sw,&r,&cam);ship=[w craftNamed:w.trade.ledger.ship];
   // An actual, correctly aligned but too-fast flight must not dock in the
   // valid touchdown window; the narrower rear personnel opening stops the hull.
   Place(ship,DSectorPoint(f,g.center+g.out*(g.outside+7.f)),-outward,40);
   BOOL swiftWindow=NO;
   for(int k=0;k<200;k++){[w step:1.f/60 input:(DInput){.throttle=.27f,.confirm=true}];
      float d=simd_dot(DLocalPoint(f,ship.position)-g.center,g.out);
      if(d<g.inside+4 && d>g.inside && simd_length(ship.move.velocity)>12)swiftWindow=YES;
      CHECK(w.activity==DFlying);}
   CHECK(swiftWindow);CHECK(DLocalPoint(f,ship.position).z< -8.f);
   // Independent first arrival, fresh unmodified gameplay world and stock hull, not the
   // same ship repeatedly teleported into fire after earlier rejection controls.
   w=Launch(&trade,&scene,&sw,&r,&cam);ship=[w craftNamed:w.trade.ledger.ship];
   NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:[NSJSONSerialization dataWithJSONObject:[trade saveState] options:0 error:NULL] options:0 error:NULL];
   // Start just outside the corridor, never set the ship during the following
   // flight; confirm is held as a test stimulus: must not dock in open space.
   Place(ship,DSectorPoint(f,g.center+g.out*(g.outside+7.f)),-outward,20);
   BOOL crossed=NO,accepted=NO;simd_float3 touchdown={0,0,0};float towDistance=0;
   for(int k=0;k<3000 && w.activity==DFlying;k++){
      simd_float3 before=ship.position;float prev=simd_dot(DLocalPoint(f,before)-g.center,g.out);
      BOOL wasTow=w.parkingTransit;
      [w step:1.f/60 input:(DInput){.throttle=prev>5.f?.115f:.044f,.confirm=true}];
      float depth=simd_dot(DLocalPoint(f,ship.position)-g.center,g.out);
      if(prev>=0 && depth<0)crossed=YES;
      if(!wasTow&&w.parkingTransit){CHECK(crossed&&depth<=g.inside+4.05);touchdown=ship.position;CHECK(simd_distance(before,touchdown)<.3);accepted=YES;}
      if(wasTow){float step=simd_distance(before,ship.position);CHECK(step<.24f);towDistance+=step;}
      if(w.activity==DFlying){[r sync:1.f/60 viewport:vp];CHECK([w.flightPort isEqual:sid]&&sw.renderer);
          simd_float3 meshGate=[sw.renderer.node simdConvertPosition:g.center toNode:nil];CHECK(simd_distance(meshGate,want)<.02);
          CHECK(simd_distance(cam.simdPosition,ship.position)<35);}
      else CHECK(accepted&&crossed&&towDistance>5);
   }
   CHECK(w.activity==DOnFoot && [w.interior isEqual:sid] && [w.dockedStation isEqual:sid]);
   CHECK(accepted&&towDistance>5&&ship.parked&&[ship.station isEqual:sid]&&ship.slotID.length);
   simd_float3 parkedPose=ship.position;CHECK(simd_distance(parkedPose,touchdown)>3);
   CHECK(simd_distance(w.player.position,(simd_float3){0,.05,-6.2})<.2);
   [r sync:.016 viewport:vp];CHECK(simd_distance(sw.renderer.node.simdPosition,0)<.01);
   SameLedger(trade,snapshot);
   WalkRoom(w);
   // Actual authored terminal, not a call to a private teleport method.
   Confirm(w);CHECK(w.aboard && [w.interior isEqual:@"ship"]);
   w.player.position=(simd_float3){0,.75,26.4};Confirm(w);CHECK(w.activity==DFlying);
   CHECK(simd_distance(ship.position,parkedPose)<.025f&&w.parkingTransit);
   CHECK(simd_dot(QuatForward(ship.orientation),outward)>.999);
   BOOL left=NO;float prior=simd_dot(DLocalPoint(f,ship.position)-g.center,g.out);
   for(int k=0;k<1600 && !left;k++){
     simd_float3 lastPose=ship.position;[w step:1.f/60 input:(DInput){.throttle=.62f}];[r sync:1.f/60 viewport:vp];
     float depth=simd_dot(DLocalPoint(f,ship.position)-g.center,g.out);CHECK(w.activity==DFlying && fabsf(depth-prior)<2.5f && simd_distance(lastPose,ship.position)<2.5f);
     left=!w.parkingTransit&&depth>g.outside+2.f;prior=depth;
   }
   CHECK(left && !w.dockedStation.length);SameLedger(trade,snapshot);
   printf("PASS %s actual donor sockets %.3fm, measured flight jamb refusal, inward crossing, %.2fm real parking tug, airlock/helm, continuous launch from actual pad, outward crossing; no ledger change\n",sid.UTF8String,maxMiss,towDistance);fflush(stdout);passes++;
 }
 CHECK(passes==4);return 0;
}}
