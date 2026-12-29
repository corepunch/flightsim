// CPU-only review of the production regional-plan decoder and native mesh
// generator. No Metal renderer, no world mutation, no new cooked data.
#import "../src/LCBuilding.h"
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static uint64_t Hash(uint64_t h,const void *bytes,NSUInteger n){const uint8_t *p=bytes;for(NSUInteger i=0;i<n;++i)h=(h^p[i])*UINT64_C(1099511628211);return h;}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof(n));}
static uint64_t Float(uint64_t h,float n){return Hash(h,&n,sizeof(n));}
static uint64_t Vector(uint64_t h,simd_float2 p){return Hash(h,&p,sizeof(p));}
static uint64_t Data(uint64_t h,NSData *d){h=Value(h,d!=nil);return Hash(Value(h,d.length),d.bytes,d.length);}
static double Now(void){mach_timebase_info_data_t rate;mach_timebase_info(&rate);return mach_absolute_time()*(double)rate.numer/rate.denom*1e-9;}
static void Memory(const char *label){task_vm_info_data_t i={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&i,&n)==KERN_SUCCESS);malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);printf("%s footprint=%llu live-malloc=%zu live-blocks=%u\n",label,(unsigned long long)i.phys_footprint,s.size_in_use,s.blocks_in_use);}
static uint64_t Summary(uint64_t h,NSArray<LCRegionalBuilding *> *rows){
    h=Value(h,rows.count);
    for(LCRegionalBuilding *p in rows){h=Value(Value(Value(h,p.seed),p.facadeVariation),p.walls.count);h=Float(Float(Float(h,p.bottom),p.top),p.street);}
    return h;
}
static uint64_t Physical(uint64_t h,NSArray<LCRegionalBuilding *> *rows){
    h=Summary(h,rows);
    for(LCRegionalBuilding *p in rows){h=Data(Data(h,p.outline),p.roof);h=Float(h,p.storey);h=Value(Value(h,p.use),p.districtArt);
        for(LCBuildingWall *w in p.walls){h=Vector(Vector(h,w.start),w.along);h=Float(Float(Float(h,w.width),w.base),w.top);h=Float(h,LCStreetProjection(p,w));
            // Actual opening lookup used by collision/window damage, not invented window IDs.
            for(LCBuildingRun *run in w.runs){LCWindowBay bay={0};float x=(run.left+run.right)*.5f,y=[p floorBase:1]+p.storey*.5f;
                BOOL visible=LCBuildingWallWindow(w,(simd_float2){x,y},p,&bay);h=Value(h,visible);if(visible){h=Data(h,LCWindowBayPanes(bay));h=Float(h,bay.depth);}}
        }
    }
    return h;
}
static uint64_t Mesh(uint64_t h,LCMesh *m){h=Data(Data(h,m.vertices),m.colors);h=Value(h,m.groups.count);for(LCMeshGroup *g in m.groups)h=Data(Value(h,g.slot),g.indices);return h;}
static uint64_t Geometry(uint64_t h,NSArray *rows,LCBuildingDetail detail){LCBuildingOutput *o=LCBuildingGenerateAtDetail(rows,detail);return Mesh(Mesh(Mesh(Mesh(h,o.shell),o.upper),o.street),o.balconies);}
static NSArray<LCRegionalBuilding *> *Read(LCRegionalPlans *plans,NSInteger key,BOOL shared){NSError *e=nil;NSArray *a=shared?[plans residentPlansForKey:key error:&e]:[plans plansForKey:key error:&e];CHECK(a&&!e);return a;}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==3);BOOL shared=!strcmp(argv[2],"resident");CHECK(shared||!strcmp(argv[2],"fresh"));setvbuf(stdout,NULL,_IONBF,0);
    NSURL *file=[NSURL fileURLWithPath:@(argv[1])];NSError *error=nil;
    NSData *data=[NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:&error];CHECK(data&&!error);
    LCRegionalPlans *index=[[LCRegionalPlans alloc]initWithData:data error:&error];CHECK(index&&!error);LCSurveyGrid grid;CHECK(LCSurveyGridInit(&grid,index.low));
    index.siteGround=^float(simd_float2 p){return .01f*p.x+.02f*p.y;};
    NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[[file URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"layout.json"]] options:0 error:NULL];
    NSArray *at=layout[@"player"][@"position"];CHECK(at.count==2);simd_int2 center={(int)floorf(([at[0] floatValue]-index.low.x)/100),(int)floorf(([at[1] floatValue]-index.low.y)/100)};
    NSMutableArray<NSNumber *> *keys=[NSMutableArray array],*outside=[NSMutableArray array];NSInteger largest=-1;NSUInteger largestCount=0;
    for(NSInteger k=0;k<LCSurveyGridCount(grid);k++)@autoreleasepool{
        NSArray *rows=Read(index,k,NO);if(!rows.count)continue;simd_int2 d={(int)(k%grid.columns)-center.x,(int)(k/grid.columns)-center.y};
        if(d.x*d.x+d.y*d.y<=43){[keys addObject:@(k)];if(rows.count>largestCount){largest=k;largestCount=rows.count;}}
        else [outside addObject:@(k)];
    }
    CHECK(keys.count&&outside.count&&largest>=0);NSMutableDictionary<NSNumber *,NSArray *> *owners=[NSMutableDictionary dictionary];
    for(NSNumber *k in keys)@autoreleasepool{owners[k]=Read(index,k.integerValue,shared);}
    printf("real camera owned cells=%lu, outside occupied=%lu, largest cell plans=%lu\n",(unsigned long)keys.count,(unsigned long)outside.count,(unsigned long)largestCount);Memory("owned-ring");
    uint64_t h=UINT64_C(14695981039346656037);NSUInteger queries=0;double start=Now();
    for(int pass=0;pass<40;pass++)for(NSNumber *k in keys)@autoreleasepool{
        NSArray *rows=Read(index,k.integerValue,shared);CHECK((rows==owners[k])==shared);h=Summary(h,rows);queries++;
    }
    printf("%s lookup count=%lu elapsed=%.6f summary-digest=%016llx\n",argv[2],(unsigned long)queries,Now()-start,h);Memory("after-lookups");
    uint64_t physical=UINT64_C(14695981039346656037),mesh=physical;
    for(NSNumber *k in keys)@autoreleasepool{NSArray *fresh=Read(index,k.integerValue,NO),*live=Read(index,k.integerValue,YES);CHECK(Physical(physical,fresh)==Physical(physical,live));physical=Physical(physical,live);}
    // Real largest in-ring cell: compare actual all-LOD positions, indices,
    // colors and UVs, not just plan IDs or a mesh vertex count.
    for(NSInteger detail=LCBuildingDetailSkyline;detail<=LCBuildingDetailClose;detail++)@autoreleasepool{NSArray *fresh=Read(index,largest,NO),*live=Read(index,largest,YES);uint64_t a=Geometry(mesh,fresh,detail),b=Geometry(mesh,live,detail);CHECK(a==b);mesh=b;}
    // The comparison changes only opaque upper backing. Street and balcony
    // geometry remain exact; skyline remains byte-identical to preserve the
    // established close-to-skyline taper.
    {NSArray *rows=Read(index,largest,YES);for(NSInteger detail=LCBuildingDetailSkyline;detail<=LCBuildingDetailClose;detail++){
        NSMutableArray *levels=[NSMutableArray arrayWithCapacity:rows.count];for(NSUInteger i=0;i<rows.count;i++)[levels addObject:@(detail)];
        LCBuildingOutput *photo=LCBuildingGenerate(rows,levels,nil,nil);
        LCBuildingOutput *procedural=LCBuildingGenerateWithFacadeStyle(rows,levels,nil,nil,LCBuildingFacadeRenderStyleProceduralUpper);
        CHECK(Mesh(0,photo.street)==Mesh(0,procedural.street)&&Mesh(0,photo.balconies)==Mesh(0,procedural.balconies));
        if(detail==LCBuildingDetailSkyline)CHECK(Mesh(0,photo.shell)==Mesh(0,procedural.shell)&&Mesh(0,photo.upper)==Mesh(0,procedural.upper));
        else CHECK(Mesh(0,photo.shell)!=Mesh(0,procedural.shell));
    }}
    printf("physical-digest=%016llx generated-lod-digest=%016llx\n",physical,mesh);
    // Two actual consumers must agree under cold concurrent reads. Retain all
    // returned arrays so none can disappear while another request enters.
    NSInteger cold=outside.firstObject.integerValue;NSMutableArray *witness=[NSMutableArray array];
    dispatch_apply(8,dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^(size_t i){@autoreleasepool{NSArray *rows=Read(index,cold,YES);@synchronized(witness){[witness addObject:rows];}}});
    CHECK(witness.count==8);for(NSArray *rows in witness)CHECK(rows==witness.firstObject);
    NSArray *old=witness.firstObject;[witness removeAllObjects];LCRegionalBuilding *oldPlan=old.firstObject;CHECK(oldPlan.siteGround((simd_float2){0,0})==0);
    index.siteGround=^float(simd_float2 p){return 3.f+p.x*.01f;};
    @autoreleasepool{NSArray *new=Read(index,cold,YES),*edit=Read(index,cold,NO);CHECK(new!=old&&new!=edit&&oldPlan.siteGround((simd_float2){0,0})==0);
        LCRegionalBuilding *p=new.firstObject,*q=edit.firstObject;CHECK(p.siteGround((simd_float2){0,0})==3);q.suppliesRoofEquipment=YES;CHECK(!p.suppliesRoofEquipment);}
    // Drop all real owners. Every freshly decoded cell must disappear when
    // its short consumer ends, across two complete city traversals.
    [owners removeAllObjects];old=nil;oldPlan=nil;NSUInteger released=0;
    for(int pass=0;pass<2;pass++)for(NSNumber *k in [keys arrayByAddingObjectsFromArray:outside]){
        __weak NSArray *weak=nil;@autoreleasepool{NSArray *rows=Read(index,k.integerValue,YES);weak=rows;CHECK(weak&&rows.count);}
        CHECK(!weak);released++;
    }
    NSError *bad=nil;CHECK(![index residentPlansForKey:-1 error:&bad]&&bad);
    printf("PASS concurrent shared cell (8/8), fresh editable decode, new ground context, %lu weak releases/no owning cache.\n",(unsigned long)released);
    return 0;
}}
