// Public native QA instrumentation. Device factories return their original +1 resource
// unchanged. Weak identity keys never keep a texture/buffer/heap alive. No swizzle in app.
#import <objc/runtime.h>
#import <IOSurface/IOSurface.h>

#import <execinfo.h>
#import <dlfcn.h>
#import <stdatomic.h>
#include <string.h>
typedef struct {uint32_t born,kind; uintptr_t pc[32];} HCreateSite;
static NSMapTable *HObserved,*HOldGeometry,*HOldElements;static _Atomic unsigned HStage;
static _Atomic uint64_t HCreated;
static void HTrack(id obj,unsigned kind){
 if(!obj||!HObserved)return;
 @autoreleasepool{
  // CPU only: never copy or retain the resource in the value.
  HCreateSite site={0};site.born=atomic_load(&HStage);site.kind=kind;void *pcs[35];int length=backtrace(pcs,35);
  for(int i=2;i<length && i-2<32;i++)site.pc[i-2]=(uintptr_t)pcs[i];
  @synchronized(HObserved){if([HObserved objectForKey:obj])return;
    [HObserved setObject:[NSData dataWithBytes:&site length:sizeof(site)] forKey:obj];atomic_fetch_add(&HCreated,1);}
 }
}
#define HOOKRET __attribute__((ns_returns_retained))
typedef id (*HTexFn)(id,SEL,MTLTextureDescriptor*) HOOKRET;
typedef id (*HBufFn)(id,SEL,NSUInteger,MTLResourceOptions) HOOKRET;
typedef id (*HBytesFn)(id,SEL,const void*,NSUInteger,MTLResourceOptions) HOOKRET;
typedef id (*HNoCopyFn)(id,SEL,void*,NSUInteger,MTLResourceOptions,void(^)(void*,NSUInteger)) HOOKRET;
typedef id (*HHeapFn)(id,SEL,MTLHeapDescriptor*) HOOKRET;
typedef id (*HSurfaceFn)(id,SEL,MTLTextureDescriptor*,IOSurfaceRef,NSUInteger) HOOKRET;
static HTexFn HOrigTex;static HBufFn HOrigBuf;static HBytesFn HOrigBytes;static HNoCopyFn HOrigNoCopy;static HHeapFn HOrigHeap;static HSurfaceFn HOrigSurface;
static id HOOKRET HNewTex(id o,SEL s,MTLTextureDescriptor*d){id r=HOrigTex(o,s,d);HTrack(r,1);return r;}
static id HOOKRET HNewSurface(id o,SEL s,MTLTextureDescriptor*d,IOSurfaceRef i,NSUInteger p){id r=HOrigSurface(o,s,d,i,p);HTrack(r,1);return r;}
static id HOOKRET HNewBuf(id o,SEL s,NSUInteger n,MTLResourceOptions p){id r=HOrigBuf(o,s,n,p);HTrack(r,2);return r;}
static id HOOKRET HNewBytes(id o,SEL s,const void *x,NSUInteger n,MTLResourceOptions p){id r=HOrigBytes(o,s,x,n,p);HTrack(r,2);return r;}
static id HOOKRET HNewNoCopy(id o,SEL s,void *x,NSUInteger n,MTLResourceOptions p,void(^release)(void*,NSUInteger)){id r=HOrigNoCopy(o,s,x,n,p,release);HTrack(r,2);return r;}
static id HOOKRET HNewHeap(id o,SEL s,MTLHeapDescriptor*d){id r=HOrigHeap(o,s,d);HTrack(r,3);return r;}
static IMP HHook(Class c,SEL s,IMP impl){Method m=class_getInstanceMethod(c,s);if(!m)return NULL;
 IMP orig=method_getImplementation(m);class_replaceMethod(c,s,impl,method_getTypeEncoding(m));return orig;}
static void HStart(id<MTLDevice> d){
 if(!getenv("HARBOR_METAL_WEAK_LEDGER"))return;
 HObserved=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
 Class c=object_getClass(d);HOrigTex=(HTexFn)HHook(c,@selector(newTextureWithDescriptor:),(IMP)HNewTex);
 HOrigSurface=(HSurfaceFn)HHook(c,@selector(newTextureWithDescriptor:iosurface:plane:),(IMP)HNewSurface);
 HOrigBuf=(HBufFn)HHook(c,@selector(newBufferWithLength:options:),(IMP)HNewBuf);
 HOrigBytes=(HBytesFn)HHook(c,@selector(newBufferWithBytes:length:options:),(IMP)HNewBytes);
 HOrigNoCopy=(HNoCopyFn)HHook(c,@selector(newBufferWithBytesNoCopy:length:options:deallocator:),(IMP)HNewNoCopy);
 HOrigHeap=(HHeapFn)HHook(c,@selector(newHeapWithDescriptor:),(IMP)HNewHeap);
 ReviewRequire(HOrigTex && HOrigBuf && HOrigBytes,@"native public Metal factory hooks unavailable");
 // Self-test after autorelease pool drain: registry cannot own a resource.
 __weak id weak=nil;
 @autoreleasepool{id<MTLBuffer> b=[d newBufferWithLength:4096 options:MTLResourceStorageModeShared];weak=b;
  ReviewRequire(b!=nil && [HObserved objectForKey:b]!=nil,@"observer failed to identify known allocation");}
 ReviewRequire(weak==nil,@"observer kept resource alive");
}
static NSString *HFactoryClass(const HCreateSite *site,NSMutableDictionary *cache){
 NSData *key=[NSData dataWithBytes:site->pc length:sizeof(site->pc)];NSString *found=cache[key];if(found)return found;
 NSMutableArray *selected=[NSMutableArray new]; 
 for(int i=0;i<32&&site->pc[i];i++){
  Dl_info s={0};if(!dladdr((void*)site->pc[i],&s) || !s.dli_fname)continue;
  const char *path=s.dli_fname,*sym=s.dli_sname;
  if(strstr(path,"/Metal.framework")||strstr(path,"/MetalPerformanceShaders")||strstr(path,"/GPUParavirt")||strstr(path,"libobjc")||strstr(path,"dyld"))continue;
  NSString *module=[@(path) lastPathComponent];NSString *name=sym?@(sym):@"(unexported)";
  if([name containsString:@"HNew"]||[name containsString:@"HTrack"]||[name containsString:@"HStart"])continue;
  // Save project/framework symbols only (not app paths, addresses or asset data).
  if(![module isEqualToString:@"SceneKit"]&&![module isEqualToString:@"SpriteKit"]&&![module isEqualToString:@"review"]&&![module isEqualToString:@"KestrelFrontier"]&&![module isEqualToString:@"CoreImage"]&&![module isEqualToString:@"QuartzCore"]&&![module isEqualToString:@"MetalKit"]&&![module isEqualToString:@"ModelIO"])continue;
  [selected addObject:[NSString stringWithFormat:@"%@:%@",module,name]];if(selected.count>=10)break;
 }
 NSString *result=selected.count?[selected componentsJoinedByString:@" | "]:@"unresolved-native-caller";cache[key]=result;return result;
}

