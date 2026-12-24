// A read-only native host witness: no customer data or device rendering.
#import "Checks.h"
#import "Common.h"
#import <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
static int compareU64(const void *a,const void *b){uint64_t x=*(const uint64_t*)a,y=*(const uint64_t*)b;return (x>y)-(x<y);}
int main(int argc,char **argv){@autoreleasepool {
    if(argc!=4)return 2;
    FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]; simd_float2 stance={atof(argv[2]),atof(argv[3])};
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *gallery=[[WorldScene alloc]initWithParent:scene.rootNode];
    __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:gallery];
    HWorld *w=[session valueForKey:@"game"];if(!session||!w||!w.ambientPopulationEnabled)return 3;
    NSNumber *g=[w.city groundSurfaceAt:stance];if(!g||[w.city blocks:stance radius:.38f altitude:g.floatValue travelHeight:nil])return 4;
    [w.player enter:HActivityOnFoot vehicle:nil at:stance];const double aspect=16./9;const int warm=600,n=15600;
    uint64_t *ns=calloc(n,sizeof(uint64_t));if(!ns)return 5;mach_timebase_info_data_t clock;mach_timebase_info(&clock);
    double sum=0;uint64_t peds=0,cars=0;unsigned periods=0;
    for(int k=0;k<warm+n;k++){
        uint64_t t=mach_continuous_time();
        @autoreleasepool{[w tick:(HarborInput){0} dt:1.f/60 aspect:aspect];}
        uint64_t dt=mach_continuous_time()-t;
        if(k>=warm){ns[k-warm]=dt;sum+=dt;
            if((k-warm)%60==0){peds+=w.npcs.count;cars+=w.cars.count;periods++;}}
    }
    qsort(ns,n,sizeof *ns,compareU64);double ms=(double)clock.numer/clock.denom/1.e6;
    NSInteger board=-1,alight=-1;
    if([w respondsToSelector:NSSelectorFromString(@"transitBoardedCount")]){board=[[w valueForKey:@"transitBoardedCount"] integerValue];alight=[[w valueForKey:@"transitAlightedCount"] integerValue];}
    struct rusage ru;getrusage(RUSAGE_SELF,&ru);
    printf("HOST_TICK {\"ticks\":%d,\"warm\":%d,\"elapsed_game_s\":%.3f,\"x\":%.3f,\"z\":%.3f,\"p50_ms\":%.4f,\"p95_ms\":%.4f,\"p99_ms\":%.4f,\"mean_ms\":%.4f,\"pedestrians\":%.2f,\"vehicles\":%.2f,\"maxrss_mib\":%.1f,\"board\":%ld,\"alight\":%ld}\n",n,warm,(double)w.elapsed,stance.x,stance.y,ns[n/2]*ms,ns[n*95/100]*ms,ns[n*99/100]*ms,sum/n*ms,(double)peds/periods,(double)cars/periods,ru.ru_maxrss/(1024.*1024.),(long)board,(long)alight);
    free(ns);return 0;
}}