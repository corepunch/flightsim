#import "../game/BreachWorldEvents.h"
#import "PerihelionPlayPolicy.h"
#import "WorldEventsBoard.h"
#include <stdio.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);return 1;}}while(0)
static NSDictionary *Read(const char *file){return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(file)] options:0 error:NULL];}
// Two real marines on a small rules fixture. No warps: a marine occupies one
// authored arrival, another crosses a 10 cm plate between tile centers, then
// the first marine vacates. A blocked group must survive save/restore intact.
static int BlockedArrival(void) {
    uint8_t edges[21]={0};BreachTacticsMap m={.width=7,.height=3,.levels=1,.tiles="......E" "......." ".......",.edgeMask=edges,.sightMask=edges,
        .starts={{{0,0,0},5,4,false},{{0,2,0},5,4,false},{{2,0,0},3,0,true},{{3,0,0},3,0,true}},
        .unitCount=4,.corporal=0,.exit={6,0,0},.requireExtraction=true};
    NSDictionary *field=@{@"route":@{@"gates":@[]},@"tactics":@{@"encounters":@[@[@[@2,@0,@0],@[@3,@0,@0]]]}};
    NSDictionary *doc=@{@"schema":@1,@"doors":@[],@"waves":@[@{@"name":@"reserve",@"encounter":@0}],
        @"targets":@[@{@"id":@1,@"actions":@[@{@"spawn":@"reserve"}]}],
        @"volumes":@[@{@"id":@4,@"target":@1,@"teamBits":@1,@"once":@1,@"minMM":@[@700,@0,@2900],@"maxMM":@[@800,@2000,@3100]}]};
    BreachWorldEvents *events=[[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&m];BreachTactics g;
    CHECK(events&&BreachTacticsInit(&g,&m)&&g.heldUnits==12);
    CHECK(BreachSessionMove(events,&g,0,(GridCell){2,0,0},NULL,NULL)==2);
    NSDictionary *before=[events checkpointFor:&g];
    GridCell path[4];CHECK(BreachTacticsPath(&g,1,(GridCell){1,2,0},path)==1);
    CHECK([[events checkpointFor:&g] isEqual:before]&&[before[@"pending"]intValue]==0); // Preview/cancel only.
    CHECK(BreachSessionMove(events,&g,1,(GridCell){1,2,0},NULL,NULL)==1);
    NSDictionary *waiting=[events checkpointFor:&g];
    CHECK([waiting[@"pending"]intValue]==12&&g.heldUnits==12&&!g.units[2].hp&&!g.units[3].hp);
    [events reset];CHECK([events restoreCheckpoint:waiting game:&g]&&[[events checkpointFor:&g]isEqual:waiting]);
    CHECK(BreachSessionMove(events,&g,0,(GridCell){2,1,0},NULL,NULL)==1);
    CHECK(!g.heldUnits&&g.units[2].hp==3&&g.units[3].hp==3&&![[events checkpointFor:&g][@"pending"]intValue]);
    // Re-enter the actual once-only sensor. No duplicate or resurrected arrival.
    CHECK(BreachSessionMove(events,&g,1,(GridCell){0,2,0},NULL,NULL)==1);
    CHECK(!g.heldUnits&&g.units[2].hp==3&&g.units[3].hp==3&&![[events checkpointFor:&g][@"pending"]intValue]);
    return 0;
}
// A real open command sweeps a sideways door into the outer cell, not the
// creature's anchor. It must wait, then resume after an ordinary killing shot.
static int LargeDoor(int n) {
    char tiles[70];memset(tiles,'.',sizeof tiles);tiles[9]='E';uint8_t edges[70]={0};
    BreachTacticsMap m={.width=10,.height=7,.levels=1,.tiles=tiles,.edgeMask=edges,.sightMask=edges,
        .starts={{{0,0,0},5,4,false},{{2,2,0},1,0,true,n==2?BreachTitanRole:BreachRegentRole}},
        .unitCount=2,.exit={9,0,0},.requireExtraction=true};
    double x=(2+n)*1.5+.5,z=(2+(n-1)*.5)*1.5;
    NSDictionary *field=@{@"route":@{@"gates":@[@[@(x),@(z),@1,@0,@0.3]]},@"tactics":@{@"encounters":@[]}};
    NSDictionary *doc=@{@"schema":@1,@"doors":@[@{@"name":@"slider",@"surface":@"panel",@"gate":@0,
        @"heightMM":@2200,@"depthMM":@160,@"durationTicks":@2,@"travelMM":@[@(-3000),@0,@0]}],@"waves":@[],
        @"targets":@[@{@"id":@1,@"actions":@[@{@"open":@"slider"}]}],
        @"volumes":@[@{@"id":@4,@"target":@1,@"teamBits":@1,@"once":@1,@"minMM":@[@700,@0,@(-100)],
            @"maxMM":@[@800,@2000,@100]}]};
    BreachWorldEvents *events=[[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&m];
    BreachTactics g;CHECK(events&&BreachTacticsInit(&g,&m));
    int closed=[events boundsForDoor:0].min.x;
    CHECK(BreachSessionMove(events,&g,0,(GridCell){1,0,0},NULL,NULL)==1);
    CHECK([events boundsForDoor:0].min.x==closed);
    BreachTactics live=g;
    CHECK(BreachTacticsAttack(&g,0,1)&&!g.units[1].hp);
    CHECK(BreachSessionMove(events,&g,0,(GridCell){1,1,0},NULL,NULL)==1);
    CHECK([events boundsForDoor:0].min.x==closed-1500);
    NSDictionary *opened=[events checkpointFor:&g];
    CHECK(![events restoreCheckpoint:opened game:&live]); // Would clip living wing.
    CHECK([events restoreCheckpoint:opened game:&g]);
    return 0;
}
static int RaisedDoor(void){
    uint8_t heights[]={8,8,8,8,8},edges[5]={0};
    BreachTacticsMap m={.width=5,.height=1,.levels=1,.tiles="....E",.edgeMask=edges,.sightMask=edges,
        .starts={{{0,0,0},5,4,false}},.unitCount=1,.corporal=0,.exit={4,0,0},.requireExtraction=true,.elevation=heights};
    NSDictionary *field=@{@"route":@{@"gates":@[@[@3.75,@0,@1,@0,@0.75]]},@"tactics":@{@"encounters":@[]}};
    NSMutableDictionary *door=[@{@"name":@"deck-door",@"surface":@"panel",@"gate":@0,
        @"heightMM":@2380,@"depthMM":@220,@"durationTicks":@1,@"travelMM":@[@0,@(-2490),@0]} mutableCopy];
    NSDictionary *doc=@{@"schema":@1,@"doors":@[door],@"waves":@[],
        @"targets":@[@{@"id":@1,@"actions":@[@{@"open":@"deck-door"}]}],
        @"volumes":@[@{@"id":@1,@"target":@1,@"teamBits":@1,@"once":@1,
                       @"minMM":@[@700,@1200,@(-100)],@"maxMM":@[@800,@3200,@100]}]};
    CHECK(![[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&m]);
    door[@"baseMM"]=@0;
    CHECK(![[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&m]);
    door[@"baseMM"]=@1200;
    uint8_t staggeredHeights[]={8,8,8,8,8,8,8,8,8,8},staggeredEdges[10]={0};
    BreachTacticsMap staggered=m;
    staggered.height=2;staggered.tiles="...##" "###.E";
    staggered.elevation=staggeredHeights;
    staggered.edgeMask=staggeredEdges;staggered.sightMask=staggeredEdges;
    staggered.exit=(GridCell){4,1,0};
    NSDictionary *staggeredField=@{@"route":@{@"gates":@[@[@3.75,@0.75,@1,@0,@1.5]]},@"tactics":@{@"encounters":@[]}};
    CHECK(![[BreachWorldEvents alloc]initWithDocument:doc battlefield:staggeredField map:&staggered]);
    edges[2]=1u<<GridEast;
    CHECK(![[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&m]);
    edges[2]=0;
    BreachWorldEvents *events=[[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&m];
    BreachTactics g;CHECK(events&&BreachTacticsInit(&g,&m));
    CHECK([events boundsForDoor:0].min.y==1200&&!BreachTacticsHasSight(&m,(GridCell){2,0,0},(GridCell){3,0,0}));
    CHECK(BreachSessionMove(events,&g,0,(GridCell){1,0,0},NULL,NULL)==1);
    CHECK([events boundsForDoor:0].max.y==1090&&BreachTacticsHasSight(&m,(GridCell){2,0,0},(GridCell){3,0,0}));
    CHECK(g.status==BreachTacticsPlaying);
    CHECK(BreachSessionMove(events,&g,0,(GridCell){3,0,0},NULL,NULL)==2&&g.status==BreachTacticsPlaying);
    CHECK(BreachSessionMove(events,&g,0,(GridCell){4,0,0},NULL,NULL)==1&&g.status==BreachTacticsWon);
    return 0;
}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==3&&!BlockedArrival()&&!LargeDoor(2)&&!LargeDoor(3)&&!RaisedDoor());
    BreachTacticsMap live=map;NSDictionary *field=Read(argv[1]),*doc=Read(argv[2]);CHECK(field&&doc);
    NSMutableDictionary *broken=[doc mutableCopy];broken[@"targets"]=@[@{@"id":@1,@"actions":@[@{@"open":@"bad-reference"}]}];
    CHECK(![[BreachWorldEvents alloc]initWithDocument:broken battlefield:field map:&live]&&live.edgeMask==map.edgeMask);
    BreachWorldEvents *events=[[BreachWorldEvents alloc]initWithDocument:doc battlefield:field map:&live];
    CHECK(events&&events.doorCount==1&&live.heldUnits==(7u<<7)&&live.edgeMask!=map.edgeMask);
    unsigned totalMoves=0,shots=0,turns=0,activations=0;
    for(unsigned seed=1;seed<=32;seed++){@autoreleasepool{
        [events reset];BreachTactics g;CHECK(BreachTacticsInit(&g,&live));g.shotSeed=seed;
        CHECK([events boundsForDoor:0].min.y==0&&!BreachTacticsHasSight(&live,(GridCell){4,20,0},(GridCell){4,19,0}));
        NSDictionary *initial=[events checkpointFor:&g];CHECK(initial);
        CHECK(!BreachTacticsHasSight(&live,(GridCell){4,20,0},(GridCell){5,19,0}));
        GridCell invalid={-1,0,0};CHECK(!BreachSessionMove(events,&g,0,invalid,NULL,NULL)&&[[events checkpointFor:&g] isEqual:initial]);
        NSMutableDictionary *invalidSave=[initial mutableCopy];invalidSave[@"triggers"]=[NSData data];
        CHECK(![events restoreCheckpoint:invalidSave game:&g]&&[[events checkpointFor:&g]isEqual:initial]);
        for(unsigned n=0;n<150&&g.status==BreachTacticsPlaying&&g.heldUnits;n++){
            ReviewOrder o=ReviewChooseGoal(&g,(GridCell){5,21,0});
            if(o.kind==ReviewMove){CHECK(BreachSessionMove(events,&g,o.unit,o.cell,NULL,NULL));++totalMoves;}
            else if(o.kind==ReviewShot){CHECK(BreachTacticsAttack(&g,o.unit,o.target));++shots;}
            else {BreachSessionEndTurn(events,&g,NULL);++turns;}
        }
        if(g.heldUnits)continue;
        WTBox b=[events boundsForDoor:0];
        CHECK(b.min.y==3060&&BreachTacticsHasSight(&live,(GridCell){4,20,0},(GridCell){4,19,0}));
        CHECK(BreachTacticsHasSight(&live,(GridCell){4,20,0},(GridCell){5,19,0}));
        CHECK(!WTMoverTrace(b,(WTPoint){-6000,1000,-7500},(WTPoint){-6000,1000,-9000},(WTPoint){-325,-1000,-325},(WTPoint){325,820,325},NULL));
        for(int i=7;i<=9;i++)CHECK(g.units[i].hp==map.starts[i].hp&&BreachTacticsUnitAt(&g,map.starts[i].cell)==i);
        NSDictionary *after=[events checkpointFor:&g];CHECK(![events restoreCheckpoint:initial game:&g]);
        [events reset];CHECK([events restoreCheckpoint:after game:&g]&&[[events checkpointFor:&g]isEqual:after]&&[events boundsForDoor:0].min.y==3060);
        ++activations;
    }}
    printf("real Cold Return rules: %u/32 pressure crossings, %u moves, %u legal shots, %u enemy turns; 3 identified arrivals; 3060 mm door; transactional saves\n",activations,totalMoves,shots,turns);
    CHECK(activations>=29);return 0;
}}
