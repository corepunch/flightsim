// Disposable role substitution, otherwise normal app world, cameras and inputs.
#import "TacticsNativeWitness.h"
#define CHECK(v) do { if(!(v)){fprintf(stderr,"footprint play: %s (%d)\n",#v,__LINE__);return 1;} } while(0)
int main(int argc,const char **argv){@autoreleasepool {
    CHECK(argc==5&&!strcmp(argv[2],"--breach-level")&&!strcmp(argv[3],"freight-transfer"));
    [NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    NSString *role=@(argv[4]);NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    CGSize lens=CGSizeMake(540,1170);SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    SceneKitRefresh *rf=[[SceneKitRefresh alloc]initWithRenderer:r size:lens];[rf buildLocalWorld];
    Class cls=[EngineRegistry.shared localGameMode:FSGame()];CHECK(cls);
    id<PerihelionWitnessMode> mode=[[cls alloc]initWithRefresh:rf size:lens];
    r.scene=rf.scene;r.pointOfView=rf.cameraNode;r.overlaySKScene=mode.overlay;
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    CHECK([((BreachDepot*)rf.worldScene.renderer).levelIdentifier isEqual:@"freight-transfer"]);
    int subject=-1;BreachTactics initial=[mode presentedTacticsState];
    for(int i=0;i<initial.unitCount;i++)if(initial.units[i].enemy && [@(BreachRoles[initial.units[i].role].key) isEqual:role]){
        CHECK(subject<0);subject=i;
    }
    CHECK(subject>=0&&initial.units[subject].hp>0);
    int side=BreachFootprintSide(initial.units[subject]),turns=0,orders=0;
    bool moved=false,aimed=false;
    for(;orders<160 && !(moved&&aimed);orders++) @autoreleasepool {
        CHECK(![mode busy]);BreachTactics old=[mode presentedTacticsState];CHECK(old.status==BreachTacticsPlaying);
        BreachTacticsUnit u=old.units[subject];CHECK(u.hp>0);
        for(int z=0;z<side;z++)for(int x=0;x<side;x++)
            CHECK(BreachTacticsUnitAt(&old,(GridCell){u.cell.x+x,u.cell.z+z,u.cell.level})==subject);
        int use=-1;for(int i=0;i<old.unitCount;i++)if(BreachTacticsCanUse(&old,i)){use=i;break;}
        ReviewOrder o=ReviewChoose(&old);
        if(o.kind==ReviewShot&&o.target==subject && !moved)o.kind=ReviewEndTurn;
        if(use>=0){CHECK(TapAction(mode,[NSString stringWithFormat:@"unit-%d",use])&&TapAction(mode,@"execute"));}
        else if(o.kind==ReviewMove) {
            CHECK(TapAction(mode,[NSString stringWithFormat:@"unit-%d",o.unit]));
            [mode commitHeldMoveTo:o.cell unit:o.unit heading:BreachFacingNone];CHECK([mode busy]);
        } else if(o.kind==ReviewShot) {
            CHECK(TapAction(mode,[NSString stringWithFormat:@"unit-%d",o.unit]));
            GridCell pick=old.units[o.target].cell;
            if(o.target==subject) {
                BreachTacticsFog fog={0};BreachTacticsUpdateFog(&fog,&old);bool found=false;
                // Exercise a true non-anchor occupied-cell pick in regular gameplay.
                for(int z=side-1;z>=0&&!found;z--)for(int x=side-1;x>=0&&!found;x--){
                    GridCell c={u.cell.x+x,u.cell.z+z,u.cell.level};
                    if((x||z) && BreachTacticsVisibility(&fog,old.map,c)==BreachVisible){pick=c;found=true;}
                }
                CHECK(found);
            }
            [mode previewCell:pick];CHECK(TapAction(mode,@"execute")&&[mode busy]);
            if(o.target==subject) {
                for(int f=0;f<6;f++){
                    Advance(mode,5);CHECK(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-play-%02d.png",role,f]));
                }
                CHECK(Settle(mode));BreachTactics now=[mode presentedTacticsState];
                CHECK(now.units[o.unit].ap==old.units[o.unit].ap-BreachTacticsAttackCost);
                aimed=true;
            }
        } else { CHECK(TapAction(mode,@"end"));turns++; }
        CHECK(Settle(mode));BreachTactics now=[mode presentedTacticsState];
        if(!Same(old.units[subject].cell,now.units[subject].cell))moved=true;
    }
    CHECK(moved&&aimed);
    printf("%s %dx%d: genuine moved hostile, visible non-anchor pick, regular player fire and AP debit; %d inputs, %d end turns\n",argv[4],side,side,orders,turns);
    return 0;
}}
