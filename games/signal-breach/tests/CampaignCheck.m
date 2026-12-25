// Launch each shipped deck the same way a normal --breach-level entry resolves it.
// Captures are live, with tactical HUD/fog, default lens and actual accepted orders.
#import "TacticsNativeWitness.h"
#include <limits.h>
#define REQUIRE(p,msg) do{if(!(p)){NSLog(@"Campaign native: %@",(msg));return 1;}}while(0)
int main(int argc,const char **argv){
 @autoreleasepool {
    if(argc!=4||strcmp(argv[2],"--breach-level"))return 2;
    [NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    NSString *level=@(argv[3]); NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();REQUIRE(device,@"Metal device unavailable; no native render claim");
    CGSize lens=CGSizeMake(540,1170);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    SceneKitRefresh *rf=[[SceneKitRefresh alloc] initWithRenderer:r size:lens];[rf buildLocalWorld];
    Class cls=[EngineRegistry.shared localGameMode:FSGame()];REQUIRE(cls,@"Missing registered mode");
    id<PerihelionWitnessMode> mode=[[cls alloc]initWithRefresh:rf size:lens];
    r.scene=rf.scene;r.pointOfView=rf.cameraNode;r.overlaySKScene=mode.overlay;
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    BreachDepot *depot=(BreachDepot*)rf.worldScene.renderer;
    REQUIRE([depot.levelIdentifier isEqual:level]&&depot.collision,@"Explicit selected mission did not load");
    REQUIRE([BreachDepot availableLevels].count==3&&TapAction(mode,@"missions"),@"Catalog or mission entry missing");
    Advance(mode,2);
    if(!ActionNode(mode.overlay,[@"mission:" stringByAppendingString:level])){REQUIRE(TapAction(mode,@"mission-page"),@"Second mission page inaccessible");Advance(mode,2);}
    REQUIRE(TapAction(mode,[@"mission:" stringByAppendingString:level]),@"Real catalog tap inaccessible");
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    REQUIRE([((BreachDepot*)rf.worldScene.renderer).levelIdentifier isEqual:level],@"Chooser did not load selected deck");
    REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-boarding.png"]),@"No native boarding frame");
    int moves=0,shots=0,uses=0;bool sawSpawn=false,caughtBattle=false,sawMuster=false;unsigned milestones=0;
    for(int orders=0;orders<360;orders++) @autoreleasepool {
        BreachTactics old=[mode presentedTacticsState];REQUIRE(old.map&&old.unitCount>=5,@"No active tactical state");
        if(old.status!=BreachTacticsPlaying)break;
        int stage=old.destinationIndex;
        GridCell next=BreachTacticsDestination(&old);
        for(int u=0;u<old.unitCount && stage<3 && !(milestones&(1u<<stage));u++) {
            GridCell a=old.units[u].cell;
            if(old.units[u].enemy||old.units[u].hp<=0||MAX(abs(a.x-next.x),abs(a.z-next.z))>BreachTacticsMaxAP)continue;
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]),@"Cannot center regular tactical lens");
            Advance(mode,38);
            REQUIRE(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-%@.png",level,(@[@"manifest",@"crane",@"tug"])[stage]]),@"No objective approach frame");
            milestones|=1u<<stage;
        }
        int use=-1;for(int u=0;u<old.unitCount;u++)if(BreachTacticsCanUse(&old,u)){use=u;break;}
        ReviewOrder order=use>=0?(ReviewOrder){0}:ReviewChoose(&old);
        if(use>=0) {
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",use])&&TapAction(mode,@"execute"),@"Console HUD action refused");uses++;
        }else if(order.kind==ReviewMove) {
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"Marine portrait missing");
            [mode commitHeldMoveTo:order.cell unit:order.unit heading:BreachFacingNone];REQUIRE([mode busy],@"Ordinary movement rejected");moves++;
        }else if(order.kind==ReviewShot){
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"Marine portrait missing");
            [mode previewCell:old.units[order.target].cell];REQUIRE(TapAction(mode,@"execute")&&[mode busy],@"Shot did not begin");shots++;
            if(!caughtBattle){
                // One uninterrupted sequence of frames from the live first shot.
                for(int f=0;f<18;f++) { Advance(mode,4); REQUIRE(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-shot-%03d.png",level,f]),@"Real shot sequence capture failed"); }
                REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-first-shot.png"]),@"No encounter frame");caughtBattle=true;
            }
        }else{REQUIRE(TapAction(mode,@"end"),@"End turn not available");}
        REQUIRE(Settle(mode),@"Order animation failed to settle");
        BreachTactics now=[mode presentedTacticsState];
        if(stage==1&&!sawMuster && now.status==BreachTacticsPlaying){
            for(int u=0;u<now.unitCount;u++) {
                if(now.units[u].enemy||now.units[u].hp<=0||!Same(now.units[u].cell,next))continue;
                REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]),@"Muster portrait not available");
                Advance(mode,45);
                REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-muster-center.png"]),@"No actual central marine view at the hoist");
                sawMuster=true;break;
            }
        }
        uint16_t arrivals=(old.heldUnits & ~now.heldUnits);
        if(arrivals&&!sawSpawn) {
            // Use an ordinary marine portrait to show the true vent response
            // turn with the normal fog/OCC state, never an omniscient camera.
            int ally=-1,nearest=INT_MAX;
            for(int e=0;e<now.unitCount;e++) if(arrivals&(1u<<e))
                for(int u=0;u<now.unitCount;u++) {
                    if(now.units[u].enemy||now.units[u].hp<=0)continue;
                    GridCell a=now.units[u].cell,b=now.units[e].cell;
                    int d=abs(a.x-b.x)+abs(a.z-b.z);
                    if(d<nearest){nearest=d;ally=u;}
                }
            REQUIRE(ally>=0&&TapAction(mode,[NSString stringWithFormat:@"unit-%d",ally]),@"Vent response turn had no living squad view");
            Advance(mode,38);
            REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-vent-response.png"]),@"No actual emergence response frame");
            sawSpawn=true;
        }
    }
    BreachTactics final=[mode presentedTacticsState];
    REQUIRE(moves&&shots&&uses==1&&caughtBattle&&sawSpawn,@"Missing real movement, shot, console use or vent");
    REQUIRE(final.status==BreachTacticsWon,@"Did not complete actual native mission");
    REQUIRE(milestones==7&&sawMuster,@"Missing a manifest, crane or tug approach frame");

    REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-in-play.png"]),@"No settled gameplay image");
    printf("%s actual game moves=%d shots=%d console=%d vent=%d\n",argv[3],moves,shots,uses,sawSpawn);return 0;
 }
}
