// Actual cooked city, independent live clients, real route/contact and window
// damage queries. All temporary source aliases/variants live in a scratch
// directory. No presenting renderer and no mutation of the original map.
#import "../src/CitySolid.h"
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>

#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)
static uint64_t Hash(uint64_t h,const void *bytes,NSUInteger n){const uint8_t *p=bytes;for(NSUInteger i=0;i<n;++i)h=(h^p[i])*UINT64_C(1099511628211);return h;}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof(n));}
static uint64_t Float(uint64_t h,float n){return Hash(h,&n,sizeof(n));}
static uint64_t Data(uint64_t h,NSData *d){h=Value(h,d!=nil);return Hash(Value(h,d.length),d.bytes,d.length);}
static uint64_t Text(uint64_t h,NSString *s){return Data(h,[s dataUsingEncoding:NSUTF8StringEncoding]);}
static double Now(void){mach_timebase_info_data_t rate;mach_timebase_info(&rate);return mach_absolute_time()*(double)rate.numer/rate.denom*1e-9;}
static void Memory(const char *label){task_vm_info_data_t i={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&i,&n)==KERN_SUCCESS);malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);printf("%s footprint=%llu peak=%lld live-malloc=%zu live-blocks=%u\n",label,(unsigned long long)i.phys_footprint,(long long)i.ledger_phys_footprint_peak,s.size_in_use,s.blocks_in_use);}
static LCCityMap *Open(NSURL *map,NSArray<NSURL *> *roots,NSData *layout){NSError *e=nil;LCCityMap *city=[LCCityMap open:map roots:roots layout:layout error:&e];if(!city)fprintf(stderr,"open: %s\n",e.description.UTF8String);CHECK(city&&!e);return city;}
static uint64_t Digest(LCCityMap *city){
    uint64_t h=UINT64_C(14695981039346656037);h=Value(Value(Value(h,city.flowCount),city.walkCount),city.parkingCount);
    // Every cooked route coordinate and controller input, plus real ground
    // and collision samples independent of scenery residency or actor state.
    for(NSInteger i=0;i<city.flowCount;++i)@autoreleasepool{
        NSArray *points=[city flowPoints:i];h=Value(h,points.count);h=Float(Float(h,[city flowSpeed:i]),[city flowSpacing:i]);h=Data(Data(h,[city flowHeights:i]),[city flowSpeedProfile:i]);
        for(NSUInteger j=0;j<points.count;++j){simd_float2 p=HVec(points[j]);h=Hash(h,&p,sizeof(p));if(j%19)continue;float bed=[city bed:p];NSNumber *surface=[city groundSurfaceAt:p];h=Float(h,bed);h=Value(h,surface!=nil);if(surface)h=Float(h,surface.floatValue);h=Value(h,[city blocks:p radius:.35 altitude:bed+.9 travelHeight:surface]);}
    }
    for(NSInteger i=0;i<city.walkCount;++i)@autoreleasepool{NSArray *points=[city walkPoints:i];h=Value(h,points.count);for(NSValue *row in points){simd_float2 p=HVec(row);h=Hash(h,&p,sizeof(p));}}
    for(NSInteger i=0;i<city.parkingCount;++i)@autoreleasepool{simd_float3 p=[city parkingPose:i];h=Float(Float(Float(h,p.x),p.y),p.z);h=Text(h,[city parkingModel:i]);}
    for(LCCitySolid *solid in city.buildings)@autoreleasepool{
        CHECK(city.solidPointStore.sealed&&solid.pointStore==city.solidPointStore);
        LCSolidPolygonView view=solid.polygon;NSData *points=solid.points,*ends=solid.ends;
        CHECK(points.length==(NSUInteger)view.pointCount*sizeof(simd_float2)&&memcmp(points.bytes,view.points,points.length)==0);
        CHECK(ends.length==(NSUInteger)view.loopCount*sizeof(NSUInteger));
        const NSUInteger *e=ends.bytes;for(uint32_t i=0;i<view.loopCount;++i)CHECK(e[i]==LCSolidLoopEnd(view,i));
        h=Data(Data(h,points),ends);h=Float(Float(h,solid.bottom),solid.top);
    }
    for(LCFixture *fixture in city.fixtures){
        CHECK(fixture.kind<=LCFixtureBush && fixture.lamp>=0 && fixture.lamp<=9);
        CHECK(fixture.seatFinish>=-1 && fixture.seatFinish<=2 && fixture.treeModel>=0 && fixture.treeModel<3);
        CHECK(fixture.containerVariant>=0 && fixture.containerVariant<8);
        if(fixture.kind!=LCFixtureBench)CHECK(fixture.seatFinish==-1);
        h=Value(h,fixture.kind);h=Float(Float(Float(h,fixture.position.x),fixture.position.y),fixture.position.z);
        h=Float(Float(h,fixture.yaw),fixture.scale);h=Text(h,fixture.decorationName);
        h=Value(Value(Value(h,fixture.lamp),fixture.treeModel),fixture.containerVariant);
        h=Value(Value(h,fixture.seatFinish),fixture.backrest);h=Text(h,fixture.transitLabel);
        h=Float(Float(h,fixture.canopy.x),fixture.canopy.y);
    }
    return h;
}
static void CollisionIndex(LCCityMap *city){
    NSUInteger overlaps=0,fixtureOverlaps=0;NSMutableIndexSet *solidIDs=[NSMutableIndexSet indexSet],*fixtureIDs=[NSMutableIndexSet indexSet];
    for(id block in [[city valueForKey:@"cells"] allValues]){
        NSData *ids=[block valueForKey:@"solids"];
        overlaps+=ids.length/sizeof(uint32_t);
        const uint32_t *solidIndices=ids.bytes;
        for(NSUInteger i=0;i<ids.length/sizeof(uint32_t);++i)[solidIDs addIndex:solidIndices[i]];
        NSData *fixtures=[block valueForKey:@"fixtures"];
        const uint32_t *indices=fixtures.bytes;
        fixtureOverlaps+=fixtures.length/sizeof(uint32_t);
        for(NSUInteger i=0;i<fixtures.length/sizeof(uint32_t);++i)[fixtureIDs addIndex:indices[i]];
    }
    printf("collision index records=%lu cell-overlaps=%lu packed-index=%luB legacy-pointer-index=%luB saved=%luB; compatibility views=%lu solids\n",
           (unsigned long)solidIDs.count,(unsigned long)overlaps,(unsigned long)(overlaps*sizeof(uint32_t)),
           (unsigned long)(overlaps*sizeof(void *)),(unsigned long)(overlaps*(sizeof(void *)-sizeof(uint32_t))),
           (unsigned long)city.buildings.count);
    printf("fixture collision index records=%lu cell-overlaps=%lu packed-index=%luB legacy-pointer-index=%luB saved=%luB\n",
           (unsigned long)fixtureIDs.count,(unsigned long)fixtureOverlaps,(unsigned long)(fixtureOverlaps*sizeof(uint32_t)),
           (unsigned long)(fixtureOverlaps*sizeof(void *)),
           (unsigned long)(fixtureOverlaps*(sizeof(void *)-sizeof(uint32_t))));
}
static BOOL SameSurvey(LCCityMap *a,LCCityMap *b){return a!=b&&a.architecture==b.architecture&&a.traffic==b.traffic&&a.buildings==b.buildings&&a.solidPointStore==b.solidPointStore&&a.fixtures==b.fixtures&&[a valueForKey:@"terrain"]==[b valueForKey:@"terrain"]&&[a valueForKey:@"routes"]==[b valueForKey:@"routes"];}
static void HitActualGlass(LCCityMap *a,LCCityMap *b,NSData *layout){
    NSDictionary *doc=[NSJSONSerialization JSONObjectWithData:layout options:0 error:NULL];NSArray *p=doc[@"player"][@"position"];simd_int2 at=[a cell:(simd_float2){[p[0] floatValue],[p[1] floatValue]}];
    CHECK(a.windowHitCount==0&&b.windowHitCount==0);
    for(int dz=-1;dz<=1;++dz)for(int dx=-1;dx<=1;++dx)@autoreleasepool{
        int x=at.x+dx,z=at.y+dz;if(x<0||z<0||x>=a.grid.columns||z>=a.grid.rows)continue;
        NSInteger key=LCSurveyGridKey(a.grid,x,z);
        NSArray *plans=[a.architecture plansForKey:key error:NULL];
        for(LCRegionalBuilding *plan in plans)for(LCBuildingWall *wall in plan.walls){
            if(!wall.front||![wall hasBase:plan])continue;simd_float2 normal={wall.along.y,-wall.along.x};NSData *tiles=LCStreetTiles(plan,wall);const LCStreetTile *rows=tiles.bytes;
            for(NSUInteger i=0;i<tiles.length/sizeof(*rows);++i){LCWindowBay bay=rows[i].window;if(!bay.measured)continue;NSData *pieces=LCWindowBayPanes(bay);const LCFacadeRect *panes=pieces.bytes;
                for(NSUInteger n=0;n<pieces.length/sizeof(*panes);++n){simd_float2 center=LCFacadeRectCenter(panes[n]);if(LCFacadeRectWidth(panes[n])<=.35f)continue;
                    simd_float2 wallPoint=wall.start+wall.along*center.x+normal*LCStreetProjection(plan,wall),near=wallPoint+normal*.57f;
                    if([a blocks:near radius:.04f altitude:center.y travelHeight:nil])continue;
                    [a strike:near direction:-normal reach:1.1f height:center.y time:7.25f];
                    if(!a.windowHitCount)continue;
                    CHECK(a.windowHitCount==1&&b.windowHitCount==0&&[a windowHitTime:0]==7.25f);
                    CHECK([a damageForKey:key]&&![b damageForKey:key]);
                    LCWindowOwner owner=[a windowHitOwner:0];
                    CHECK(owner.cell==key&&owner.building==[plans indexOfObjectIdenticalTo:plan]);
                    [a strike:near direction:-normal reach:1.1f height:center.y time:7.3f];
                    CHECK(a.windowHitCount==1&&[a windowHitTime:0]==7.25f);
                    simd_float3 hit=[a windowHitPoint:0];printf("actual window hit cell=%ld %.3f %.3f %.3f first=%ld other=%ld\n",(long)key,hit.x,hit.y,hit.z,(long)a.windowHitCount,(long)b.windowHitCount);return;
                }
            }
        }
    }
    CHECK(NO);
}
static void SamePhysical(LCCityMap *map,uint64_t expected){CHECK(Digest(map)==expected);CHECK(map.windowHitCount==0);}
static void Lifecycle(NSURL *map,NSArray<NSURL *> *roots,NSData *layout,BOOL legacy){
    __weak id terrain=nil,routes=nil,architecture=nil,solids=nil,fixtures=nil,solidStore=nil;
    uint64_t digest=0;Memory("before-city");double start=Now();
    @autoreleasepool {
        LCCityMap *first=Open(map,roots,layout);printf("cold_open_ms=%.3f\n",(Now()-start)*1000.);double reuse=Now();
        LCCityMap *second=Open(map,roots,layout);printf("linked_open_ms=%.3f\n",(Now()-reuse)*1000.);CHECK(SameSurvey(first,second));
        terrain=[first valueForKey:@"terrain"];routes=[first valueForKey:@"routes"];architecture=first.architecture;solids=first.buildings;fixtures=first.fixtures;solidStore=first.solidPointStore;
        printf("solid store points=%u nontrivial loop ends=%u logical=%lu allocated=%lu\n",first.solidPointStore.pointCount,first.solidPointStore.loopEndCount,(unsigned long)first.solidPointStore.logicalBytes,(unsigned long)first.solidPointStore.allocatedBytes);
        digest=Digest(first);CHECK(Digest(second)==digest);HitActualGlass(first,second,layout);CHECK(Digest(first)==digest);CollisionIndex(first);Memory("two-live-clients");
        first=nil;CHECK(terrain&&routes&&architecture&&solids&&fixtures&&solidStore);SamePhysical(second,digest);
        printf("same survey retained by last independent client digest=%016llx floors=%ld traffic=%ld walks=%ld parking=%ld\n",digest,(long)second.buildings.count,(long)second.flowCount,(long)second.walkCount,(long)second.parkingCount);
    }
    // Each weak witness tracks an actual resident owner, not inferred bytes.
    NSUInteger retained=(terrain!=nil)+(routes!=nil)+(architecture!=nil)+(solids!=nil)+(fixtures!=nil);
    printf("survey resources alive after last client=%lu/5\n",(unsigned long)retained);CHECK(legacy?retained==5:retained==0);CHECK(legacy?solidStore!=nil:solidStore==nil);Memory("after-last-client");
    @autoreleasepool {double reload=Now();LCCityMap *third=Open(map,roots,layout);printf("reload_ms=%.3f\n",(Now()-reload)*1000.);SamePhysical(third,digest);CHECK(legacy?(third.architecture==architecture):(architecture==nil));}
    CHECK(legacy?architecture!=nil:architecture==nil);
    if(!legacy){ // Cold simultaneous client requests publish one owner, not six maps.
        __weak id published=nil;
        @autoreleasepool{NSMutableArray<LCCityMap *> *clients=[NSMutableArray array];dispatch_apply(6,dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^(size_t i){@autoreleasepool{LCCityMap *city=Open(map,roots,layout);@synchronized(clients){[clients addObject:city];}}});CHECK(clients.count==6);published=clients.firstObject.architecture;for(NSUInteger i=1;i<clients.count;++i)CHECK(SameSurvey(clients.firstObject,clients[i]));SamePhysical(clients[0],digest);}
        CHECK(!published);printf("cold concurrent clients=6/6 one owner; released after all six exited\n");
    }
    printf("PASS lifecycle digest=%016llx\n",digest);
}
static void Variants(NSURL *map,NSURL *data,NSData *layout){
    NSFileManager *fm=NSFileManager.defaultManager;NSURL *scratch=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"city-survey-review-" stringByAppendingString:NSUUID.UUID.UUIDString]] isDirectory:YES];
    CHECK([fm createDirectoryAtURL:scratch withIntermediateDirectories:YES attributes:nil error:NULL]);
    @try {
        NSURL *alias=[scratch URLByAppendingPathComponent:@"alias" isDirectory:YES];CHECK([fm createSymbolicLinkAtURL:alias withDestinationURL:map error:NULL]);
        NSURL *copy=[scratch URLByAppendingPathComponent:@"source" isDirectory:YES];CHECK([fm createDirectoryAtURL:copy withIntermediateDirectories:YES attributes:nil error:NULL]);
        for(NSString *name in @[@"terrain.plan",@"buildings.plan",@"routes.json",@"traffic.bin",@"buildings.bin",@"world.bin",@"elevated-rail.json"]){NSURL *resource=[map URLByAppendingPathComponent:name];if([fm fileExistsAtPath:resource.path])CHECK([fm createSymbolicLinkAtURL:[copy URLByAppendingPathComponent:name] withDestinationURL:resource error:NULL]);}
        NSURL *activity=[copy URLByAppendingPathComponent:@"activity.json"];NSData *activityBytes=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"activity.json"]];CHECK(activityBytes&&[activityBytes writeToURL:activity atomically:YES]);
        NSURL *overlay=[scratch URLByAppendingPathComponent:@"overlay" isDirectory:YES],*environment=[overlay URLByAppendingPathComponent:@"environment" isDirectory:YES];CHECK([fm createDirectoryAtURL:environment withIntermediateDirectories:YES attributes:nil error:NULL]);
        CHECK([@"{\"daySeconds\":1800,\"initialHour\":3}" writeToURL:[environment URLByAppendingPathComponent:@"time-of-day.json"] atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
        @autoreleasepool {
            LCCityMap *base=Open(map,@[data],layout);uint64_t digest=Digest(base);float originalHour=[base hourAtSimulationTime:0];
            @autoreleasepool{LCCityMap *same=Open(alias,@[data],layout);CHECK(SameSurvey(base,same));CHECK([same.directory isEqual:alias]);SamePhysical(same,digest);}
            // Actual layout variant orders the same authored garage gates
            // differently. It must not receive the old survey's gate order.
            @autoreleasepool{NSMutableDictionary *doc=[[NSJSONSerialization JSONObjectWithData:layout options:0 error:NULL] mutableCopy];NSMutableArray *garages=[doc[@"garages"] mutableCopy];CHECK(garages.count>=2);[garages exchangeObjectAtIndex:0 withObjectAtIndex:1];doc[@"garages"]=garages;NSData *other=[NSJSONSerialization dataWithJSONObject:doc options:0 error:NULL];LCCityMap *alt=Open(map,@[data],other);CHECK(alt.architecture!=base.architecture&&alt.garages.count==base.garages.count&&simd_all(alt.garages[0].center==base.garages[1].center));SamePhysical(alt,digest);CHECK(simd_all(base.garages[0].center==alt.garages[1].center));}
            @autoreleasepool{LCCityMap *left=Open(map,@[overlay,data],layout),*right=Open(map,@[data,overlay],layout);CHECK(left.architecture!=right.architecture&&right.architecture!=base.architecture&&left.architecture!=base.architecture);CHECK([left hourAtSimulationTime:0]==3&&[right hourAtSimulationTime:0]==originalHour&&[base hourAtSimulationTime:0]==originalHour&&originalHour!=3);SamePhysical(left,digest);SamePhysical(right,digest);}
            @autoreleasepool{LCCityMap *other=Open(copy,@[data],layout);CHECK(other.architecture!=base.architecture);SamePhysical(other,digest);NSMutableData *newActivity=activityBytes.mutableCopy;[newActivity appendBytes:"\n" length:1];CHECK([newActivity writeToURL:activity atomically:YES]);LCCityMap *replacement=Open(copy,@[data],layout);CHECK(replacement.architecture!=other.architecture);SamePhysical(replacement,digest);SamePhysical(other,digest);}
            NSError *bad=nil;CHECK(![LCCityMap open:map roots:@[data] layout:[@"{\"garages\":42}" dataUsingEncoding:NSUTF8StringEncoding] error:&bad]&&bad);
            @autoreleasepool{LCCityMap *same=Open(map,@[data],layout);CHECK(SameSurvey(base,same));SamePhysical(same,digest);}
            printf("PASS resolved alias, alternate ordered garage layout, root precedence/independent clocks (%.1f vs 3), separate resolved source, changed source version, malformed layout, original unchanged digest=%016llx\n",originalHour,digest);
        }
    } @finally {CHECK([fm removeItemAtURL:scratch error:NULL]);}
}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==4);setvbuf(stdout,NULL,_IONBF,0);NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*data=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSData *layout=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"]];CHECK(layout);BOOL legacy=!strcmp(argv[3],"legacy"),live=!strcmp(argv[3],"live");
    if(legacy||live)Lifecycle(map,@[data],layout,legacy);else{CHECK(!strcmp(argv[3],"variants"));Variants(map,data,layout);}return 0;
}}
