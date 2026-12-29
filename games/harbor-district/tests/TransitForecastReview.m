#import "Checks.h"
// Differential prediction on the actual cooked buses and real signal stops.
// A separately sampled native vehicle controller is the reference. This
// test does not advance traffic to a desired phase or create a passenger.
static float StepForecast(id<HCity> city,NSInteger flow,NSArray<NSValue *> *route,float *stations,NSArray *gates,float begin,float span,float lead,float speed,float t) {
    float lap=stations[route.count-1],prev=0,dt=0;
    NSMutableArray *sequence=[NSMutableArray array];
    for(NSDictionary *g in gates){
        float at=[g[@"at"] floatValue],d=fmodf(at-begin-lead+2*lap,lap);
        if(d>span)continue;
        [sequence addObject:@[@(d),@(at)]];
    }
    [sequence sortUsingComparator:^NSComparisonResult(NSArray *a,NSArray *b){return [a[0] compare:b[0]];}];
    for(NSArray *g in sequence){
        float d=[g[0] floatValue],at=[g[1] floatValue];dt+=(d-prev)/speed;
        // Put a *query*, not an actual vehicle, exactly at the real stop.
        // The signed 5 cm gap and zero speed distinguish a green from amber.
        NSUInteger ix=0;while(ix+1<route.count&&stations[ix+1]<at-.05f)ix++;
        int it=0;while(it++<1800){
            NSNumber *limit=[city signalLimitForFlow:flow segment:ix frontOffset:at-.05f-stations[ix] speed:0 time:t+dt];
            if(!limit||limit.floatValue>.01f)break;
            dt+=.1f;
        }
        HCheck(it<1800);prev=d;
    }
    return dt+(span-prev)/speed;
}
int main(int argc,char **argv){@autoreleasepool {
    LCCityMap *city=HTestCity();HCheck([city respondsToSelector:@selector(forecastTravelForFlow:fromStation:distance:frontLead:cruise:time:)]);
    NSDictionary *routeData=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[city.directory URLByAppendingPathComponent:@"routes.json"]] options:0 error:NULL];
    NSArray *services=[(id<HCity>)city busServices];HCheck(services.count==[routeData[@"busServices"] count]);
    NSUInteger checked=0,wrapped=0,held=0;float maxErr=0;
    for(NSInteger n=0;n<(NSInteger)[routeData[@"busServices"] count];n++) {
        NSDictionary *line=routeData[@"busServices"][n];NSInteger flow=[services[n][@"flow"] integerValue];
        NSArray<NSValue *> *path=[city flowPoints:flow];HCheck(path.count==[line[@"points"] count]);
        NSMutableData *ss=[NSMutableData dataWithLength:path.count*sizeof(float)];float *station=ss.mutableBytes;
        for(NSUInteger i=1;i<path.count;i++)station[i]=station[i-1]+simd_distance(HVec(path[i]),HVec(path[i-1]));
        float lap=station[path.count-1];NSMutableArray *gates=[NSMutableArray array];for(NSDictionary *sig in routeData[@"signals"])
            for(NSDictionary *g in sig[@"stops"])if([g[@"flow"] integerValue]==flow)[gates addObject:g];
        HCheck(gates.count>0);
        // Probe starts around actual gates, both early and late signal phases,
        // and a circulated route seam. No gate ID or favored city block.
        for(NSUInteger k=0;k<=gates.count;k++)for(int phase=0;phase<5;phase++) {
            float lead=4.5f+.5f*(k%4),span=k==gates.count?320:100+(k%4)*43;
            float begin=k==gates.count?lap-35.f:fmodf([gates[k][@"at"] floatValue]+lap-40.f,lap);
            float speed=[line[@"speed"] floatValue],t=7.1f+phase*23.35f;
            float ref=StepForecast(city,flow,path,station,gates,begin,span,lead,speed,t);
            float value=[city forecastTravelForFlow:flow fromStation:begin distance:span frontLead:lead cruise:speed time:t];
            HCheck(isfinite(value)&&value>=span/speed-.01f);
            float diff=fabsf(ref-value);maxErr=fmaxf(maxErr,diff);
            // Discrete reference rounds a release up to 100ms per signal.
            HCheck(diff<.12f*(gates.count+1));checked++;wrapped+=begin+span>lap;held+=value>span/speed+1;
        }
    }
    HCheck(checked&&wrapped&&held);
    NSUInteger legal=0,delayed=0;
    for(NSInteger i=0;i<city.walkCount;i++){
        id<HSignal> s=[city crossing:i];if(!s)continue;
        HCheck([s respondsToSelector:@selector(nextWalkingTimeAt:)]);
        for(int p=0;p<12;p++) {
            float t=1.03f+p*8.351f,sampled=t;
            while(sampled-t<180.f&&![s allowsWalkingAt:sampled])sampled+=.0625f;
            float next=[s nextWalkingTimeAt:t];
            HCheck(next>=t&&[s allowsWalkingAt:next]&&fabsf(sampled-next)<=.065f);
            if([s allowsWalkingAt:t]){HCheck(next==t);legal++;}else delayed++;
        }
    }
    HCheck(legal>0&&delayed>0);
    printf("Actual pedestrian signal control differential: %lu immediate + %lu delayed entries, all within a 1/16 s independent step.\n",(unsigned long)legal,(unsigned long)delayed);
    printf("Native signal ETA: %lu real bus-route legs, %lu wrapping, %lu truly delayed; max analytic vs independently sampled traffic-controller delta %.3fs.\n",(unsigned long)checked,(unsigned long)wrapped,(unsigned long)held,maxErr);return 0;
}}
