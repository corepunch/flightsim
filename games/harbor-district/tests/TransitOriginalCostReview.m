#import "Checks.h"
#import <QuartzCore/QuartzCore.h>
#include <stdlib.h>

// Observe paired CPU simulation costs on the original campaign. Numbers exclude
// artwork upload/render; actual Metal street photographs are checked separately.
// Only the observer and optional passenger feature differ. No bus/person motion
// or stop timing can be manipulated by this executable.
static int Asc(const void *a,const void *b) {
    double x=*(const double*)a,y=*(const double*)b;return (x>y)-(x<y);
}
static double Tick(HWorld *w) {
    double t=CACurrentMediaTime();
    [w tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
    return 1000.*(CACurrentMediaTime()-t);
}
static void Pair(NSString *site,simd_float2 stance) {
    HWorld *worlds[2]={HTestWorld(),HTestWorld()};
    enum {Warmup=180, N=30*90};
    double elapsed[2][N],total[2]={0};
    for(int k=0;k<2;k++){
        HWorld *w=worlds[k];HCheck(w.ambientPopulationEnabled&&w.city);
        NSNumber *g=[w.city groundSurfaceAt:stance];
        HCheck(g&&![w.city blocks:stance radius:.38f altitude:g.floatValue travelHeight:nil]);
        w.checkpointingEnabled=NO;w.transitReviewSamplingEnabled=NO;
        w.transitPassengerPilotEnabled=k;w.transitSchedulePilotEnabled=k;w.transitBendConnectorsEnabled=k;
        [w.player enter:HActivityOnFoot vehicle:nil at:stance];
    }
    for(int i=0;i<Warmup+N;i++) @autoreleasepool {
        for(int p=0;p<2;p++){int k=(i+p)&1;double ms=Tick(worlds[k]);if(i>=Warmup){elapsed[k][i-Warmup]=ms;total[k]+=ms;}}
    }
    for(int k=0;k<2;k++){qsort(elapsed[k],N,sizeof(double),Asc);
        printf("TRANSITCOST %s %s paired-normal %.1fs steady, mean=%.3fms median=%.3fms p95=%.3fms p99=%.3fms cars=%lu npcs=%lu boarded=%lu alighted=%lu\n",
            site.UTF8String,k?"passengers":"control",N/30.,total[k]/N,elapsed[k][N/2],elapsed[k][95*N/100],elapsed[k][99*N/100],
            (unsigned long)worlds[k].cars.count,(unsigned long)worlds[k].npcs.count,(unsigned long)worlds[k].transitBoardedCount,(unsigned long)worlds[k].transitAlightedCount);
    }
    HCheck(fabsf(worlds[0].elapsed-worlds[1].elapsed)<.001f);
}
int main(void) {@autoreleasepool {
    Pair(@"central",HTestSurvey().spawn);
    Pair(@"east-served-curb",LC2(839.760f,-270.f));return 0;
}}

