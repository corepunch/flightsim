// Hosted native-only: actual depot, IBSP collision provider, four real rig factories.
// Probe with isolated copies; Dead Freight still ships Sentries/Skitter only.
#import <AppKit/AppKit.h>
#import "Shared.h"
#import "../cgame/BreachDepot.h"
#import "../cgame/BreachEnemyArt.h"
#import "../cgame/BreachMonster.h"
#define CHECK(v) do { if(!(v)) {fprintf(stderr,"footprints: %s (%d)\n",#v,__LINE__);return 1;} } while(0)
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    BreachBoardStorage storage;BreachTacticsMap shipped={0};
    __attribute__((objc_precise_lifetime)) BreachDepot *depot=[[BreachDepot alloc] initWithLevelIdentifier:@"freight-transfer" map:&shipped storage:&storage];
    CHECK(depot && shipped.hullBlocked && depot.collision);
    BreachEnemyArt *art=[BreachEnemyArt new];
    for(int role=0;role<BreachRoleCount;role++) {
        int n=BreachRoles[role].side;if(n==1)continue;
        BreachTacticsMap m=shipped;m.unitCount=2;m.heldUnits=0;m.destinationCount=0;m.corporal=0;
        m.starts[1]=(BreachTacticsUnit){.hp=5,.enemy=true,.role=(uint8_t)role};
        BreachTactics game;int fit=0,moved=0,doesNotFit=0;GridCell pose={0};
        for(int z=0;z<m.height;z++)for(int x=0;x<m.width;x++) {
            GridCell a={x,z,0};m.starts[1].cell=a;
            if(BreachTacticsTileAt(&m,a)!=BreachTacticsFloor)continue;
            if(!BreachTacticsInit(&game,&m)){doesNotFit++;continue;}
            fit++;
            for(int d=GridNorth;d<=GridNorthWest;d++)if(d!=GridUp && d!=GridDown){
                GridCell off=GridSteps[d],b={x+off.x,z+off.z,0};
                if(BreachTacticsCanStep(&game,1,a,b)){pose=a;moved++;}
            }
        }
        CHECK(fit&&moved&&doesNotFit);
        m.starts[1].cell=pose;CHECK(BreachTacticsInit(&game,&m));
        NSString *key=@(BreachRoles[role].rig);
        CHECK(![art actorForRole:key footprintSide:1]);
        BreachMonster *unit=(BreachMonster *)[art actorForRole:key footprintSide:(NSUInteger)n];
        CHECK(unit.node&&unit.aimNode);
        simd_float3 at=BreachActorCenter(&m,pose,n,0);
        for(int k=0;k<8;k++){
            [unit poseX:at.x z:at.z angle:k*M_PI_4 moving:NO attack:NO dt:1./30.];
            simd_float3 p=unit.node.simdPosition;
            CHECK(fabsf(at.x-p.x)<.001f&&fabsf(at.z-p.z)<.001f);
        }
        printf("%s %dx%d: %d clear placements, %d rejected floor anchors, %d legal directed steps; eight native turn headings\n",
               BreachRoles[role].key,n,n,fit,doesNotFit,moved);
    }
    return 0;
 }
}
