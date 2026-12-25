#import <objc/runtime.h>
#import <mach/mach_time.h>
// QA-only exact-file classifier. No engine hook, working-set estimate or new
// decode operation; phase samples and decoder calls are reported separately.
static NSData *ObservedLayout;
static NSHashTable *TransientRoots;
static NSMutableArray *DecodeEvents;
static NSMutableDictionary *LayoutStages;
static NSURL *LayoutReport;
static Method DecodeMethod;
static mach_timebase_info_data_t LayoutMachTimebase;
static id (*RealDecode)(id,SEL,NSData *,NSJSONReadingOptions,NSError **);
static uint64_t StartTicks;
static double Elapsed(uint64_t a,uint64_t b){return (b-a)*((double)LayoutMachTimebase.numer/LayoutMachTimebase.denom)/1e6;}
static malloc_statistics_t Stats(void){malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);return s;}
static id ObserveJSON(id cls,SEL cmd,NSData *source,NSJSONReadingOptions opts,NSError **err){
    if(source.length!=ObservedLayout.length||![source isEqualToData:ObservedLayout])return RealDecode(cls,cmd,source,opts,err);
    malloc_statistics_t pre=Stats();uint64_t t0=mach_absolute_time();
    id result=RealDecode(cls,cmd,source,opts,err);
    uint64_t t1=mach_absolute_time();malloc_statistics_t post=Stats();
    @synchronized(DecodeEvents){
        if(result)[TransientRoots addObject:result];
        [DecodeEvents addObject:@{@"decodedBytes":@(source.length),@"elapsedMS":@(Elapsed(t0,t1)),
            @"mallocBytesIncrease":@((int64_t)post.size_in_use-(int64_t)pre.size_in_use),
            @"mallocBlocksIncrease":@((int64_t)post.blocks_in_use-(int64_t)pre.blocks_in_use),@"simultaneousRoots":@(TransientRoots.allObjects.count)}];
    }
    return result;
}
static void LayoutStart(const char *map,const char *out){
    @autoreleasepool {
        NSURL *dir=[NSURL fileURLWithPath:@(map) isDirectory:YES];ObservedLayout=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"layout.json"]];
        HCheck(ObservedLayout.length);DecodeEvents=[NSMutableArray new];LayoutStages=[NSMutableDictionary new];
        TransientRoots=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
        LayoutReport=[[NSURL fileURLWithPath:@(out) isDirectory:YES] URLByAppendingPathComponent:@"layout-ledger.json"];
        DecodeMethod=class_getClassMethod(NSJSONSerialization.class,@selector(JSONObjectWithData:options:error:));HCheck(DecodeMethod);
        RealDecode=(void *)method_setImplementation(DecodeMethod,(IMP)ObserveJSON);mach_timebase_info(&LayoutMachTimebase);
        StartTicks=mach_absolute_time();
    }
}
static void LayoutSample(NSString *phase){
    @autoreleasepool {
        // Count weak roots inside a separate pool so the census itself never
        // prolongs a retained root through a subsequent phase.
        NSUInteger roots;@autoreleasepool{roots=TransientRoots.allObjects.count;}
        malloc_statistics_t m=Stats();uint64_t now=mach_absolute_time();
        LayoutStages[phase]=@{@"physicalBytes":@(Footprint()),@"mallocLiveBytes":@(m.size_in_use),
            @"mallocLiveBlocks":@(m.blocks_in_use),@"mallocAllocatedBytes":@(m.size_allocated),@"decodedRootsStillAlive":@(roots),@"decodeCalls":@(DecodeEvents.count),@"sinceStartMS":@(Elapsed(StartTicks,now))};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:@{@"stages":LayoutStages,@"decodedSurvey":DecodeEvents} options:NSJSONWritingSortedKeys error:NULL];
        HCheck([bytes writeToURL:LayoutReport atomically:YES]);
    }
}
