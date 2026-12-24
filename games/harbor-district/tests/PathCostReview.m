#import "Checks.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

// Native test-only observation of the complete route builder around the
// exact existing method, including collision proof and lane fallback.
// This same review runs against previous and candidate sources on one map.
typedef NSArray *(*RouteIMP)(id,SEL,int,int,NSMutableDictionary *,NSMutableDictionary *,simd_int2);
static RouteIMP original;
static NSMutableData *durations;
static uint64_t digest=14695981039346656037ull;
static NSUInteger failures=0;
static void Mix(uint32_t v){digest^=v;digest*=1099511628211ull;}
static NSArray *Observe(id self,SEL cmd,int from,int goal,NSMutableDictionary *gates,NSMutableDictionary *nodes,simd_int2 avoid){
    double start=CACurrentMediaTime();NSArray *path=original(self,cmd,from,goal,gates,nodes,avoid);double ms=(CACurrentMediaTime()-start)*1000;
    [durations appendBytes:&ms length:sizeof(ms)];failures+=!path;
    Mix((uint32_t)from);Mix((uint32_t)goal);Mix((uint32_t)avoid.x);Mix((uint32_t)avoid.y);Mix((uint32_t)path.count);
    for(NSValue *row in path){simd_float2 p=HVec(row);uint32_t v[2];memcpy(v,&p,sizeof(v));Mix(v[0]);Mix(v[1]);}
    return path;
}
static int Compare(const void *a,const void *b){double x=*(const double *)a,y=*(const double *)b;return x<y?-1:x>y?1:0;}
int main(void){@autoreleasepool{
    LCCityMap *map=HTestCity();HCheck(map.pedestrianNetwork);
    durations=[NSMutableData data];SEL sel=@selector(path:to:gates:nodesAt:avoid:);
    Method method=class_getInstanceMethod(HWalkNetwork.class,sel);HCheck(method);
    original=(RouteIMP)method_setImplementation(method,(IMP)Observe);
    HWalkNetwork *net=[[HWalkNetwork alloc]initWithData:map.pedestrianNetwork city:map];HCheck(net);
    simd_float2 spawn=HTestSurvey().spawn;NSMutableArray<HPerson *> *people=[NSMutableArray array];
    [net populate:people near:spawn initial:YES time:0];NSUInteger completed=0,peak=people.count;float travel=0;
    for(int tick=0;tick<2100;tick++) @autoreleasepool {
        float time=tick*.1f;simd_float2 focus=spawn+(simd_float2){fminf(time*1.35f,160),0};
        if(tick%30==0){[net populate:people near:focus initial:NO time:time];peak=MAX(peak,people.count);}
        for(HPerson *person in people){simd_float2 before=person.position;NSUInteger trips=person.agenda.completedTrips;[person followObjective:.1f time:time];travel+=simd_distance(before,person.position);completed+=person.agenda.completedTrips-trips;}
    }
    method_setImplementation(method,(IMP)original);
    NSUInteger n=durations.length/sizeof(double);HCheck(n>100&&completed>=10);double *ms=durations.mutableBytes;double sum=0;for(NSUInteger i=0;i<n;i++)sum+=ms[i];qsort(ms,n,sizeof(*ms),Compare);
    printf("ROUTE PROFILE: calls=%lu failures=%lu trips=%lu peak=%lu travel=%.3f digest=%016llx avg_ms=%.4f p95_ms=%.4f p99_ms=%.4f max_ms=%.4f\n",(unsigned long)n,(unsigned long)failures,(unsigned long)completed,(unsigned long)peak,travel,(unsigned long long)digest,sum/n,ms[(n-1)*95/100],ms[(n-1)*99/100],ms[n-1]);
    return 0;
}}
