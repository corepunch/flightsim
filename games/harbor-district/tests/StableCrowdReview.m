#import "Checks.h"

// Exact existing 210s purposeful-crowd observer, run on the identical
// cooked graph with historical and spatial random identities. No rendering,
// traffic or actor placement changes from CheckPurposefulCrowd.
@interface HWalkNetwork (StableCrowdFixture)
- (simd_float2)point:(int)i;
@end
@interface HWalkAgenda (StableCrowdFixture)
@property(nonatomic,readonly) NSInteger goal,home,work,current,lastNode;
@end
static uint64_t Add(uint64_t hash,uint64_t value) {
    for(int i=0;i<8;i++){hash^=(value>>(i*8))&255;hash*=1099511628211ULL;}
    return hash;
}
static uint64_t CrowdPointDigest(uint64_t hash,simd_float2 p) {
    hash=Add(hash,(uint64_t)(int64_t)llround((double)p.x*1000));
    return Add(hash,(uint64_t)(int64_t)llround((double)p.y*1000));
}
static uint64_t Node(uint64_t hash,HWalkNetwork *network,NSInteger node) {
    if(node<0)return Add(hash,UINT64_MAX);
    return CrowdPointDigest(hash,[network point:(int)node]);
}
static void Observe(LCCityMap *map,BOOL stable) {
    NSMutableDictionary *packed=[map.pedestrianNetwork mutableCopy];
    if(stable)packed[@"randomIdentity"]=@"spatial-mm-v1";else [packed removeObjectForKey:@"randomIdentity"];
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:packed city:map];HCheck(network&&network.logicalCount>200);
    simd_float2 spawn=HTestSurvey().spawn;
    NSMutableArray<HPerson *> *people=[NSMutableArray array];
    [network populate:people near:spawn initial:YES time:0];
    NSUInteger initial=people.count,starts=0;
    for(HPerson *p in people)starts+=simd_distance(p.position,spawn)<50;
    HCheck(initial>=60&&initial<=138&&starts>=20);
    HPerson *focus=[[HPerson alloc]initWithID:@"crowd-review" position:spawn yaw:0 appearance:HCivilianCast()[0]];
    NSUInteger completed=0,steps=0,closePairs=0,blocked=0,typed=0,newVisible=0,cap=0;
    float minimum=INFINITY,travelled=0;NSUInteger recent=0,samples=0;
    NSMutableSet *known=[NSMutableSet set];
    for(HPerson *p in people)[known addObject:p.identifier];
    double activeSeconds=0,signalWait=0,walkingSeconds=0;
    uint64_t digest=1469598103934665603ULL;
    for(int tick=0;tick<2100;tick++){
        float time=tick*.1f;
        focus.position=spawn+(simd_float2){fminf(time*1.35f,160),0};
        if(tick%30==0){
            [network populate:people near:focus.position initial:NO time:time];
            cap=MAX(cap,people.count);
            for(HPerson *p in people)if(![known containsObject:p.identifier]){
                newVisible+=simd_distance(p.position,focus.position)<75.9f;[known addObject:p.identifier];
            }
        }
        for(HPerson *p in people){
            simd_float2 before=p.position;NSUInteger trips=p.agenda.completedTrips;
            [p followObjective:.1f time:time];
            float d=simd_distance(p.position,before);HCheck(d<=.185f);
            travelled+=d;completed+=p.agenda.completedTrips-trips;
            activeSeconds+=.1;
            if(d>.001f)walkingSeconds+=.1;
            if(p.patrol.waiting&&p.patrol.crossing&&![p.patrol.crossing allowsWalkingAt:time])signalWait+=.1;
        }
        if((tick+1)%300==0){
            printf("STABLECROWD %s elapsed %.0fs: %lu completed, %.1fm, %.1f%% walking time, %.1f%% signal wait.\n",
                   stable?"spatial":"legacy",time+.1f,(unsigned long)completed,travelled,
                   100*walkingSeconds/activeSeconds,100*signalWait/activeSeconds);fflush(stdout);
        }
        if(tick%10)continue;
        digest=Add(digest,(uint64_t)tick);
        NSUInteger near=0;
        for(NSUInteger i=0;i<people.count;i++){
            HPerson *p=people[i];HWalkAgenda *a=p.agenda;
            // Do not hash transient node IDs or clothing. Physical origin,
            // actual position, declared destination and completed trips
            // witness the same journey across recooked index layouts.
            digest=Node(digest,network,a.seed);digest=CrowdPointDigest(digest,p.position);
            digest=Node(digest,network,a.goal);digest=Node(digest,network,a.home);
            digest=Node(digest,network,a.work);digest=Node(digest,network,a.current);
            digest=Add(digest,a.destination);digest=Add(digest,a.completedTrips);
            digest=Add(digest,p.patrol.next);digest=Add(digest,(uint64_t)llround(p.speed*1000));
            near+=simd_distance(p.position,focus.position)<50;typed+=a.destination!=HWalkStreet;steps++;
            blocked+=[map blocks:p.position radius:.24f altitude:[map surface:p.position from:nil] travelHeight:nil];
            for(NSUInteger j=0;j<i;j++){
                float gap=simd_distance(p.position,people[j].position);minimum=fminf(gap,minimum);
                closePairs+=gap<.47f;
            }
        }
        if(time>105){recent+=near;samples++;}
    }
    printf("STABLECROWD %s: %lu logical / %lu initial, peak %lu, within50 start %lu / moved %.1f, %lu typed of %lu, %lu completed trips; %.1fm total travel; min gap %.3fm, overlaps %lu, blocked %lu, visible activations %lu, spatial-normalized digest %016llx.\n",
           stable?"spatial":"legacy",(unsigned long)network.logicalCount,(unsigned long)initial,(unsigned long)cap,
           (unsigned long)starts,recent/(float)MAX(1,samples),(unsigned long)typed,(unsigned long)steps,
           (unsigned long)completed,travelled,minimum,(unsigned long)closePairs,(unsigned long)blocked,
           (unsigned long)newVisible,(unsigned long long)digest);fflush(stdout);
    HCheck(!newVisible&&cap<=138&&completed>=10&&typed>steps/2&&travelled>=.5*activeSeconds);
    HCheck(!closePairs&&!blocked);
}
int main(int argc,const char *argv[]) {@autoreleasepool {
    HCheck(argc==1||argc==2);
    LCCityMap *map=HTestCity();HCheck(map.pedestrianNetwork);
    if(argc==1||!strcmp(argv[1],"legacy"))Observe(map,NO);
    if(argc==1||!strcmp(argv[1],"spatial"))Observe(map,YES);
    return 0;
}}
