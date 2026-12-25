#import "../game/BreachWorldEvents.h"
#import "PerihelionPlayPolicy.h"
#import "WorldEventsBoard.h"
#include <stdio.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);return 1;}}while(0)
static NSDictionary *Read(const char *file){return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(file)] options:0 error:NULL];}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==3);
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
        CHECK(!WTMoverTrace(b,(WTPoint){-6000,1000,-7500},(WTPoint){-6000,1000,-9000},(WTPoint){-325,-1000,-325},(WTPoint){325,820,325},NULL));
        for(int i=7;i<=9;i++)CHECK(g.units[i].hp==map.starts[i].hp&&BreachTacticsUnitAt(&g,map.starts[i].cell)==i);
        NSDictionary *after=[events checkpointFor:&g];CHECK(![events restoreCheckpoint:initial game:&g]);
        [events reset];CHECK([events restoreCheckpoint:after game:&g]&&[[events checkpointFor:&g]isEqual:after]&&[events boundsForDoor:0].min.y==3060);
        ++activations;
    }}
    printf("real Cold Return rules: %u/32 pressure crossings, %u moves, %u legal shots, %u enemy turns; 3 identified arrivals; 3060 mm door; transactional saves\n",activations,totalMoves,shots,turns);
    CHECK(activations>=29);return 0;
}}
