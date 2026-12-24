// Prove that inspecting the static catalogue neither initializes simulation nor
// changes a resident's address, actual route, offer, or cohort after a cold start.
#import "Checks.h"
#import "Common.h"
@interface HWalkAgenda (PassiveForecastRead)
@property(nonatomic,readonly) NSInteger goal,home,work,current,lastNode,commutePhase;
@property(nonatomic,readonly) NSNumber *farStation;
@end
static NSArray *People(HWorld *w) {
    NSMutableArray *out=[NSMutableArray array];
    for(HPerson *p in w.npcs) {
        HWalkAgenda *a=p.agenda;simd_float2 x=p.position;
        [out addObject:@[p.identifier,p.appearance?:@"",@(x.x),@(x.y),@(p.yaw),@(p.speed),@(p.activity),
            @(a?a.seed:-1),@(a?a.home:-1),@(a?a.work:-1),@(a?a.current:-1),@(a?a.goal:-1),
            @(a?a.lastNode:-1),@(a?a.commutePhase:-1),@(p.patrol?p.patrol.next:-1)]];
    }
    return out;
}
static NSArray *Fleet(HWorld *w) {
    NSMutableArray *out=[NSMutableArray array];
    for(HCar *c in w.cars){simd_float2 x=c.position;
        [out addObject:@[c.identifier,@(x.x),@(x.y),@(c.yaw),@(c.speed),c.flow?:@(-1),
          @(c.patrol?c.patrol.next:-1),@(c.bus?c.bus.next:-1),@(c.bus?c.bus.opening:0),@(c.bus?c.bus.dwell:0)]];
    }return out;
}
int main(int argc,char **argv){@autoreleasepool{
    HCheck(argc==4);FSSetGame(@"HarborDistrict");BOOL observe=atoi(argv[2])!=0;
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSError *err=nil;
    HWorld *w=[[HWorld alloc]initWithDirectory:map content:nil deferTraffic:YES error:&err];HCheck(w&&!err&&w.ambientPopulationEnabled);
    if(w.city.serviceBays.count)[w enableServiceResponsePilot];HCheck([w startTraffic:&err]&&!err);
    HWalkNetwork *net=[w valueForKey:@"walkNetwork"];NSArray *initial=People(w),*cars=Fleet(w);
    HCheck(![w valueForKey:@"transitLegs"]&&![w valueForKey:@"scheduledCoaches"]);
    if(observe){(void)w.transitBoardableLegs;HCheck(![w valueForKey:@"transitLegs"]&&
        ![net valueForKey:@"publishedTransitLegs"]&&![net valueForKey:@"commuterLines"]&&
        [initial isEqual:People(w)]&&[cars isEqual:Fleet(w)]);}
    HCheck([w startScheduledPassengers]);HCheck(![w startScheduledPassengers]);
    NSArray *catalog=[net valueForKey:@"publishedTransitLegs"],*lines=[net valueForKey:@"commuterLines"];
    HCheck(catalog.count&&lines.count&&[initial isEqual:People(w)]&&[cars isEqual:Fleet(w)]);
    if(observe){HCheck(w.transitBoardableLegs.count&&catalog==[net valueForKey:@"publishedTransitLegs"]&&
        lines==[net valueForKey:@"commuterLines"]);}
    [w.player enter:HActivityOnFoot vehicle:nil at:(simd_float2){841,-108.222f}];w.checkpointingEnabled=NO;
    NSMutableArray *shots=[NSMutableArray array];NSMutableDictionary *addresses=[NSMutableDictionary dictionary];
    for(int f=0;f<=240*60;f++)@autoreleasepool{
        if(f) [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        HCheck(!w.transitPilotFault);
        if(observe&&f%300==0){NSArray *prev=People(w);HCheck(w.transitBoardableLegs.count&&[prev isEqual:People(w)]&&lines==[net valueForKey:@"commuterLines"]);}
        if(f%300==0){NSArray *persons=People(w);
            // These are optional public-place approaches, not people making a
            // real commute to an existing home/work address. Two distant
            // visitors cannot become twelve because a stem is not a curb pad.
            NSCountedSet *casual=[NSCountedSet set];
            for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&p.agenda.farStation){
                HCheck(p.agenda.destination==HWalkTransit&&p.agenda.commutePhase==0);
                NSNumber *origin=p.agenda.farStation;[casual addObject:origin];
                HCheck([casual countForObject:origin]<=1u+([net reservePadAtStop:origin]!=nil));
            }
            for(HPerson *p in w.npcs)if(p.agenda&&p.agenda.home>=0&&p.agenda.work>=0){
                NSArray *pair=@[@(p.agenda.home),@(p.agenda.work)];HCheck(!addresses[p.identifier]||[addresses[p.identifier]isEqual:pair]);addresses[p.identifier]=pair;
            }
            [shots addObject:@[@(f),persons,Fleet(w),@(w.transitBoardedCount),@(w.transitAlightedCount),w.transitPilotResident?:@""]];
        }
    }
    NSData *report=[NSJSONSerialization dataWithJSONObject:@{@"frames":shots,@"addresses":addresses}
          options:NSJSONWritingSortedKeys error:&err];HCheck(report&&!err&&[report writeToFile:@(argv[3]) atomically:YES]);
    printf("ACTUAL INITIALIZATION reader%d samples%lu stable-addresses%lu routes%lu signed-commutes%lu original-cars%lu original-people%lu boarded/alighted%lu/%lu\n",
       observe,(unsigned long)shots.count,(unsigned long)addresses.count,(unsigned long)catalog.count,(unsigned long)lines.count,
       (unsigned long)cars.count,(unsigned long)initial.count,(unsigned long)w.transitBoardedCount,(unsigned long)w.transitAlightedCount);return 0;
}}
