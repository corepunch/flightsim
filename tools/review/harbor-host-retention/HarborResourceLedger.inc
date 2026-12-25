// Public native QA instrumentation. Device factories return their original +1 resource
// unchanged. Weak identity keys never keep a texture/buffer/heap alive. No swizzle in app.
#import <objc/runtime.h>
#import <IOSurface/IOSurface.h>
#import "TextureImages.h"
#import <execinfo.h>
#import <dlfcn.h>
#import <stdatomic.h>
#include <string.h>
typedef struct {uint32_t born,kind; uintptr_t pc[12];} HCreateSite;
static NSMapTable *HObserved,*HOldGeometry,*HOldElements;static _Atomic unsigned HStage;
static _Atomic uint64_t HCreated;
static void HTrack(id obj,unsigned kind){
 if(!obj||!HObserved)return;
 @autoreleasepool{
  // CPU only: never copy or retain the resource in the value.
  HCreateSite site={0};site.born=atomic_load(&HStage);site.kind=kind;void *pcs[15];int length=backtrace(pcs,15);
  for(int i=2;i<length && i-2<12;i++)site.pc[i-2]=(uintptr_t)pcs[i];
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
 for(int i=0;i<12&&site->pc[i];i++){
  Dl_info s={0};if(!dladdr((void*)site->pc[i],&s) || !s.dli_fname)continue;
  const char *path=s.dli_fname,*sym=s.dli_sname;
  if(strstr(path,"/Metal.framework")||strstr(path,"/MetalPerformanceShaders")||strstr(path,"/GPUParavirt")||strstr(path,"libobjc")||strstr(path,"dyld"))continue;
  NSString *module=[@(path) lastPathComponent];NSString *name=sym?@(sym):@"(unexported)";
  if([name containsString:@"HNew"]||[name containsString:@"HTrack"]||[name containsString:@"HStart"])continue;
  // Save project/framework symbols only (not app paths, addresses or asset data).
  if(![module isEqualToString:@"SceneKit"]&&![module isEqualToString:@"SpriteKit"]&&![module isEqualToString:@"review"]&&![module isEqualToString:@"KestrelFrontier"]&&![module isEqualToString:@"CoreImage"]&&![module isEqualToString:@"QuartzCore"]&&![module isEqualToString:@"MetalKit"]&&![module isEqualToString:@"ModelIO"])continue;
  [selected addObject:[NSString stringWithFormat:@"%@:%@",module,name]];if(selected.count>=4)break;
 }
 NSString *result=selected.count?[selected componentsJoinedByString:@" | "]:@"unresolved-native-caller";cache[key]=result;return result;
}
static void HAdd(NSMutableDictionary *d,NSString *k,uint64_t sz){
 NSMutableArray *v=d[k];if(!v){v=[@[@0,@0] mutableCopy];d[k]=v;}
 v[0]=@([v[0] unsignedLongLongValue]+1);v[1]=@([v[1] unsignedLongLongValue]+sz);
}
static void HSnapshot(NSString *out,NSString *stage,id<MTLDevice> d,SCNScene *scene){
 @autoreleasepool{
 NSHashTable *geo=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality],*mats=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
 __block uint64_t nodes=0,deadHidden=0,prims=0;[scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){nodes++;if(n.hidden)deadHidden++;
  SCNGeometry *g=n.geometry;if(!g)return;prims+=ReviewTriangles(g);if([geo containsObject:g])return;
  [geo addObject:g];for(SCNMaterial *m in g.materials)[mats addObject:m];}];
 NSMutableDictionary *inactive=[NSMutableDictionary new];
 if(HObserved){
   if(!HOldGeometry){
     HOldGeometry=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
     HOldElements=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
   }
   NSHashTable *elements=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
   [scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
      SCNGeometry *g=n.geometry;if(!g)return;
      NSString *name=n.name?:n.parentNode.name?:@"unnamed";NSString *tag=[name componentsSeparatedByString:@":"].firstObject;
      if(tag.length>40)tag=@"other";
      NSString *k=[NSString stringWithFormat:@"%u:%@",atomic_load(&HStage),tag];
      if(![HOldGeometry objectForKey:g])[HOldGeometry setObject:k forKey:g];
      for(SCNGeometryElement *e in g.geometryElements){[elements addObject:e];if(![HOldElements objectForKey:e])[HOldElements setObject:k forKey:e];}
   }];
   for(NSMapTable *index in @[HOldGeometry,HOldElements]){
      NSHashTable *live=index==HOldGeometry?geo:elements;
      NSString *kind=index==HOldGeometry?@"geometry":@"element";
      for(id item in index.keyEnumerator.allObjects)if(![live containsObject:item]){
        NSString *k=[NSString stringWithFormat:@"%@:%@",kind,[index objectForKey:item]];
        inactive[k]=@([inactive[k] unsignedLongValue]+1);
      }
   }
 }
 // Report a separate attached-to-scene view, never add it to device bytes. Some
 // materials lazily construct property wrappers: keep plain control free of this probe.
 NSMutableDictionary *attached=[NSMutableDictionary new];
 if(HObserved){
   NSHashTable *cg=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
   NSHashTable *mtl=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
   NSHashTable *images=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
   uint64_t cgBytes=0,mtlBytes=0;
   for(SCNMaterial *m in mats){
     for(SCNMaterialProperty *slot in @[m.diffuse,m.multiply,m.normal,m.emission,m.selfIllumination,m.ambient,m.specular,m.roughness,m.metalness,m.reflective,m.transparent]){
       id c=slot.contents;
       switch(RenderTextureRasterRepresentation(c)){
        case RenderTextureRasterCGImage: if(![cg containsObject:c]){[cg addObject:c];CGImageRef img=(__bridge CGImageRef)c;cgBytes+=CGImageGetBytesPerRow(img)*CGImageGetHeight(img);}break;
        case RenderTextureRasterMetal: if(![mtl containsObject:c]){[mtl addObject:c];mtlBytes+=[(id<MTLTexture>)c allocatedSize];}break;
        case RenderTextureRasterPlatformImage:[images addObject:c];break;
        default: break;
       }
     }
   }
   [attached addEntriesFromDictionary:@{@"cgImages":@(cg.count),@"cgNominalBytes":@(cgBytes),@"explicitMetalTextures":@(mtl.count),@"explicitMetalAllocatedBytes":@(mtlBytes),@"platformImages":@(images.count)}];
 }
 NSMutableDictionary *classes=[NSMutableDictionary new],*cohorts=[NSMutableDictionary new],*calls=[NSMutableDictionary new],*dims=[NSMutableDictionary new];
 uint64_t bytes=0,covered=0,excludedViews=0;NSDictionary *info=nil;
 NSMutableDictionary *siteNames=[NSMutableDictionary new];
 if(HObserved)@synchronized(HObserved){NSArray *alive=HObserved.keyEnumerator.allObjects;for(id resource in alive){
  NSData *stored=[HObserved objectForKey:resource];if(stored.length!=sizeof(HCreateSite))continue;const HCreateSite *site=stored.bytes;
  NSString *family;uint64_t n;NSString *dim=nil;
  if(site->kind==1){
   id<MTLTexture> tex=resource;if(tex.parentTexture || tex.buffer || tex.heap){excludedViews++;continue;} n=tex.allocatedSize;
   if(tex.usage&MTLTextureUsageRenderTarget)family=@"texture:target";else if(tex.textureType==MTLTextureTypeCube)family=@"texture:cube";else if(tex.textureType==MTLTextureType3D)family=@"texture:volume";else family=@"texture:sampled/other";
   dim=[NSString stringWithFormat:@"%@:%lux%lux%lu:fmt%lu:m%lu",family,(unsigned long)tex.width,(unsigned long)tex.height,(unsigned long)tex.depth,(unsigned long)tex.pixelFormat,(unsigned long)tex.mipmapLevelCount];
  }else if(site->kind==2){
   id<MTLBuffer> buf=resource;if(buf.heap){excludedViews++;continue;} n=buf.allocatedSize;family=@"buffer";
   NSUInteger len=buf.length;NSString *bin=len<=4096?@"≤4KiB":len<=16384?@"≤16KiB":len<=65536?@"≤64KiB":len<=262144?@"≤256KiB":len<=1048576?@"≤1MiB":@">1MiB";dim=[@"buffer:" stringByAppendingString:bin];
  }else if(site->kind==3){n=[(id<MTLHeap>)resource size];family=@"heap backing";dim=family;}
  else continue;
  bytes+=n;covered++;HAdd(classes,family,n);HAdd(dims,dim,n);HAdd(cohorts,[NSString stringWithFormat:@"%u:%@",site->born,family],n);
  NSString *stack=HFactoryClass(site,siteNames);HAdd(calls,[NSString stringWithFormat:@"%@ | %@",family,stack],n);
 }}
 info=@{@"stage":stage,@"weakPreviouslyAttachedNowDetached":inactive,@"attachedOwners":attached,@"engineURLCacheClassLinked":@(NSClassFromString(@"RenderTextures")!=Nil),@"deviceAllocated":@(d.currentAllocatedSize),@"observedBytes":@(bytes),@"observedCount":@(covered),@"excludedViews":@(excludedViews),@"everObserved":@(atomic_load(&HCreated)),@"classes":classes,@"birthCohorts":cohorts,@"dimensions":dims,@"creationSites":calls,@"rootNodes":@(nodes),@"hiddenNodes":@(deadHidden),@"uniqueGeometries":@(geo.count),@"uniqueMaterials":@(mats.count),@"primitiveInstances":@(prims)};
 NSData *data=[NSJSONSerialization dataWithJSONObject:info options:NSJSONWritingSortedKeys error:NULL];
 ReviewRequire([data writeToFile:[out stringByAppendingPathComponent:[stage stringByAppendingPathExtension:@"json"]] atomically:YES],@"write summary");
 printf("RESIDENT %s device=%lu observed=%llu live=%llu ever=%llu graphNodes=%llu geoms=%lu materials=%lu prims=%llu\n",stage.UTF8String,(unsigned long)d.currentAllocatedSize,bytes,covered,atomic_load(&HCreated),nodes,(unsigned long)geo.count,(unsigned long)mats.count,prims);
 }
}
