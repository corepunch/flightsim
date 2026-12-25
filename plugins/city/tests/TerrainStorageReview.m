#import "../src/City.h"
#import <mach/mach.h>
#import <mach/mach_time.h>
#include <sys/resource.h>

// Standalone CPU-only review for the actual cooked world. The same program
// can be linked against the old and new implementations; digests include
// every emitted material/index stream and exact ground query results.
static uint64_t Hash(uint64_t h, const void *bytes, NSUInteger length) {
    const uint8_t *p=bytes;
    for(NSUInteger i=0;i<length;++i) h=(h^p[i])*UINT64_C(1099511628211);
    return h;
}
static uint64_t HashData(uint64_t h, NSData *data) {
    uint64_t n=data.length;
    return Hash(Hash(h,&n,sizeof(n)),data.bytes,data.length);
}
static uint64_t HashMesh(uint64_t h, LCMesh *mesh) {
    uint64_t groups=mesh.groups.count;
    h=HashData(HashData(Hash(h,&groups,sizeof(groups)),mesh.vertices),mesh.colors);
    for(LCMeshGroup *group in mesh.groups){
        int64_t slot=group.slot;
        MeshIndexSpan ids=group.indexSpan;
        uint64_t n=ids.count*sizeof(uint32_t);
        h=Hash(Hash(h,&slot,sizeof(slot)),&n,sizeof(n));
        for(NSUInteger i=0;i<ids.count;++i){uint32_t x=MeshIndexAt(ids,i);h=Hash(h,&x,sizeof(x));}
    }
    return h;
}
static double Now(void) {
    mach_timebase_info_data_t rate;
    mach_timebase_info(&rate);
    return mach_absolute_time()*(double)rate.numer/rate.denom*1e-9;
}
static double CPU(void) {
    struct rusage r;
    if(getrusage(RUSAGE_SELF,&r)!=0) abort();
    return r.ru_utime.tv_sec+r.ru_stime.tv_sec+(r.ru_utime.tv_usec+r.ru_stime.tv_usec)*1e-6;
}
static void Memory(const char *label) {
    task_vm_info_data_t info={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS) abort();
    printf("%s footprint=%llu resident=%llu peakResident=%llu\n",label,
           (unsigned long long)info.phys_footprint,(unsigned long long)info.resident_size,(unsigned long long)info.resident_size_peak);
}
static uint64_t Contact(LCTerrainPlan *p, simd_float2 q, uint64_t h, NSUInteger *count) {
    float bed=[p bed:q];
    NSNumber *playable=[p playableGroundAt:q];
    uint32_t v[3]={0,playable!=nil,0};
    memcpy(v,&bed,sizeof(bed));
    float support=playable.floatValue;
    memcpy(v+2,&support,sizeof(support));
    ++*count;
    return Hash(h,v,sizeof(v));
}
static uint64_t Route(LCTerrainPlan *p,NSArray *points,uint64_t h,NSUInteger *count) {
    for(NSArray *pt in points) @autoreleasepool {
        NSCAssert(pt.count>=2,@"Malformed route coordinate");
        h=Contact(p,(simd_float2){[pt[0] floatValue],[pt[1] floatValue]},h,count);
    }
    return h;
}
// Competing render-prefetch and physics windows can evict both caches
// while an admitted contact is reading its patch. Each independent walk
// must match its serial result, regardless of which cache wins the race.
static uint64_t Churn(LCTerrainPlan *p,BOOL reverse) {
    LCSurveyGrid g=p.grid;NSInteger tiles=g.columns*g.rows;
    NSUInteger count=0;uint64_t hash=UINT64_C(14695981039346656037);
    for(int pass=0;pass<3;++pass)for(NSInteger i=0;i<tiles;++i) @autoreleasepool {
        NSInteger k=reverse?tiles-1-i:i;
        [p signsForKey:(k+MIN(129,tiles-1))%tiles];
        simd_float2 q=p.low+(simd_float2){k%g.columns+.43f,k/g.columns+.37f}*100;
        hash=Contact(p,q,hash,&count);
    }
    return hash;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        NSCAssert(argc==2,@"Usage: terrain-storage-review <cooked-map-directory>");
        NSString *directory=@(argv[1]);NSError *error=nil;
        LCTerrainPlan *plan=[[LCTerrainPlan alloc]initWithData:[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"terrain.plan"]] error:&error];
        NSCAssert(plan && !error,@"Invalid terrain %@",error);
        LCSurveyGrid g=plan.grid;
        NSInteger tiles=g.columns*g.rows;
        // The runtime has a hot contact window and an independent render
        // cache. Fill each with genuine patches, with no retained test meshes.
        Memory("decode-start");
        for(NSInteger k=0;k<MIN(64,tiles);++k) @autoreleasepool {
            simd_float2 p=plan.low+(simd_float2){k%g.columns+.5f,k/g.columns+.5f}*100;
            float center=[plan bed:p];
            if(!isfinite(center))abort();
        }
        for(NSInteger k=64;k<MIN(128,tiles);++k) @autoreleasepool {[plan signsForKey:k];}
        Memory("warm-caches");
        uint64_t contact=UINT64_C(14695981039346656037),mesh=contact,routes=contact;
        NSUInteger count=0,routeCount=0,vertices=0,triangles=0;
        double start=Now(),cpu=CPU();
        for(NSInteger k=0;k<tiles;++k) @autoreleasepool {
            simd_float2 origin=plan.low+(simd_float2){k%g.columns,k/g.columns}*100;
            for(int z=0;z<=20;z++)for(int x=0;x<=20;x++){
                contact=Contact(plan,origin+(simd_float2){x*5.f,z*5.f},contact,&count);
                if(x<20 && z<20) contact=Contact(plan,origin+(simd_float2){x*5.f+2.25f,z*5.f+3.625f},contact,&count);
            }
        }
        contact=Contact(plan,plan.low-(simd_float2){1,1},contact,&count);
        contact=Contact(plan,plan.high+(simd_float2){1,1},contact,&count);
        printf("contacts=%lu digest=%016llx seconds=%.3f cpu=%.3f\n",(unsigned long)count,(unsigned long long)contact,Now()-start,CPU()-cpu);
        Memory("contacts");
        start=Now();cpu=CPU();
        for(NSInteger k=0;k<tiles;++k) @autoreleasepool {
            for(int detail=0;detail<=1;++detail){
                LCMesh *m=[plan mesh:k detail:detail error:&error];
                NSCAssert(!error && (m || detail),@"Invalid tile %@ %@",@(k),error);
                mesh=HashMesh(mesh,m);
                vertices+=m.vertices.length/LCMeshStride;
                for(LCMeshGroup *group in m.groups)triangles+=group.indexCount/3;
            }
        }
        printf("mesh tiles=%ld vertices=%lu triangles=%lu digest=%016llx seconds=%.3f cpu=%.3f\n",(long)tiles,
               (unsigned long)vertices,(unsigned long)triangles,(unsigned long long)mesh,Now()-start,CPU()-cpu);
        Memory("mesh");
        NSDictionary *graph=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"routes.json"]] options:0 error:&error];
        NSCAssert(graph && !error,@"Invalid route pack");
        start=Now();cpu=CPU();
        for(NSArray *walk in graph[@"walks"]) routes=Route(plan,walk,routes,&routeCount);
        for(NSDictionary *flow in graph[@"flows"]) routes=Route(plan,flow[@"points"],routes,&routeCount);
        for(NSDictionary *edge in graph[@"navigation"][@"edges"]) routes=Route(plan,edge[@"points"],routes,&routeCount);
        for(NSDictionary *bus in graph[@"busServices"]) routes=Route(plan,bus[@"points"],routes,&routeCount);
        routes=Route(plan,graph[@"yardService"][@"points"],routes,&routeCount);
        printf("route contacts=%lu digest=%016llx seconds=%.3f cpu=%.3f\n",(unsigned long)routeCount,(unsigned long long)routes,Now()-start,CPU()-cpu);
        Memory("routes");
        NSCAssert(routeCount>0,@"No real routes");

        // Resident, dense-city physics lookup cost (no new decoding).
        simd_float2 hot[16];
        NSInteger w=MIN(4,g.columns),d=MIN(4,g.rows),hotCount=w*d;
        for(NSInteger i=0;i<hotCount;++i) {
            hot[i]=plan.low+(simd_float2){(g.columns-w)/2+i%w,(g.rows-d)/2+i/w}*100;
            [plan bed:hot[i]+.5f];
        }
        uint64_t beds=UINT64_C(14695981039346656037);
        uint32_t random=0x9be12311;
        start=Now();cpu=CPU();
        for(unsigned pass=0;pass<2000;++pass) @autoreleasepool {
            for(unsigned i=0;i<1000;++i){
                simd_float2 q=hot[(pass+i)%hotCount];
                random=random*1664525u+1013904223u;q.x+=(random>>8)*(100.0f/16777216.0f);
                random=random*1664525u+1013904223u;q.y+=(random>>8)*(100.0f/16777216.0f);
                float y=[plan bed:q];beds=Hash(beds,&y,sizeof(y));
            }
        }
        printf("hot bed contacts=2000000 digest=%016llx seconds=%.3f cpu=%.3f\n",
               (unsigned long long)beds,Now()-start,CPU()-cpu);
        uint64_t serial[2]={Churn(plan,NO),Churn(plan,YES)};
        __block uint64_t forward=0,reverse=0;
        dispatch_group_t group=dispatch_group_create();
        dispatch_queue_t workers=dispatch_get_global_queue(QOS_CLASS_UTILITY,0);
        dispatch_group_async(group,workers,^{forward=Churn(plan,NO);});
        dispatch_group_async(group,workers,^{reverse=Churn(plan,YES);});
        dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
        NSCAssert(serial[0]==forward && serial[1]==reverse,@"Cache eviction changed contacts");
        printf("concurrent eviction digests=%016llx,%016llx\n",(unsigned long long)forward,(unsigned long long)reverse);
    }
}
