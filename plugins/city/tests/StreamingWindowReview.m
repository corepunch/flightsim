// Native SceneKit scene ownership/transition review, without a presenting GPU
// renderer. The camera follows the actual cooked road path, then makes real
// large frame changes and returns. Collision is queried independent of view.
#import "../src/City.h"
#import "../render/CityRender.h"
#import "../../mesh/MeshPickableAttributes.h"
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
#include <pthread.h>
#include <stdatomic.h>
#include <unistd.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static uint64_t Hash(uint64_t h,const void *p,NSUInteger n){const uint8_t *b=p;for(NSUInteger i=0;i<n;++i)h=(h^b[i])*UINT64_C(1099511628211);return h;}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof(n));}
static uint64_t Float(uint64_t h,float n){return Hash(h,&n,sizeof(n));}
static uint64_t Data(uint64_t h,NSData *d){h=Value(h,d!=nil);return Hash(Value(h,d.length),d.bytes,d.length);}
static uint64_t Text(uint64_t h,NSString *s){return Data(h,[s dataUsingEncoding:NSUTF8StringEncoding]);}
static double Now(void){mach_timebase_info_data_t rate;mach_timebase_info(&rate);return mach_absolute_time()*(double)rate.numer/rate.denom*1e-9;}
static uint64_t Footprint(void){task_vm_info_data_t info={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&n)==KERN_SUCCESS);return info.phys_footprint;}
static void Memory(const char *label){task_vm_info_data_t i={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&i,&n)==KERN_SUCCESS);malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);printf("%s footprint=%llu peak=%lld live-malloc=%zu live-blocks=%u\n",label,(unsigned long long)i.phys_footprint,(long long)i.ledger_phys_footprint_peak,s.size_in_use,s.blocks_in_use);}
typedef struct {atomic_bool running;uint64_t peak;} Peak;
static void *Meter(void *value){Peak *p=value;while(atomic_load(&p->running)){p->peak=MAX(p->peak,Footprint());usleep(1500);}return NULL;}

static void Expected(LCCityMap *city,simd_int2 center,NSMutableSet *base,NSMutableSet *detail,NSMutableSet *prefetch){
    LCSurveyGrid g=city.grid;
    for(NSInteger x=MAX(0,center.x-7);x<MIN(g.columns,center.x+8);x++)for(NSInteger z=MAX(0,center.y-7);z<MIN(g.rows,center.y+8);z++){
        NSInteger key=LCSurveyGridKey(g,x,z);simd_float2 d={x-center.x,z-center.y};float r=simd_length_squared(d),next=simd_length_squared(simd_max((simd_float2){0},simd_abs(d)-1));
        LCCityStreamDemand legacy=0;if(r>43){if(next<=43)legacy=LCStreamPrefetchBase;}
        else{legacy=LCStreamBase;if(r<=8)legacy|=LCStreamDetail;else if(next<=8)legacy|=LCStreamPrefetchDetail;}
        CHECK(legacy==LCCityStreamDemandAt((simd_int2){(int)(x-center.x),(int)(z-center.y)}));
        if(legacy&LCStreamBase)[base addObject:@(key)];if(legacy&LCStreamDetail)[detail addObject:@(key)];
        if(legacy&LCStreamPrefetchBase)[prefetch addObject:@(2*key)];if(legacy&LCStreamPrefetchDetail)[prefetch addObject:@(2*key+1)];
    }
}
static void AssertWindow(LCCityMap *city,LCCityScenery *scenery,simd_int2 center){
    NSMutableSet *base=[NSMutableSet set],*detail=[NSMutableSet set],*prefetch=[NSMutableSet set];Expected(city,center,base,detail,prefetch);
    NSDictionary<NSNumber *,SCNNode *> *loaded=[scenery valueForKey:@"loaded"],*close=[scenery valueForKey:@"close"];
    NSDictionary *jobs=[scenery valueForKey:@"streetJobs"],*housing=[scenery valueForKey:@"housing"];
    CHECK([base isEqualToSet:[NSSet setWithArray:loaded.allKeys]]&&[detail isEqualToSet:[NSSet setWithArray:close.allKeys]]&&[prefetch isEqualToSet:[NSSet setWithArray:jobs.allKeys]]);
    for(NSNumber *k in loaded){SCNNode *n=loaded[k];CHECK(n.parentNode==scenery.node&&n.geometry&&n.geometry.geometryElementCount>0);}
    for(NSNumber *k in close)CHECK(close[k].parentNode==loaded[k]);
    for(NSNumber *key in housing)CHECK([base containsObject:key]);
    for(id pending in [scenery valueForKey:@"pending"])CHECK([base containsObject:[pending valueForKey:@"key"]]);
}
static uint64_t Geometry(SCNGeometry *g,NSMutableDictionary *memo){
    if(!g)return 0;NSValue *key=[NSValue valueWithNonretainedObject:g];NSNumber *prior=memo[key];if(prior)return prior.unsignedLongLongValue;
    uint64_t h=UINT64_C(14695981039346656037);h=Value(h,g.geometryElementCount);
    for(NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor,SCNGeometrySourceSemanticTangent]){
        NSArray<SCNGeometrySource *> *sources=[g geometrySourcesForSemantic:semantic];h=Value(h,sources.count);
        for(SCNGeometrySource *s in sources){h=Text(h,s.semantic);h=Value(Value(Value(Value(Value(h,s.vectorCount),s.dataStride),s.dataOffset),s.componentsPerVector),s.bytesPerComponent);NSUInteger n=0;const void *bytes=MeshAttributeBytes(g,s,&n);h=Hash(Value(Value(h,bytes!=NULL),n),bytes,n);}
    }
    for(SCNGeometryElement *e in g.geometryElements){h=Value(Value(Value(h,e.primitiveCount),e.primitiveType),e.bytesPerIndex);h=Data(h,e.data);}
    for(SCNMaterial *m in g.materials){h=Text(Text(h,m.name),m.lightingModelName);h=Float(Float(Float(h,m.transparency),m.diffuse.intensity),m.emission.intensity);NSDictionary *mods=m.shaderModifiers;for(NSString *name in [mods.allKeys sortedArrayUsingSelector:@selector(compare:)])h=Text(Text(h,name),mods[name]);}
    for(SCNLevelOfDetail *lod in g.levelsOfDetail){h=Float(h,lod.worldSpaceDistance);h=Value(h,Geometry(lod.geometry,memo));}
    memo[key]=@(h);return h;
}
static uint64_t Tree(uint64_t h,SCNNode *node,NSMutableDictionary *memo,NSUInteger *count){
    ++*count;h=Text(h,node.name);simd_float4x4 pose=node.simdTransform;h=Hash(h,&pose,sizeof(pose));h=Value(Value(h,node.castsShadow),node.renderingOrder);h=Value(h,Geometry(node.geometry,memo));h=Value(h,node.childNodes.count);
    for(SCNNode *child in node.childNodes)h=Tree(h,child,memo,count);return h;
}
static void Snapshot(LCCityScenery *scenery,const char *label){@autoreleasepool{
    NSDictionary *loaded=[scenery valueForKey:@"loaded"];NSMutableDictionary *memo=[NSMutableDictionary dictionary];uint64_t h=UINT64_C(14695981039346656037);NSUInteger nodes=0;
    for(NSNumber *k in [loaded.allKeys sortedArrayUsingSelector:@selector(compare:)])h=Tree(Value(h,k.unsignedLongLongValue),loaded[k],memo,&nodes);
    printf("state=%s base=%lu detail=%lu nodes=%lu distinctGeometry=%lu digest=%016llx\n",label,(unsigned long)loaded.count,(unsigned long)[[scenery valueForKey:@"close"] count],(unsigned long)nodes,(unsigned long)memo.count,h);
}}
static uint64_t Collision(LCCityMap *city){uint64_t h=UINT64_C(14695981039346656037);for(NSInteger i=0;i<city.flowCount;i++)@autoreleasepool{
    NSArray *points=[city flowPoints:i];for(NSUInteger j=0;j<points.count;j+=19){simd_float2 p=HVec(points[j]);float bed=[city bed:p];NSNumber *surface=[city groundSurfaceAt:p];h=Float(h,bed);h=Value(h,surface!=nil);if(surface)h=Float(h,surface.floatValue);h=Value(h,[city blocks:p radius:.35 altitude:bed+.9 travelHeight:surface]);}}
    return h;
}
static void Pose(LCCityMap *city,SCNNode *cam,simd_float2 p,simd_float2 dir){cam.simdPosition=(simd_float3){p.x,[city bed:p]+3.5f,p.y};if(simd_length_squared(dir)>.01f)[cam simdLookAt:cam.simdPosition+(simd_float3){dir.x,-.14f,dir.y}];}
static double Update(LCCityScenery *scenery,SCNNode *cam,double time){double start=Now();@autoreleasepool{[scenery updateForCamera:cam viewport:CGSizeMake(960,540) time:time];[SCNTransaction flush];}return (Now()-start)*1000.;}
static void Settle(LCCityScenery *scenery,SCNNode *cam,double time){
    for(int i=0;i<1200&&!scenery.buildingsReady;i++){Update(scenery,cam,time);usleep(2500);}
    CHECK(scenery.buildingsReady);[(NSOperationQueue *)[scenery valueForKey:@"streetQueue"] waitUntilAllOperationsAreFinished];
}
static void Percentile(const char *label,NSMutableArray<NSNumber *> *values){NSArray *rows=[values sortedArrayUsingSelector:@selector(compare:)];CHECK(rows.count);NSUInteger p=(NSUInteger)ceil(rows.count*.95)-1;printf("%s updates=%lu median_ms=%.4f p95_ms=%.4f max_ms=%.4f\n",label,(unsigned long)rows.count,[rows[rows.count/2] doubleValue],[rows[p] doubleValue],[rows.lastObject doubleValue]);}
static simd_float2 Near(LCCityMap *city,simd_float2 target){float best=INFINITY;simd_float2 result={0};for(NSInteger i=0;i<city.throughFlowCount;i++)@autoreleasepool{if([city flowHeights:i])continue;for(NSValue *box in [city flowPoints:i]){simd_float2 p=HVec(box);float d=simd_distance_squared(p,target);if(d<best){best=d;result=p;}}}CHECK(best<10000&&[city groundSurfaceAt:result]);return result;}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==4);BOOL teleport=!strcmp(argv[3],"teleport");CHECK(teleport||!strcmp(argv[3],"drive"));setvbuf(stdout,NULL,_IONBF,0);
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*root=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    LCCityMap *city=nil;
    @autoreleasepool{NSData *d=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"]];NSError *e=nil;city=[LCCityMap open:map roots:@[root] layout:d error:&e];CHECK(city&&!e);}
    // Verify every map centre matches the original visual policy (edge clips too).
    for(NSInteger z=0;z<city.grid.rows;z++)for(NSInteger x=0;x<city.grid.columns;x++)@autoreleasepool{NSMutableSet *b=[NSMutableSet set],*d=[NSMutableSet set],*p=[NSMutableSet set];Expected(city,(simd_int2){(int)x,(int)z},b,d,p);CHECK(b.count<=137&&d.count<=25&&p.count<=80);}
    uint64_t collision=Collision(city);Memory("city-loaded");
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;[scene.rootNode addChildNode:cam];LCCityScenery *scenery=nil;
    @autoreleasepool{id cover=CFBridgingRelease(LCCityImageAtURL([map URLByAppendingPathComponent:@"landcover.png"],0));CHECK(cover);scenery=[[LCCityScenery alloc]initWithCity:city landCover:cover garages:city.garages];CHECK(scenery);[scene.rootNode addChildNode:scenery.node];}
    Memory("palette-created");
    if(teleport){
        simd_float2 points[]={Near(city,(simd_float2){-650,-650}),Near(city,(simd_float2){650,650}),Near(city,(simd_float2){-650,-650})};
        const char *names[]={"start","far","return"};
        for(int i=0;i<3;i++)@autoreleasepool{
            Pose(city,cam,points[i],(simd_float2){1,0});Peak peak={.running=true,.peak=Footprint()};pthread_t meter;CHECK(!pthread_create(&meter,NULL,Meter,&peak));uint64_t before=Footprint();
            double ms=Update(scenery,cam,i);atomic_store(&peak.running,false);pthread_join(meter,NULL);uint64_t after=Footprint();
            if(i==0) CHECK(scenery.buildingsReady);
            AssertWindow(city,scenery,[city cell:points[i]]);printf("transition=%s eye=%.3f %.3f update_ms=%.3f before=%llu sampled-peak=%llu after=%llu\n",names[i],points[i].x,points[i].y,ms,(unsigned long long)before,(unsigned long long)peak.peak,(unsigned long long)after);
            Settle(scenery,cam,i);AssertWindow(city,scenery,[city cell:points[i]]);Memory(names[i]);Snapshot(scenery,names[i]);CHECK(Collision(city)==collision);
        }
    }else{
        NSArray *raw=[city flowPoints:0];CHECK(raw.count>100);simd_float2 initial=HVec(raw[0]);Pose(city,cam,initial,HVec(raw[1])-initial);
        Update(scenery,cam,0);
        CHECK(scenery.buildingsReady);
        Settle(scenery,cam,0);AssertWindow(city,scenery,[city cell:initial]);
        NSMutableArray *idle=[NSMutableArray array],*drive=[NSMutableArray array],*cross=[NSMutableArray array];
        for(int i=0;i<180;i++)@autoreleasepool{[idle addObject:@(Update(scenery,cam,0))];}
        simd_int2 prior=[city cell:initial];NSUInteger changes=0,ready=0,required=0;
        for(NSUInteger i=1;i<raw.count;i++)@autoreleasepool{simd_float2 p=HVec(raw[i]),dir=simd_normalize(p-HVec(raw[i-1]));simd_int2 center=[city cell:p];BOOL next=!simd_all(center==prior);
            if(next){ // Real road traversal takes seconds per cell: match the prior completed one-cell halo, then measure the actual synchronous update.
                [(NSOperationQueue *)[scenery valueForKey:@"streetQueue"] waitUntilAllOperationsAreFinished];
                NSMutableSet *visible=[NSMutableSet set],*detail=[NSMutableSet set],*pre=[NSMutableSet set];Expected(city,center,visible,detail,pre);NSDictionary *old=[scenery valueForKey:@"loaded"],*oldDetail=[scenery valueForKey:@"close"],*jobs=[scenery valueForKey:@"streetJobs"];
                for(NSNumber *k in visible)if(!old[k]){required++;ready+=[[jobs[@(k.integerValue*2)] valueForKey:@"finished"] boolValue];}
                for(NSNumber *k in detail)if(!oldDetail[k]){required++;ready+=[[jobs[@(k.integerValue*2+1)] valueForKey:@"finished"] boolValue];}
            }
            Pose(city,cam,p,dir);double ms=Update(scenery,cam,i*.5);[drive addObject:@(ms)];
            if(next){[cross addObject:@(ms)];AssertWindow(city,scenery,center);prior=center;changes++;}usleep(1500);
        }
        Settle(scenery,cam,raw.count*.5);AssertWindow(city,scenery,prior);CHECK(Collision(city)==collision);
        Percentile("idle",idle);Percentile("normal-road",drive);Percentile("cell-crossing",cross);printf("road cell-changes=%lu prefetched=%lu/%lu\n",(unsigned long)changes,(unsigned long)ready,(unsigned long)required);Memory("road-end");Snapshot(scenery,"road-end");
    }
    printf("PASS all real demand windows/collision digest=%016llx\n",collision);return 0;
}}
