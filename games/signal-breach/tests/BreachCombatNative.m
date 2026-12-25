// Real SceneKit level, regular End Turn input. Only one authored unheld enemy.
#import "TacticsNativeWitness.h"
#import "../cgame/BreachBoard.h"
#import "BreachChargeNativeWitness.h"
#define CHECK(v) do { if(!(v)){fprintf(stderr,"combat playback: %s (%d)\n",#v,__LINE__);return 1;} } while(0)
// The marked cell comes from the actual charged role and the same fog
// rules as normal play. A later turn must hide that real ring rather than
// retaining a visible stale target at the old coordinate.
static BOOL ChargeMarker(SCNRenderer *r,SceneKitRefresh *rf,id<PerihelionWitnessMode> mode,BreachTactics state,int unit,BOOL charged,CGSize lens){
    GridCell c={0};BreachTacticsFog fog={0};BreachTacticsUpdateFog(&fog,&state);
    bool has=BreachTacticsChargeCell(&state,unit,&c);
    if(has!=charged)return NO;
    BOOL visible=has&&BreachTacticsVisibility(&fog,state.map,c)==BreachVisible&&
        BreachTacticsFootprintVisibility(&fog,state.map,state.units[unit],NULL)==BreachVisible;
    __block NSUInteger live=0,total=0,hintLive=0,hintTotal=0;
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
        if([n.name isEqual:@"Tactical charge warning"]){total++;if(!n.hidden)live++;}
        if([n.name isEqual:@"Tactical charge hint"]){hintTotal++;if(!n.hidden)hintLive++;}
    }];
    if(live!=(visible?1:0)||total>1||hintTotal>1||(!charged&&hintLive))return NO;
    if(!charged)return YES;
    if(!visible)return NO;
    // Select the genuinely threatened living marine through the normal HUD;
    // no forced camera position or synthetic scene is used for pixel proof.
    int victim=BreachTacticsUnitAt(&state,c);
    if(victim<0||state.units[victim].enemy||!TapAction(mode,[NSString stringWithFormat:@"unit-%d",victim]))return NO;
    Advance(mode,38);
    return ChargeWarningPixels(r,lens,ChargeHintNode(r,rf,state.map,c,lens),NULL);
}
int main(int argc,const char **argv){@autoreleasepool{
    CHECK(argc==5&&!strcmp(argv[2],"--breach-level")&&!strcmp(argv[3],"freight-transfer"));
    NSString *role=@(argv[4]);BOOL prism=[role isEqual:@"prism"];
    [NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    CGSize lens=CGSizeMake(540,1170);SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    SceneKitRefresh *rf=[[SceneKitRefresh alloc]initWithRenderer:r size:lens];[rf buildLocalWorld];
    Class cls=[EngineRegistry.shared localGameMode:FSGame()];CHECK(cls);id<PerihelionWitnessMode> mode=[[cls alloc]initWithRefresh:rf size:lens];
    r.scene=rf.scene;r.pointOfView=rf.cameraNode;r.overlaySKScene=mode.overlay;
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    CHECK([((BreachDepot*)rf.worldScene.renderer).levelIdentifier isEqual:@"freight-transfer"]);
    BreachTactics old=[mode presentedTacticsState];int subject=-1;
    for(int i=0;i<old.unitCount;i++)if(old.units[i].enemy && old.units[i].hp>0){CHECK(subject<0);subject=i;}
    CHECK(subject>=0 && [@(BreachRoles[old.units[subject].role].key) isEqual:role]);
    bool moved=false,projectile=false;int damageEvents=0;
    for(int turn=0;turn<(prism?2:1);turn++) {
        CHECK(TapAction(mode,@"end") && [mode busy]);int f=0;bool turnProjectile=false;
        for(;f<1200 && [mode busy];f++){
            Advance(mode,1);BreachTactics now=[mode presentedTacticsState];
            if(!Same(old.units[subject].cell,now.units[subject].cell))moved=true;
            bool live=[r.scene.rootNode childNodeWithName:@"hostile-projectile" recursively:YES]!=nil;
            turnProjectile|=live;projectile|=live;
            for(int j=0;j<now.unitCount;j++)if(!old.units[j].enemy && old.units[j].hp>now.units[j].hp)damageEvents++;
            if(f<=150 && f%8==0) CHECK(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-turn%d-%03d.png",role,turn,f]));
            old=now;
        }
        CHECK(f<1200);
        if(prism&&turn==0)CHECK(!turnProjectile&&!damageEvents&&ChargeMarker(r,rf,mode,old,subject,YES,lens));
    }
    if(prism)CHECK(!moved&&projectile&&ChargeMarker(r,rf,mode,old,subject,NO,lens));
    else CHECK(moved && !projectile && damageEvents==1);
    printf("%s native normal turn: movement=%d projectile=%d shown damage events=%d\n",argv[4],moved,projectile,damageEvents);
    return 0;
}}
