#import "Checks.h"
#include <stdio.h>
#include <stdlib.h>

// Authoring probe only. It queries the original planner without inserting a
// person into HWorld. These unobstructed intended paths are not live traffic,
// an acceptance test, or evidence that two real residents actually met.
@interface HWalkNetwork (RouteFootprints)
- (NSArray<NSNumber *> *)offlineLogicalOrigins;
- (simd_float2)point:(int)i;
- (uint32_t)randomIdentityForSeed:(NSInteger)seed;
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed;
- (BOOL)route:(HWalkAgenda *)a person:(HPerson *)p time:(float)t focus:(const simd_float2 *)focus;
@end
@interface HWalkAgenda (RouteFootprints)
- (void)setSeed:(NSInteger)seed;
@property(nonatomic,weak) HWalkNetwork *network;
@property(nonatomic) NSInteger current,goal,home,work,lastNode,retreat;
@end
static uint32_t Draw(uint32_t x){x^=x>>16;x*=0x7feb352du;x^=x>>15;x*=0x846ca68bu;return x^(x>>16);}
static NSNumber *Cell(int x,int y){return @(((uint64_t)(uint32_t)x<<32)|(uint32_t)y);}
static simd_float2 Nearest(NSDictionary *cells,HWalkNetwork *net,simd_float2 t){
    simd_float2 result={NAN,NAN};float best=40*40;
    simd_int2 q={(int)floorf(t.x/48),(int)floorf(t.y/48)};
    for(int x=q.x-1;x<=q.x+1;x++)for(int y=q.y-1;y<=q.y+1;y++)for(NSNumber *k in cells[Cell(x,y)]){
        simd_float2 p=[net point:k.intValue];float d=simd_distance_squared(t,p);
        if(d<best){best=d;result=p;}
    }
    return result;
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==4);int scenario=atoi(argv[1]),shard=atoi(argv[2]);HCheck(scenario>=0&&scenario<5&&shard>=0&&shard<3);
    FILE *f=fopen(argv[3],"wb");HCheck(f);
    LCCityMap *city=HTestCity();HWalkNetwork *net=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];HCheck(net);
    NSArray<NSNumber *> *origins=[net offlineLogicalOrigins];HCheck(origins.count==net.logicalCount&&origins.count==24893);
    NSMutableDictionary *cells=[NSMutableDictionary dictionary];
    for(NSNumber *seed in origins){simd_float2 p=[net point:seed.intValue];NSNumber *k=Cell((int)floorf(p.x/48),(int)floorf(p.y/48));
        if(!cells[k])cells[k]=[NSMutableArray array];[cells[k] addObject:seed];}
    uint32_t ok=0,beyond=0,trips=0,all=0;
    for(NSUInteger i=shard;i<origins.count;i+=3)@autoreleasepool{
        int node=origins[i].intValue;simd_float2 p=[net point:node];uint32_t identity=[net randomIdentityForSeed:node],mix=Draw(identity);
        HWalkAgenda *a=[HWalkAgenda new];[a setSeed:node];a.network=net;a.retreat=-1;a.current=a.lastNode=node;a.goal=a.home=a.work=-1;
        HPerson *person=[[HPerson alloc]initWithID:[NSString stringWithFormat:@"proposal-%d",node] position:p yaw:0 appearance:@"player"];person.agenda=a;
        simd_float2 aim=p;BOOL usable=YES;
        // No camera or acceptance scene coordinates. These are counterfactual
        // lawful arrivals from the four sides, grounded on the nearest original
        // footway. Use the real neighborhood-conditioned route routine.
        if(scenario){simd_float2 dirs[]={{1,0},{0,1},{-1,0},{0,-1}};
            aim=Nearest(cells,net,p+dirs[scenario-1]*105);float r=simd_distance(p,aim);usable=isfinite(r)&&r>=70&&r<=148;
        }else {a.home=[net choose:HWalkHome from:node seed:mix];a.work=[net choose:HWalkWork from:node seed:Draw(identity+41u)];}
        float start=scenario?6.f+3.f*((scenario-1)*7):0;
        BOOL legal=usable&&[net route:a person:person time:start focus:scenario?&aim:NULL]&&person.patrol.route.count>=2;
        uint32_t key=(uint32_t)node;HCheck(fwrite(&key,4,1,f)==1);
        // 2m quantization is only an offline outfit-cost feature; gameplay and
        // acceptance positions are always original floating-point positions.
        int16_t xy[31][2];for(int t=0;t<31;t++)xy[t][0]=xy[t][1]=INT16_MIN;
        if(legal){
            ++ok;if(a.home<0)a.home=[net choose:HWalkHome from:node seed:mix];
            if(a.work<0)a.work=[net choose:HWalkWork from:node seed:Draw(identity+41u)];
            person.yaw=HBearing(HVec(person.patrol.route[1])-person.position);
            for(int j=0;j<=720;j++){
                if(j%24==0){xy[j/24][0]=(int16_t)lroundf(person.position.x*.5f);xy[j/24][1]=(int16_t)lroundf(person.position.y*.5f);}
                if(j<720)[a follow:person dt:.25f time:start+j*.25f];
            }
            trips+=(uint32_t)a.completedTrips;beyond+=simd_distance(person.position,p)>44;
        }
        HCheck(fwrite(xy,sizeof(xy),1,f)==1);all++;
    }
    HCheck(!ferror(f));HCheck(fclose(f)==0);
    printf("PLANNER ONLY travel scenario=%d shard=%d recorded=%u fitted=%u missing=%u endBeyond44m=%u completedPlannerLegs=%u; free route and real signal stops, no claim of an actual crowd meeting.\n",scenario,shard,all,ok,all-ok,beyond,trips);
    return 0;
}}
