// Production Cold Return + ordinary tactical input. The fixed inspection
// camera only reads existing geometry; the portrait frames use the real HUD.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "Shared.h"
#import "Render.h"
#import "App.h"
#import "../cgame/BreachDepot.h"
#import "../game/BreachTacticsGesture.h"
#import "PerihelionPlayPolicy.h"
#define CHECK(c,msg) do{if(!(c)){NSLog(@"World events: %@",msg);return 1;}}while(0)
@protocol EventWitnessMode <LocalGameMode>
- (BOOL)busy;
- (void)command:(NSString *)action;
- (BreachTactics)presentedTacticsState;
- (void)previewCell:(GridCell)cell;
- (void)commitHeldMoveTo:(GridCell)cell unit:(int)unit heading:(BreachTacticsFacing)heading;
@end
static void Frame(id<EventWitnessMode> m) {[m step:1.f/60 controls:(ControlState){.hat=-1} actions:0];}
static BOOL Settle(id<EventWitnessMode> m) {
    for(int i=0;i<3600;i++){@autoreleasepool{if(![m busy]){[SCNTransaction flush];return YES;}Frame(m);}}
    return NO;
}
static BOOL FramePNG(SCNRenderer *r,CGSize size,NSURL *dir,NSString *file) {
    NSImage *img=[r snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    CGImageRef frame=[img CGImageForProposedRect:NULL context:nil hints:nil];if(!frame)return NO;
    NSData *png=[[[NSBitmapImageRep alloc] initWithCGImage:frame] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png.length>3500&&[png writeToURL:[dir URLByAppendingPathComponent:file] atomically:YES];
}
static BOOL Inspect(SCNRenderer *r,BreachDepot *d,NSURL *dir,NSString *file) {
    SCNNode *old=r.pointOfView,*camera=[SCNNode node];SKScene *hud=r.overlaySKScene;
    camera.camera=[SCNCamera camera];camera.camera.fieldOfView=68;camera.camera.zNear=.1;camera.camera.zFar=100;
    camera.simdPosition=(simd_float3){-4.1,1.85,-3.8};[camera simdLookAt:(simd_float3){-5.5,1.4,-8}];
    [r.scene.rootNode addChildNode:camera];r.pointOfView=camera;r.overlaySKScene=nil;
    [d updateForCamera:camera viewport:CGSizeMake(800,500) time:2];[SCNTransaction flush];
    BOOL ok=FramePNG(r,CGSizeMake(800,500),dir,file);
    r.pointOfView=old;r.overlaySKScene=hud;[camera removeFromParentNode];
    [d updateForCamera:old viewport:CGSizeMake(540,720) time:2];return ok;
}
static BOOL GatePasses(BreachDepot *d,const BreachTacticsMap *map,BOOL open) {
    simd_float3 a={-6,1.26,-7.5},b={-6,1.26,-9},zero={0};
    WorldTrace ray=[d.collision traceFrom:a to:b mins:zero maxs:zero purpose:WorldTraceSolid];
    a.y=b.y=.02;
    WorldTrace hull=[d.collision traceFrom:a to:b mins:(simd_float3){-.325,0,-.325} maxs:(simd_float3){.325,1.82,.325} purpose:WorldTraceMovement];
    int i=19*map->width+4;
    BOOL move=!(map->edgeMask[i]&(1<<GridSouth)) && !(map->edgeMask[i+map->width]&(1<<GridNorth));
    WorldTrace diagonal=[d.collision traceFrom:(simd_float3){-6,1.26,-7.5} to:(simd_float3){-4.5,1.26,-9}
                                       mins:zero maxs:zero purpose:WorldTraceSolid];
    return diagonal.hit==!open&&BreachTacticsHasSight(map,(GridCell){4,20,0},(GridCell){5,19,0})==open&&
        !ray.startSolid&&!hull.startSolid&&ray.hit==!open&&hull.hit==!open&&move==open&&
        BreachTacticsHasSight(map,(GridCell){4,20,0},(GridCell){4,19,0})==open;
}
int main(int argc,const char **argv) {
  @autoreleasepool {
    if(argc!=2)return 2;[NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];CGSize size=CGSizeMake(540,720);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device,@"Metal unavailable");
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    SceneKitRefresh *refresh=[[SceneKitRefresh alloc] initWithRenderer:r size:size];[refresh buildLocalWorld];
    Class cls=[EngineRegistry.shared localGameMode:FSGame()];id<EventWitnessMode> m=[[cls alloc]initWithRefresh:refresh size:size];
    BreachDepot *depot=(BreachDepot *)refresh.worldScene.renderer;
    CHECK([depot.levelIdentifier isEqual:@"cold-return"]&&depot.worldEvents.doorCount==1,@"real map/events not loaded");
    r.scene=refresh.scene;r.pointOfView=refresh.cameraNode;r.overlaySKScene=m.overlay;
    for(int i=0;i<35;i++)Frame(m);[refresh.worldScene bakeWithQueue:r.commandQueue];
    BreachTactics state=[m presentedTacticsState];const uint16_t wave=7u<<7;
    CHECK(state.heldUnits==wave&&GatePasses(depot,state.map,NO),@"closed slab must block hull, sight and grid; named wave initially absent");
    for(int i=7;i<=9;i++)CHECK(state.units[i].hp==0&&BreachTacticsUnitAt(&state,state.map->starts[i].cell)<0,@"held slot present before alarm");
    CHECK(FramePNG(r,size,dir,@"01-live-start.png"),@"start capture");
    CHECK(Inspect(r,depot,dir,@"02-intake-closed.png"),@"closed inspection capture");
    NSDictionary *start=[depot.worldEvents checkpointFor:&state];CHECK(start,@"missing world checkpoint");
    NSMutableDictionary *bad=[start mutableCopy];bad[@"doors"]=[NSData data];
    CHECK(![depot.worldEvents restoreCheckpoint:bad game:&state]&&[[depot.worldEvents checkpointFor:&state]isEqual:start],@"invalid checkpoint changed live state");
    unsigned moves=0,shots=0,turns=0,attempt=0,losses=0;BOOL nearShot=NO;GridCell plate={5,21,0};
    for(attempt=1;state.heldUnits&&attempt<=3;attempt++) {
      if(attempt>1){CHECK(state.status==BreachTacticsLost,@"attempt timed out rather than losing normally");
          [m command:@"retry"];for(int i=0;i<35;i++)Frame(m);
          state=[m presentedTacticsState];CHECK(state.status==BreachTacticsPlaying&&state.turn==1&&state.heldUnits==wave&&GatePasses(depot,state.map,NO),@"retry failed to restore real door/wave");}
      for(int order=0;state.status==BreachTacticsPlaying&&state.heldUnits&&order<150;order++) {
        ReviewOrder choice=ReviewChooseGoal(&state,plate);
        if(choice.kind==ReviewEndTurn){[m command:@"end"];++turns;}
        else {
            [m command:[NSString stringWithFormat:@"unit-%d",choice.unit]];
            if(choice.kind==ReviewMove) {
                GridCell path[BreachTacticsMaxAP];int n=BreachTacticsPath(&state,choice.unit,choice.cell,path);
                CHECK(n>0,@"illegal move requested");
                // Match the exact still-closed moment to the same fixed-camera
                // capture after the real crossing; fog now follows the approaching squad.
                for(int s=0;s<n;s++)if(path[s].z==21&&path[s].x>=3&&path[s].x<=6){
                    NSDictionary *beforePreview=[depot.worldEvents checkpointFor:&state];
                    [m previewCell:choice.cell];[m command:[NSString stringWithFormat:@"unit-%d",choice.unit]]; // Cancel without committing.
                    BreachTactics preview=[m presentedTacticsState];
                    CHECK(preview.heldUnits==wave&&[[depot.worldEvents checkpointFor:&preview]isEqual:beforePreview]&&GatePasses(depot,preview.map,NO),@"preview or cancel fired the sensor");
                    CHECK(Inspect(r,depot,dir,@"02-intake-closed.png"),@"near-player closed inspection");
                    CHECK(FramePNG(r,size,dir,@"02b-live-approach.png"),@"genuine pre-trigger portrait");nearShot=YES;break;}
                [m commitHeldMoveTo:choice.cell unit:choice.unit heading:BreachFacingNone];++moves;
            }else{
                CHECK(BreachTacticsCanAttack(&state,choice.unit,choice.target),@"illegal shot requested");
                [m previewCell:state.units[choice.target].cell];[m command:@"execute"];++shots;
            }
            CHECK([m busy],@"normal action rejected");
        }
        CHECK(Settle(m),@"normal order did not settle");state=[m presentedTacticsState];
      }
      if(state.status==BreachTacticsLost){++losses;printf("Native normal campaign loss, attempt %u, turn %d.\n",attempt,state.turn);}
    }
    CHECK(nearShot&&!state.heldUnits&&moves>0&&GatePasses(depot,state.map,YES),@"pressure crossing did not physically open and release the wave");
    for(int i=7;i<=9;i++)CHECK(state.units[i].hp==state.map->starts[i].hp&&BreachTacticsUnitAt(&state,state.map->starts[i].cell)==i,@"named wave not at actual authored arrival");
    WTBox box=[depot.worldEvents boundsForDoor:0];SCNNode *slab=[depot.node childNodeWithName:@"World mover 0" recursively:YES];
    CHECK(box.min.y==3060 && slab && fabs(slab.simdPosition.y-(box.max.y+box.min.y)*.0005)<.001,@"render/collision poses disagree");
    CHECK(Inspect(r,depot,dir,@"03-intake-open.png")&&FramePNG(r,size,dir,@"04-live-triggered.png"),@"open native captures");
    NSDictionary *open=[depot.worldEvents checkpointFor:&state];
    CHECK(![depot.worldEvents restoreCheckpoint:start game:&state]&&[depot.worldEvents restoreCheckpoint:open game:&state]&&GatePasses(depot,state.map,YES),@"save accepted incompatible actors or changed restored collision");
    printf("PASS real Cold Return native: attempts=%u losses=%u moves=%u shots=%u turns=%u wave=3 closed/open hull+ray+nav+LOS; physical travel=%d mm; checkpoint/retry; GPU=%s\n",attempt-1,losses,moves,shots,turns,box.min.y,device.name.UTF8String);
    return 0;
  }
}
