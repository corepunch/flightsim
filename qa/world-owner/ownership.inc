#import <objc/runtime.h>
#import <malloc/malloc.h>
// QA-only identity audit. No application changes, address logging, cache
// eviction or fabricated patches. Only count unique retained objects once.
static id PrivateObject(id object,const char *name) {
    Ivar iv=class_getInstanceVariable([object class],name);
    if (!iv || ivar_getTypeEncoding(iv)[0]!='@') abort();
    return object_getIvar(object,iv);
}
static void GroundOwnerCensus(LCTerrainPlan *p, const char *label) {
    NSCache *draw=PrivateObject(p,"_tiles");
    NSDictionary *physics=PrivateObject(p,"_patches");
    NSHashTable *distinct=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableSet<NSValue *> *bytes=[NSMutableSet set];
    NSUInteger renderCount=0,same=0,different=0,logical=0,heapBacked=0,physicalFaces=0;
#if __has_include("../src/CityGroundStorage.h")
    const size_t stride=sizeof(LCGroundCellFace);
#else
    const size_t stride=sizeof(LCGroundFace);
#endif
    for (NSInteger k=0;k<p.grid.rows*p.grid.columns;k++) {
        id a=[draw objectForKey:@(k)], b=physics[@(k)];
        if(a){renderCount++;[distinct addObject:a];} if(b)[distinct addObject:b];
        if(a && b) {if(a==b)same++;else different++;}
    }
    for(id patch in distinct) {
        NSData *face=PrivateObject(patch,"_faces"); if(!face)abort();
        const void *raw=face.bytes; if(!raw)continue;
        NSValue *opaque=[NSValue valueWithPointer:raw];
        if(![bytes containsObject:opaque]) {
            [bytes addObject:opaque]; logical+=face.length;
            if(face.length%stride)abort(); physicalFaces+=face.length/stride;
            if(malloc_zone_from_ptr(raw))heapBacked+=malloc_size(raw);
        }
    }
    printf("ownership-%s physics=%lu render=%lu same=%lu duplicate=%lu unique-patches=%lu buffers=%lu faces=%lu stride=%zu bytes=%lu allocator-backed-bytes=%lu\n",
        label,(unsigned long)physics.count,(unsigned long)renderCount,(unsigned long)same,(unsigned long)different,
        (unsigned long)distinct.count,(unsigned long)bytes.count,(unsigned long)physicalFaces,stride,
        (unsigned long)logical,(unsigned long)heapBacked);
}
static void CheckGroundOwners(LCTerrainPlan *p) {
    GroundOwnerCensus(p,"warm"); NSCache *draw=PrivateObject(p,"_tiles");
    NSDictionary *physics=PrivateObject(p,"_patches"); NSNumber *cold=nil;
    for(NSNumber *k in [physics.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if(![draw objectForKey:k]) {cold=k;break;}
    if(cold) {[p signsForKey:cold.integerValue]; GroundOwnerCensus(p,"revisited");}
    // Controlled worst-overlap envelope, not a shipping camera route. Read
    // the same real physics patches back through the normal render API.
    for(NSNumber *k in [physics.allKeys sortedArrayUsingSelector:@selector(compare:)])
        (void)[p signsForKey:k.integerValue];
    GroundOwnerCensus(p,"full-overlap");
}
