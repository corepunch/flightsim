// CPU-only review of the production route decoder, one cooked city and the
// same immutable public API. The initial resident measurement is after the
// parser's autorelease pool drains, before independently reopening raw JSON.
#import "../src/City.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <mach/mach_time.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static uint64_t Hash(uint64_t h,const void *bytes,NSUInteger n) {
    const uint8_t *p=bytes;for(NSUInteger i=0;i<n;++i)h=(h^p[i])*UINT64_C(1099511628211);return h;
}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof(n));}
static uint64_t Float(uint64_t h,float n){return Hash(h,&n,sizeof(n));}
static uint64_t Vector(uint64_t h,simd_float2 p){return Hash(h,&p,sizeof(p));}
static uint64_t Data(uint64_t h,NSData *d){h=Value(h,d!=nil);return Hash(Value(h,d.length),d.bytes,d.length);}
static double Now(void){mach_timebase_info_data_t rate;mach_timebase_info(&rate);return mach_absolute_time()*(double)rate.numer/rate.denom*1e-9;}
static void Memory(const char *label) {
    task_vm_info_data_t info={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};malloc_zone_statistics(NULL,&stats);
    printf("%s footprint=%llu resident=%llu malloc-in-use=%zu malloc-reserved=%zu malloc-live-blocks=%u\n",label,
        (unsigned long long)info.phys_footprint,(unsigned long long)info.resident_size,stats.size_in_use,stats.size_allocated,stats.blocks_in_use);
}
static uint64_t CheckPath(uint64_t h,NSArray<NSValue *> *path,NSArray *source) {
    CHECK(path.count==source.count);h=Value(h,path.count);
    for(NSUInteger i=0;i<path.count;i++)@autoreleasepool{
        simd_float2 p=HRoutePointAt(path,i),q;CHECK(LCJSONPoint(source[i],&q)&&simd_all(p==q));
        CHECK(simd_all(HVec(path[i])==p));h=Vector(h,p);
    }
    return h;
}
static void CheckPointPathContract(void) {
    HRoutePoint points[]={{-123.25f,19.5f},{0.f,-51.125f},{-123.25f,19.5f}};
    NSMutableData *source=[NSMutableData dataWithBytes:points length:sizeof(points)];
    HRoutePointPath *path=[[HRoutePointPath alloc]initWithPointData:source];CHECK(path&&path.count==3);
    memset(source.mutableBytes,0,source.length); // the survey snapshot owns its immutable bytes
    CHECK(path.pointStorage.length==sizeof(points)&&memcmp(path.pointStorage.bytes,points,sizeof(points))==0&&NSEqualRanges(path.pointRange,NSMakeRange(0,3)));
    HRoutePointPath *slice=[[HRoutePointPath alloc]initWithPointStorage:path.pointStorage range:NSMakeRange(1,2)];
    CHECK(slice&&slice.pointStorage==path.pointStorage&&slice.count==2&&simd_all([slice pointAtIndex:0]==[path pointAtIndex:1]));
    CHECK(![[HRoutePointPath alloc]initWithPointStorage:path.pointStorage range:NSMakeRange(2,2)]);
    CHECK(![[HRoutePointPath alloc]initWithPointStorage:path.pointStorage range:NSMakeRange(NSUIntegerMax,1)]);
    NSArray *boxes=[path boxedPoints];CHECK(boxes.count==3&&[path isEqualToArray:boxes]&&[path copy]==path);
    CHECK([path boxedPoints]!=boxes&&[[path subarrayWithRange:NSMakeRange(1,2)] isEqualToArray:[boxes subarrayWithRange:NSMakeRange(1,2)]]);
    NSMutableArray *mutable=[path mutableCopy];[mutable removeLastObject];CHECK(mutable.count==2&&path.count==3);
    NSUInteger i=0;for(NSValue *box in path){CHECK(simd_all(HVec(box)==HRoutePointAt(path,i)));CHECK(simd_all(HRoutePointAt(boxes,i)==HRoutePointAt(path,i)));i++;}CHECK(i==3);
    CHECK(simd_all(HVec(path.firstObject)==HRoutePointAt(path,0))&&simd_all(HVec(path.lastObject)==HRoutePointAt(path,2)));
    HRoutePointPath *empty=[[HRoutePointPath alloc]initWithPointData:[NSData data]];CHECK(empty&&empty.count==0);
    CHECK(![[HRoutePointPath alloc]initWithPointData:[NSData dataWithBytes:points length:sizeof(points)-1]]);
    for(NSArray *candidate in @[path,boxes,empty]) {
        BOOL guarded=NO;@try{(void)HRoutePointAt(candidate,candidate.count);}@catch(NSException *e){guarded=[e.name isEqual:NSRangeException];}CHECK(guarded);
    }
}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==2);setvbuf(stdout,NULL,_IONBF,0);
    NSURL *directory=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    // Real cooked map supplies its exact city edges, not a smaller fixture.
    NSData *header=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"terrain.plan"] options:NSDataReadingMappedIfSafe error:NULL];
    CHECK(header.length>=12);int32_t bounds[2];memcpy(bounds,(const uint8_t *)header.bytes+4,8);
    simd_float2 limit={-bounds[0],-bounds[1]};header=nil;
    LCCityRoutes *routes=nil;Memory("start");double start=Now();
    @autoreleasepool {NSError *error=nil;routes=[[LCCityRoutes alloc]initWithDirectory:directory limit:limit error:&error];CHECK(routes&&!error);}
    printf("load_seconds=%.6f\n",Now()-start);Memory("resident-route-decode");
    @autoreleasepool{CheckPointPathContract();}
    // Verify every flow getter against the actual cooked source and include
    // the real signal-limit, forecast and crossing results in a native digest.
    uint64_t h=UINT64_C(14695981039346656037),g=h,settings=h;
    NSUInteger pointCount=0,walkPoints=0,spawns=0,heights=0,limits=0;
    @autoreleasepool {
        NSDictionary *raw=LCReadCityJSON(directory,@"routes.json",NULL);CHECK(raw);
        NSMutableArray *flows=[raw[@"flows"] mutableCopy];if(raw[@"vehicleTrips"])[flows addObjectsFromArray:raw[@"vehicleTrips"][@"journeys"]];
        if(raw[@"busServices"])[flows addObjectsFromArray:raw[@"busServices"]];if(raw[@"yardService"])[flows addObject:raw[@"yardService"]];
        CHECK(routes.throughCount==[raw[@"flows"] count]&&routes.flows.count==flows.count&&routes.walks.count==[raw[@"walks"] count]);
        for(NSUInteger i=0;i<flows.count;i++)@autoreleasepool{
            NSDictionary *row=flows[i];NSArray *path=routes.flows[i];
        CHECK([path isKindOfClass:HRoutePointPath.class] && [path copy]==path);
        CHECK(((HRoutePointPath *)path).pointStorage.length==path.count*sizeof(HRoutePoint));
        pointCount+=path.count;h=CheckPath(h,path,row[@"points"]);
            float speed=[routes speed:i],spacing=[routes spacing:i];CHECK(speed==[row[@"speed"] floatValue]&&spacing==[row[@"spacing"] floatValue]);
            settings=Float(Float(settings,speed),spacing);NSArray *spawn=[routes spawns:i];
            CHECK((!spawn&&!row[@"spawns"])||[spawn isEqual:row[@"spawns"]]);settings=Value(settings,spawn!=nil);settings=Value(settings,spawn.count);
            for(NSNumber *n in spawn){settings=Value(settings,n.unsignedLongLongValue);spawns++;}
            NSData *levels=[routes heights:i],*zones=[routes speedProfile:i];
            CHECK((levels!=nil)==(row[@"heights"]!=nil));
            if(levels){CHECK(levels.length==path.count*sizeof(float));const float *y=levels.bytes;heights+=path.count;
                for(NSUInteger j=0;j<path.count;j++)CHECK(y[j]==[row[@"heights"][j] floatValue]);}
            settings=Data(Data(Data(settings,levels),zones),[routes yieldScopes:i]);NSIndexSet *yield=[routes yieldSegments:i];settings=Value(settings,yield!=nil);
            for(NSUInteger j=0;j<path.count;j++) settings=Value(settings,[yield containsIndex:j]);
            float length=0;
            for(NSUInteger j=0;j+1<path.count;j++)@autoreleasepool{
                length+=simd_distance(HVec(path[j]),HVec(path[j+1]));
                for(int phase=0;phase<3;phase++){
                    NSNumber *v=[routes limitForFlow:i segment:j frontOffset:phase*2 speed:3+phase*4 time:phase*17+2.7f];
                    g=Value(g,v!=nil);if(v)g=Float(g,v.floatValue);limits++;
                }
            }
            for(int phase=0;phase<5;phase++)g=Float(g,[routes forecastTravelForFlow:i fromStation:length*.1f distance:length*.6f frontLead:2 cruise:speed time:13*phase]);
        }
        NSData *walkStorage=((HRoutePointPath *)routes.walks.firstObject).pointStorage;
        for(NSUInteger i=0;i<routes.walks.count;i++)@autoreleasepool{
            HRoutePointPath *path=(HRoutePointPath *)routes.walks[i];
            CHECK([path isKindOfClass:HRoutePointPath.class]&&path.pointStorage==walkStorage&&NSEqualRanges(path.pointRange,NSMakeRange(walkPoints,path.count)));
            walkPoints+=path.count;h=CheckPath(h,path,raw[@"walks"][i]);
            id<HSignal> crossing=[routes crossing:i];g=Value(g,crossing!=nil);
            if(crossing)for(int t=0;t<90;t++)g=Value(g,[crossing allowsWalkingAt:t+.1]);
        }
        CHECK(walkStorage.length==walkPoints*sizeof(HRoutePoint));
        for(NSUInteger i=0;i<routes.signals.count;i++){
            LCSignalCycle cycle=[routes cycle:i];g=Value(g,cycle.stages);g=Float(Float(g,cycle.offset),cycle.clearance);
        }
        // Missing optional metadata and bad inputs retain their behavior.
        for(NSNumber *badIndex in @[@(-1),@(routes.flows.count)]){NSInteger bad=badIndex.integerValue;BOOL protected=NO;@try{(void)[routes speed:bad];}@catch(NSException *e){protected=[e.name isEqual:NSRangeException];}CHECK(protected);}
    }
    printf("routes=%lu points=%lu walks=%lu walkpoints=%lu heights=%lu spawns=%lu signals=%lu limits=%lu parking=%lu\n",
        (unsigned long)routes.flows.count,(unsigned long)pointCount,(unsigned long)routes.walks.count,(unsigned long)walkPoints,
        (unsigned long)heights,(unsigned long)spawns,(unsigned long)routes.signals.count,(unsigned long)limits,(unsigned long)routes.parked.count);
    printf("path-digest=%016llx native-metadata-digest=%016llx controller-digest=%016llx\n",h,settings,g);
    return 0;
}}
