// Observe source identities passed to Metal. Keep only weak references. A
// generated source may be copied before submission, so this is a lower bound
// on the source instances retained by the framework, not the live heap total.
typedef id<MTLLibrary> (*CreateLibrary)(id,SEL,NSString *,MTLCompileOptions *,NSError *__autoreleasing *) __attribute__((ns_returns_retained));
static IMP OriginalLibrary;
static NSHashTable *Sources;
static NSUInteger sourceCalls,sourceLength;
static id<MTLLibrary> ObserveLibrary(id obj,SEL sel,NSString *source,MTLCompileOptions *options,NSError *__autoreleasing *error) __attribute__((ns_returns_retained));
static id<MTLLibrary> ObserveLibrary(id obj,SEL sel,NSString *source,MTLCompileOptions *options,NSError *__autoreleasing *error) {
    if (source) @synchronized(Sources) {
        ++sourceCalls;sourceLength+=source.length;
        [Sources addObject:source];
    }
    return ((CreateLibrary)OriginalLibrary)(obj,sel,source,options,error);
}
static void StartSources(id device) {
    if (!getenv("HARBOR_SOURCES") || Sources) return;
    Sources=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsWeakMemory];
    Method m=class_getInstanceMethod(object_getClass(device),@selector(newLibraryWithSource:options:error:));
    HCheck(m);
    OriginalLibrary=method_setImplementation(m,(IMP)ObserveLibrary);
}
static void CountSources(const char *point) {
    if (!Sources) return;
    @autoreleasepool {
        @synchronized(Sources) {
            NSArray *live=Sources.allObjects;
            NSSet *unique=[NSSet setWithArray:live];
            NSUInteger bytes=0,distinct=0;
            for (NSString *s in live) bytes+=[s lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
            for (NSString *s in unique) distinct+=[s lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
            printf("SOURCES %s calls=%lu chars=%lu live=%lu utf8=%lu unique=%lu distinctUtf8=%lu\n",
                   point,sourceCalls,sourceLength,live.count,bytes,unique.count,distinct);
        }
    }
}
