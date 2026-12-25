#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import "CityPropFile.h"
#import "SceneStatic.h"
#import "LCBuilding.h"
#define ReviewRequire(x,m) do { if(!(x)) { NSLog(@"failed: %@",(m)); exit(1); } } while(0)
#include "Observer.inc"
extern NSArray<SCNGeometry*> *LCPropModels(NSArray*,NSString*,NSDictionary*);
#include "NativePick.inc"
#include "CPUData.inc"
#include "Mixed.inc"
static void Add(NSMutableDictionary*d,NSString*k,id<MTLBuffer>b){
 NSArray*v=d[k]?:@[@0,@0,@0];d[k]=@[@([v[0] unsignedLongLongValue]+1),@([v[1] unsignedLongLongValue]+b.length),@([v[2] unsignedLongLongValue]+b.allocatedSize)];
}
// A byte-for-byte match against the original production geometry source or
// index data is stronger than a private-symbol guess. Never export bytes.
static NSMutableDictionary<NSNumber*,NSMutableArray<NSArray*>*>*Known;
static void Know(NSData *data,NSString *kind){
 if(!data.length)return;NSNumber*k=@(data.length);NSMutableArray*a=Known[k];
 if(!a)Known[k]=a=[NSMutableArray new];
 for(NSArray*row in a)if(row[0]==data&&[row[1]isEqual:kind])return;
 [a addObject:@[data,kind]];
}
static NSString*Match(id<MTLBuffer>b){
 if(!Known[@(b.length)]||b.storageMode==MTLStorageModePrivate||b.storageMode==MTLStorageModeMemoryless)return nil;
 const void *p=b.contents;if(!p)return nil;NSString*found=nil;
 for(NSArray*row in Known[@(b.length)])if(!memcmp(p,[row[0] bytes],b.length)){
   if(found&&![found isEqual:row[1]])return nil;
   found=row[1];
 }return found;
}
static void Save(NSString*file,id<MTLDevice>d,NSHashTable*owned,BOOL packed,NSString*stage){
 NSMutableDictionary *summary=[NSMutableDictionary new],*siteData=[NSMutableDictionary new],*cache=[NSMutableDictionary new];
 NSUInteger deviceBytes=d.currentAllocatedSize;
 @synchronized(HObserved){for(id obj in HObserved.keyEnumerator.allObjects){
  NSData*meta=[HObserved objectForKey:obj];const HCreateSite*site=meta.bytes;if(meta.length!=sizeof(*site)||site->kind!=2)continue;
  id<MTLBuffer>b=obj;NSString*c=HFactoryClass(site,cache),*family=@"other";
  if(b.heap)family=@"heap child (not separately additive)";
  else if([owned containsObject:b])family=@"prop:explicit-source";
  else if(Match(b))family=Match(b);
  else if([c containsString:@"bufferForSource:"])family=@"scenekit:vertex-source";
  else if([c containsString:@"bytesPerIndex:"])family=@"scenekit:index";
  Add(summary,family,b);Add(siteData,c,b);
 }}
 NSDictionary *out=@{@"mode":packed?@"packed":@"source",@"stage":stage,@"deviceAllocated":@(deviceBytes),@"families":summary,@"creationSites":siteData};
 NSData*j=[NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:NULL];ReviewRequire([j writeToFile:file atomically:YES],@"write measured ledger");NSLog(@"%@ %@ %@",out[@"mode"],stage,summary);
}
int main(int argc,char**argv){@autoreleasepool{
 ReviewRequire(argc==4,@"usage: root source|packed output");BOOL pack=!strcmp(argv[2],"packed");ReviewRequire(pack||!strcmp(argv[2],"source"),@"mode");
 NSURL*root=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSString*dir=@(argv[3]);id<MTLDevice>dev=MTLCreateSystemDefaultDevice();ReviewRequire(dev!=nil,@"need Metal");setenv("HARBOR_METAL_WEAK_LEDGER","1",1);HStart(dev);
 const char *flavor=getenv("HPR_LIGHT_CONTROL")?:"ambient";BOOL sun=!strcmp(flavor,"sun"),mask=!strcmp(flavor,"mask");
 SCNRenderer*r=[SCNRenderer rendererWithDevice:dev options:nil];r.autoenablesDefaultLighting=NO;SCNScene*s=SCNScene.scene;r.scene=s;s.background.contents=NSColor.blackColor;SCNNode*camera=SCNNode.node;camera.camera=SCNCamera.camera;camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=7.5;camera.position=SCNVector3Make(0,0,15);[s.rootNode addChildNode:camera];r.pointOfView=camera;
 SCNNode*light=SCNNode.node;light.light=SCNLight.light;light.light.type=SCNLightTypeAmbient;light.light.intensity=sun?180:850;[s.rootNode addChildNode:light];
 if(sun){SCNNode*key=SCNNode.node;key.light=SCNLight.light;key.light.type=SCNLightTypeDirectional;key.light.intensity=850;key.eulerAngles=SCNVector3Make(-.60,-.48,0);[s.rootNode addChildNode:key];}
 id<MTLCommandQueue>q=dev.newCommandQueue;MTLTextureDescriptor*x=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:960 height:720 mipmapped:NO];x.usage=MTLTextureUsageRenderTarget;x.storageMode=MTLStorageModeShared;id<MTLTexture> tex=[dev newTextureWithDescriptor:x];
 MTLTextureDescriptor*dd=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:960 height:720 mipmapped:NO];dd.storageMode=MTLStorageModePrivate;dd.usage=MTLTextureUsageRenderTarget;id<MTLTexture>depth=[dev newTextureWithDescriptor:dd];ReviewRequire(depth&&tex,@"real color/depth");
 void (^draw)(void)=^{@autoreleasepool{MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;pass.depthAttachment.clearDepth=1;
 pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;id<MTLCommandBuffer>cb=q.commandBuffer;[r renderAtTime:0 viewport:CGRectMake(0,0,960,720) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"native draw");}};
 Known=[NSMutableDictionary new];Frames=[NSMapTable weakToStrongObjectsMapTable];
 NSHashTable *explicit=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
 draw();Save([dir stringByAppendingPathComponent:@"before.json"],dev,explicit,pack,@"before");
 SCNNode*rootNode=SCNNode.node;[s.rootNode addChildNode:rootNode];NSArray*projects=[[NSFileManager.defaultManager subpathsAtPath:root.path] sortedArrayUsingSelector:@selector(compare:)];
 NSMutableDictionary *mountedGeometry=[NSMutableDictionary new],*mountedParents=[NSMutableDictionary new];NSUInteger parts=0,files=0,verts=0,indices=0,groups=0;NSMutableDictionary*mats=[NSMutableDictionary new];
 NSArray*names=@[@"wood1",@"wood2",@"steel",@"fabric",@"steel",@"iron",@"steel",@"black",@"brass",@"post",@"cream",@"green",@"red",@"blue",@"iron",@"steel"];
 for(unsigned i=0;i<19;++i){SCNMaterial*m=SCNMaterial.material;NSString*n=names[i%names.count];NSURL*t=[root URLByAppendingPathComponent:[NSString stringWithFormat:@"street-props/%@.jpg",n]];if(![NSFileManager.defaultManager fileExistsAtPath:t.path])t=[root URLByAppendingPathComponent:@"street-props/steel.jpg"];m.diffuse.contents=t;m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;m.diffuse.mipFilter=SCNFilterModeLinear;m.doubleSided=YES;m.lightingModelName=SCNLightingModelLambert;LCUseVertexVisibility(m,NO);
 if(mask){m.shaderModifiers=@{};m.lightingModelName=SCNLightingModelConstant;m.diffuse.contents=NSColor.whiteColor;m.emission.contents=NSColor.whiteColor;m.multiply.contents=NSColor.whiteColor;}
 mats[@(i)]=m;}
 for(NSString*f in projects)if([f.pathExtension isEqual:@"hprop"])@autoreleasepool{
   NSString*p=f.stringByDeletingPathExtension;NSArray*gs=pack?LCPackedPropFile(@[root],p,mats,dev):LCPropModels(@[root],p,mats);const char *cpu=getenv("HPR_CPU_U16_KIND");if(cpu){ReviewRequire(!pack,@"CPU probe starts from actual original nonposition streams");gs=U16Positions(gs,!strcmp(cpu,"normalized"));}const char *mix=getenv("HPR_MIXED");if(mix){ReviewRequire(!pack&&!cpu,@"one source model per arm");gs=Mixed(gs,dev,!strcmp(mix,"cpuuv"),explicit);}mountedGeometry[p]=gs;mountedParents[p]=[NSMutableArray new];files++;
   for(SCNGeometry*g in gs){SCNVector3 lo,hi;UFrame uf={0};BOOL cp=CPUFrame(g,&uf);if(cp){lo=SCNVector3FromFloat3(uf.low);hi=SCNVector3FromFloat3(uf.high);}else ReviewRequire(MeshStaticPropBounds(g,&lo,&hi),@"authored bounds");simd_float3 l=SCNVector3ToFloat3(lo),h=SCNVector3ToFloat3(hi),center=(l+h)*.5;float scale=.72f/fmaxf(.001f,simd_reduce_max(h-l));SCNNode*n=cp?CPUNode(g,uf):pack?MeshStaticPropNode(g):[SCNNode nodeWithGeometry:g];
     SCNNode*w=SCNNode.node;w.simdScale=(simd_float3){scale,scale,scale};w.simdPosition=(simd_float3){(parts%12)-5.5f,5.5f-(parts/12),0}-center*scale;[w addChildNode:n];[rootNode addChildNode:w];[mountedParents[p] addObject:w];
     if(!pack)for(SCNGeometrySource*src in g.geometrySources){
       Know(src.data,@"scenekit:vertex-source");
       if([src.semantic isEqual:SCNGeometrySourceSemanticVertex]&&src.dataStride==32 && src.dataOffset+src.vectorCount*32<=src.data.length) Know([src.data subdataWithRange:NSMakeRange(src.dataOffset,src.vectorCount*32)],@"scenekit:vertex-source");
     }
     for(SCNGeometryElement*e in g.geometryElements)Know(e.data,@"scenekit:index");
     MeshStaticPropStream*typed=MeshStaticPropData(g);if(typed)[explicit addObject:typed.buffer];parts++;verts+=typed?typed.count:[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;groups+=g.geometryElementCount;for(SCNGeometryElement*e in g.geometryElements)indices+=e.primitiveCount*3;
   }
 }
 ReviewRequire(files==72&&parts==143&&verts==79674&&groups==455&&indices==163170,@"real stock fixtures/topology");ReviewRequire(explicit.count==((pack||getenv("HPR_MIXED"))?72:0),@"genuine source owners");
 // Attribution experiment only. Both variants keep the exact 19 palette objects.
 // The source arm adds one whole wrapped texture repeat; the packed arm moves
 // the exact static 1/512 decode into the common geometry recipe instead of
 // mutating every material's transform. No per-draw source/uniform allocation.
 BOOL uvTrial=getenv("HPR_UV_CONTROL")!=NULL;
 if(uvTrial)for(SCNMaterial *m in mats.allValues){
    if(!pack){m.diffuse.contentsTransform=SCNMatrix4MakeTranslation(1,0,0);}
    else{
       // Never set contentsTransform, even to identity. The loader is explicitly bypassed
       // only in this experimental arm by the QA-applied function guard.
       NSMutableDictionary *mods=[m.shaderModifiers mutableCopy];
       NSString *key=SCNShaderModifierEntryPointGeometry;
       mods[key]=[mods[key] stringByAppendingString:@"\n_geometry.texcoords[0] *= (1.0 / 512.0);"];
       m.shaderModifiers=mods;
    }
 }
 [SCNTransaction flush];ReviewRequire([r prepareObject:s shouldAbortBlock:nil],@"native prepare");for(int k=0;k<4;k++)draw();
 Save([dir stringByAppendingPathComponent:@"mounted.json"],dev,explicit,pack,@"mounted");
 // Save the rendered image and quality witnesses after the owner census.
 if(getenv("HPR_PROBE_FRAME")){
    NSMutableData *px=[NSMutableData dataWithLength:(NSUInteger)960*720*4];
    [tex getBytes:px.mutableBytes bytesPerRow:960*4 fromRegion:MTLRegionMake2D(0,0,960,720) mipmapLevel:0];
    ReviewRequire([px writeToFile:[dir stringByAppendingPathComponent:@"frame.bgra"] atomically:YES],@"receipt pixels");

 }
 if(getenv("HPR_PROBE_PICK")){
    NSMutableDictionary *hits=[NSMutableDictionary new];
    for(NSString*f in projects)if([f.pathExtension isEqual:@"hprop"])@autoreleasepool{
       NSString*p=f.stringByDeletingPathExtension;
       // Use already mounted geometry from the stage; do not make replacement
       // geometry, CPU proxies, or new nodes with an alternate source stream.
       NSArray *actual=mountedGeometry[p];
       ReviewRequire(actual.count>0,@"no genuinely mounted source geometry");
       hits[p]=NativePropHits([root URLByAppendingPathComponent:f],actual,mountedParents[p]);
    }
    NSData *js=[NSJSONSerialization dataWithJSONObject:hits options:NSJSONWritingSortedKeys error:NULL];
    ReviewRequire([js writeToFile:[dir stringByAppendingPathComponent:@"picks.json"] atomically:YES],@"pick receipt");
 }
 NSLog(@"PASS %@ 72 real models, 143 LOD streams, 455 groups, 79,674 vertices, 163,170 indices",pack?@"packed":@"source");return 0;
}}
