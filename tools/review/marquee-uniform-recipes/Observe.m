// Compile this isolated observer with -fno-objc-arc. This preserves Obj-C
// "new" method ownership when forwarding the exact documented implementation.
// No source/descriptor is altered and no returned GPU resource is retained.
#import "Observe.h"
#import <objc/runtime.h>
#import <CommonCrypto/CommonDigest.h>
#import <pthread.h>
#import <Block.h>
#import <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

typedef enum {
    SourceSync,SourceAsync,BinaryURL,BinaryFile,BinaryData,
    PipelineSync,PipelineReflectSync,PipelineAsync,PipelineReflectAsync,Count
} Kind;
static const char *names[]={"source","sourceAsync","binaryURL","binaryFile","binaryData",
    "renderPipeline","renderPipelineReflection","renderPipelineAsync","renderPipelineReflectionAsync"};
static struct { uint64_t calls,returns,failures; } stats[Count];
static BOOL installed[Count];
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static NSMutableSet *sourceHashes,*sceneHashes;
static NSHashTable *libraryObjects,*pipelineObjects;
static uint64_t textBytes,uniqueTextBytes,sceneInputBytes,sceneUniqueBytes;
static _Thread_local int libraryNesting,pipelineNesting;

#define ENSURE(c) do {if(!(c)){fprintf(stderr,"observer invariant %d: %s\n",__LINE__,#c);abort();}}while(0)
typedef void (^LibraryCompletion)(id<MTLLibrary>,NSError *);
typedef void (^PipelineCompletion)(id<MTLRenderPipelineState>,NSError *);
typedef void (^ReflectCompletion)(id<MTLRenderPipelineState>,MTLRenderPipelineReflection *,NSError *);

static void Begin(Kind kind,NSString *source){
    // Hash source bytes without recording or retaining shader bodies.
    // Copy only the 32-byte digest, never the material/source itself.
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];NSUInteger size=0;BOOL scene=NO;
    if(source){
        size=[source lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        const char *s=source.UTF8String;ENSURE(s&&size<=UINT32_MAX);
        CC_SHA256(s,(CC_LONG)size,digest);
        scene=[source containsString:@"#include <metal_stdlib>"]&&[source containsString:@"scn_frame"]&&[source containsString:@"fragment"];
    }
    pthread_mutex_lock(&lock);
    stats[kind].calls++;
    if(source){
        textBytes+=size;
        @autoreleasepool {
            NSData *key=[NSData dataWithBytes:digest length:sizeof digest];
            if(![sourceHashes containsObject:key]){uniqueTextBytes+=size;[sourceHashes addObject:key];}
            if(scene){sceneInputBytes+=size;if(![sceneHashes containsObject:key]){sceneUniqueBytes+=size;[sceneHashes addObject:key];}}
        }
    }
    pthread_mutex_unlock(&lock);
}
static void End(Kind kind,id resource){
    pthread_mutex_lock(&lock);
    if(resource){
        stats[kind].returns++;
        [(kind<PipelineSync?libraryObjects:pipelineObjects) addObject:resource];
    }else stats[kind].failures++;
    pthread_mutex_unlock(&lock);
}
// These counters are observed top-level public calls, not exact unique GPU
// hardware pipeline compilation. Nested same-thread forwarding is omitted.
static id<MTLLibrary> (*oldSourceSync)(id,SEL,NSString*,MTLCompileOptions*,NSError**);
static void (*oldSourceAsync)(id,SEL,NSString*,MTLCompileOptions*,LibraryCompletion);
static id<MTLLibrary> (*oldURL)(id,SEL,NSURL*,NSError**);
static id<MTLLibrary> (*oldFile)(id,SEL,NSString*,NSError**);
static id<MTLLibrary> (*oldData)(id,SEL,dispatch_data_t,NSError**);
static id<MTLRenderPipelineState> (*oldPipelineSync)(id,SEL,MTLRenderPipelineDescriptor*,NSError**);
static id<MTLRenderPipelineState> (*oldPipelineReflectSync)(id,SEL,MTLRenderPipelineDescriptor*,MTLPipelineOption,MTLRenderPipelineReflection**,NSError**);
static void (*oldPipelineAsync)(id,SEL,MTLRenderPipelineDescriptor*,PipelineCompletion);
static void (*oldPipelineReflectAsync)(id,SEL,MTLRenderPipelineDescriptor*,MTLPipelineOption,ReflectCompletion);

static id<MTLLibrary> Source(id self,SEL cmd,NSString *source,MTLCompileOptions *o,NSError **err){
    BOOL top=libraryNesting++==0;if(top)Begin(SourceSync,source);
    id<MTLLibrary> v=oldSourceSync(self,cmd,source,o,err);
    libraryNesting--;if(top)End(SourceSync,v);return v;
}
static void SourceLater(id self,SEL cmd,NSString *source,MTLCompileOptions *o,LibraryCompletion done){
    BOOL top=libraryNesting++==0;
    if(!top||!done){oldSourceAsync(self,cmd,source,o,done);libraryNesting--;return;}
    Begin(SourceAsync,source);
    LibraryCompletion wrapper=Block_copy(^(id<MTLLibrary> v,NSError *err){End(SourceAsync,v);done(v,err);});
    oldSourceAsync(self,cmd,source,o,wrapper);Block_release(wrapper);libraryNesting--;
}
#define SIMPLE_LIBRARY(Name,Type,Old,KindValue) \
static id<MTLLibrary> Name(id self,SEL cmd,Type argument,NSError **err){ \
    BOOL top=libraryNesting++==0;if(top)Begin(KindValue,nil); \
    id<MTLLibrary> v=Old(self,cmd,argument,err);libraryNesting--;if(top)End(KindValue,v);return v; \
}
SIMPLE_LIBRARY(URL,NSURL*,oldURL,BinaryURL)
SIMPLE_LIBRARY(File,NSString*,oldFile,BinaryFile)
SIMPLE_LIBRARY(Data,dispatch_data_t,oldData,BinaryData)
static id<MTLRenderPipelineState> Pipeline(id self,SEL cmd,MTLRenderPipelineDescriptor *d,NSError **err){
    BOOL top=pipelineNesting++==0;if(top)Begin(PipelineSync,nil);
    id<MTLRenderPipelineState> v=oldPipelineSync(self,cmd,d,err);pipelineNesting--;if(top)End(PipelineSync,v);return v;
}
static id<MTLRenderPipelineState> PipelineReflect(id self,SEL cmd,MTLRenderPipelineDescriptor *d,MTLPipelineOption o,MTLRenderPipelineReflection **ref,NSError **err){
    BOOL top=pipelineNesting++==0;if(top)Begin(PipelineReflectSync,nil);
    id<MTLRenderPipelineState> v=oldPipelineReflectSync(self,cmd,d,o,ref,err);pipelineNesting--;if(top)End(PipelineReflectSync,v);return v;
}
static void PipelineLater(id self,SEL cmd,MTLRenderPipelineDescriptor *d,PipelineCompletion done){
    BOOL top=pipelineNesting++==0;if(!top||!done){oldPipelineAsync(self,cmd,d,done);pipelineNesting--;return;}
    Begin(PipelineAsync,nil);
    PipelineCompletion wrapper=Block_copy(^(id<MTLRenderPipelineState> v,NSError *err){End(PipelineAsync,v);done(v,err);});
    oldPipelineAsync(self,cmd,d,wrapper);Block_release(wrapper);pipelineNesting--;
}
static void PipelineReflectLater(id self,SEL cmd,MTLRenderPipelineDescriptor *d,MTLPipelineOption o,ReflectCompletion done){
    BOOL top=pipelineNesting++==0;if(!top||!done){oldPipelineReflectAsync(self,cmd,d,o,done);pipelineNesting--;return;}
    Begin(PipelineReflectAsync,nil);
    ReflectCompletion wrapper=Block_copy(^(id<MTLRenderPipelineState> v,MTLRenderPipelineReflection *r,NSError *err){End(PipelineReflectAsync,v);done(v,r,err);});
    oldPipelineReflectAsync(self,cmd,d,o,wrapper);Block_release(wrapper);pipelineNesting--;
}
static IMP Install(Class cls,SEL selector,IMP wrapper,Kind kind){
    Method m=class_getInstanceMethod(cls,selector);if(!m)return NULL;
    IMP original=method_getImplementation(m);ENSURE(original&&original!=wrapper);
    if(!class_addMethod(cls,selector,wrapper,method_getTypeEncoding(m)))
        ENSURE(method_setImplementation(class_getInstanceMethod(cls,selector),wrapper)==original);
    installed[kind]=YES;return original;
}
#define HOOK(Var,Selector,Function,KindValue) Var=(__typeof__(Var))Install(cls,@selector(Selector),(IMP)Function,KindValue)
void ObserveDeviceCreations(id<MTLDevice> device){
    ENSURE(device&&!sourceHashes);
    sourceHashes=[[NSMutableSet alloc]init];sceneHashes=[[NSMutableSet alloc]init];
    libraryObjects=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality capacity:32];
    pipelineObjects=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality capacity:64];
    Class cls=object_getClass(device);
    HOOK(oldSourceSync,newLibraryWithSource:options:error:,Source,SourceSync);
    HOOK(oldSourceAsync,newLibraryWithSource:options:completionHandler:,SourceLater,SourceAsync);
    HOOK(oldURL,newLibraryWithURL:error:,URL,BinaryURL);
    HOOK(oldFile,newLibraryWithFile:error:,File,BinaryFile);
    HOOK(oldData,newLibraryWithData:error:,Data,BinaryData);
    HOOK(oldPipelineSync,newRenderPipelineStateWithDescriptor:error:,Pipeline,PipelineSync);
    HOOK(oldPipelineReflectSync,newRenderPipelineStateWithDescriptor:options:reflection:error:,PipelineReflect,PipelineReflectSync);
    HOOK(oldPipelineAsync,newRenderPipelineStateWithDescriptor:completionHandler:,PipelineLater,PipelineAsync);
    HOOK(oldPipelineReflectAsync,newRenderPipelineStateWithDescriptor:options:completionHandler:,PipelineReflectLater,PipelineReflectAsync);
    ENSURE(installed[SourceSync]&&installed[PipelineSync]&&installed[BinaryURL]);
}
void ObserveReceipt(const char *point){
    pthread_mutex_lock(&lock);
    @autoreleasepool{
        printf("OBSERVE %s publicCreationCallsOnly uniqueSourceSHA256=%lu sourceInputBytes=%llu uniqueSourceBytes=%llu SceneKitMarkerUnique=%lu sceneInputBytes=%llu sceneUniqueBytes=%llu liveObservedLibraries=%lu liveObservedRenderPipelines=%lu\n",
            point,(unsigned long)sourceHashes.count,(unsigned long long)textBytes,(unsigned long long)uniqueTextBytes,
            (unsigned long)sceneHashes.count,(unsigned long long)sceneInputBytes,(unsigned long long)sceneUniqueBytes,
            (unsigned long)libraryObjects.allObjects.count,(unsigned long)pipelineObjects.allObjects.count);
        for(unsigned k=0;k<Count;k++)printf(" METHOD %s installed=%d calls=%llu returns=%llu failures=%llu\n",names[k],
            installed[k],(unsigned long long)stats[k].calls,(unsigned long long)stats[k].returns,(unsigned long long)stats[k].failures);
    }
    pthread_mutex_unlock(&lock);
}
void ObserveSelfTest(id<MTLDevice> device){
    // Separate process self-test only; not part of real observation or A/B.
    ObserveDeviceCreations(device);
    NSError *err=nil;
    NSString *code=@"#include <metal_stdlib>\nusing namespace metal; vertex float4 testV(uint id [[vertex_id]]){return float4(0,0,0,1);}\nfragment float4 testF(){return float4(1);}";
    id<MTLLibrary> lib=[device newLibraryWithSource:code options:nil error:&err];ENSURE(lib);
    id<MTLFunction> v=[lib newFunctionWithName:@"testV"], f=[lib newFunctionWithName:@"testF"];
    MTLRenderPipelineDescriptor *d=[[MTLRenderPipelineDescriptor alloc]init];d.vertexFunction=v;d.fragmentFunction=f;d.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA16Float;
    id<MTLRenderPipelineState> p=[device newRenderPipelineStateWithDescriptor:d error:&err];ENSURE(p);
    ENSURE(stats[SourceSync].calls==1&&stats[SourceSync].returns==1&&sourceHashes.count==1&&stats[PipelineSync].calls==1&&stats[PipelineSync].returns==1);
    ObserveReceipt("selftest-held");[p release];[v release];[f release];[d release];[lib release];
    ObserveReceipt("selftest-released");
}
