// Original shipping actors, agendas, civic services and cars at each unselected occupied tile. Observer only.
#import "Checks.h"
#import "Common.h"
#import <Foundation/Foundation.h>
#include <math.h>
#include <stdio.h>
#include <stdint.h>
@interface HWalkNetwork (PlanningInputs)
- (simd_float2)point:(int)node;
@end
// Fixed-width little-endian records on the native arm64 host. Emitted per tile
// so authoring can estimate persistence rather than rewarding one busy frame.
typedef struct {uint32_t a,b;uint16_t close,near,medium,seen,oldClose,oldNear;} Pair;
typedef struct {uint32_t seed;uint8_t look,entry;uint16_t pad;} Vote;
static void Count(NSMutableDictionary *records,NSArray<HPerson*> *people,simd_float2 center) {
    enum {Max=256};uint32_t seeds[Max];simd_float2 points[Max];__unsafe_unretained NSString *looks[Max];int n=0;
    for(HPerson *p in people)if(p.activity==HActivityOnFoot&&p.agenda&&p.agenda.seed>=0&&simd_distance_squared(p.position,center)<=95.f*95.f){HCheck(n<Max);seeds[n]=(uint32_t)p.agenda.seed;looks[n]=p.appearance;points[n++]=p.position;}
    for(int i=0;i<n;++i)for(int j=0;j<i;++j){float d=simd_distance_squared(points[i],points[j]);if(d>=18.f*18.f)continue;
        uint32_t a=MIN(seeds[i],seeds[j]),b=MAX(seeds[i],seeds[j]);NSNumber *key=@(((uint64_t)a<<32)|b);NSMutableData *rec=records[key];
        if(!rec){Pair pair={a,b};records[key]=rec=[NSMutableData dataWithBytes:&pair length:sizeof(pair)];}
        Pair *p=rec.mutableBytes;p->close+=d<6.f*6.f;p->near+=d<9.f*9.f;p->medium+=d<14.f*14.f;p->seen++;if([looks[i] isEqualToString:looks[j]]){p->oldClose+=d<36.f;p->oldNear+=d<81.f;}
    }
}
static void Sample(LCCityMap *city,NSDictionary *graph,int tile,simd_float2 center,const char *folder) {
    FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:NSProcessInfo.processInfo.environment[@"HARBOR_TEST_MAP"] isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];__attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    HWorld *world=[session valueForKey:@"game"];HCheck(world&&world.ambientPopulationEnabled&&[world.serviceResponseReview[@"enabled"] boolValue]);world.checkpointingEnabled=NO;
    [world.player enter:HActivityOnFoot vehicle:nil at:center];NSMutableDictionary *records=[NSMutableDictionary dictionary];NSMutableSet *introduced=[NSMutableSet set];NSMutableData *votes=[NSMutableData data];NSArray *palette=HCivilianCast();
    NSUInteger peak=0;int samples=0;const float dt=1.f/30;BOOL settled=YES;
    for(int i=1;i<=120*30;i++)@autoreleasepool{
        [world tick:(HarborInput){0} dt:dt aspect:16.f/9];
        if(i%60&&i!=1)continue;
        NSArray<HPerson*> *people=world.npcs;
        for(HPerson *p in people){if(p.activity!=HActivityOnFoot||!p.agenda||p.agenda.seed<0||simd_distance_squared(p.position,center)>95*95)continue;NSNumber *seed=@(p.agenda.seed);if([introduced containsObject:seed])continue;[introduced addObject:seed];NSUInteger k=[palette indexOfObject:p.appearance];HCheck(k!=NSNotFound&&k<16);Vote v={seed.unsignedIntValue,(uint8_t)k,(uint8_t)(i==1),0};[votes appendBytes:&v length:sizeof(v)];}
        Count(records,people,center);samples++;peak=MAX(peak,people.count);
    }
    char path[PATH_MAX];snprintf(path,sizeof(path),"%s/%04d.pairs",folder,tile);FILE *f=fopen(path,"wb");HCheck(f);for(NSMutableData *rec in records.allValues)HCheck(fwrite(rec.bytes,rec.length,1,f)==1);HCheck(fclose(f)==0);
    snprintf(path,sizeof(path),"%s/%04d.votes",folder,tile);HCheck([votes writeToFile:@(path) atomically:YES]);
    printf("COHORT %d %.3f %.3f settled=%d %lu original admissions %lu joint neighbors samples=%d peak=%lu\n",tile,center.x,center.y,settled,(unsigned long)introduced.count,(unsigned long)records.count,samples,(unsigned long)peak);fflush(stdout);
}
int main(int argc,const char *argv[]){@autoreleasepool{HCheck(argc==4);int shard=atoi(argv[2]),shards=atoi(argv[3]);HCheck(shard>=0&&shard<shards&&shards<=18);
    LCCityMap *city=HTestCity();NSDictionary *g=city.pedestrianNetwork;HCheck(g&&!g[@"wardrobe"]);HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:g city:city];NSArray<NSNumber*> *seeds=[network valueForKey:@"seeds"];HCheck(seeds.count==network.logicalCount);NSMutableDictionary *tiles=[NSMutableDictionary dictionary];
    for(NSNumber *seed in seeds){simd_float2 p=[network point:seed.intValue];const float c=.8660254038f,s=.5f,cell=125.f;float u=c*p.x+s*p.y-37.f,v=-s*p.x+c*p.y+29.f;
      int x=floorf(u/cell),z=floorf(v/cell);NSNumber *idx=@((z+100)*256+x+100);u=(x+.5f)*cell+37.f;v=(z+.5f)*cell-29.f;simd_float2 mid={c*u-s*v,s*u+c*v};float d=simd_distance_squared(mid,p);if([city blocks:p radius:.38f altitude:[city surface:p from:nil] travelHeight:nil])continue;NSArray *old=tiles[idx];if(!old||d<[old[1] floatValue])tiles[idx]=@[seed,@(d)];}
    NSArray *keys=[tiles.allKeys sortedArrayUsingSelector:@selector(compare:)];printf("COHORT_LAYOUT %lu occupied source cells %lu original logical origins, 125m independent rotated/staggered lattice, native 30Hz original HSession and actual dynamic vehicles/civic.\n",(unsigned long)keys.count,(unsigned long)seeds.count);
    for(int i=shard;i<keys.count;i+=shards)@autoreleasepool{int seed=[tiles[keys[i]][0] intValue];Sample(city,g,i,[network point:seed],argv[1]);}return 0;}}
