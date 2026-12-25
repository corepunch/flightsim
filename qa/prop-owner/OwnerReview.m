#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CommonCrypto/CommonDigest.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import "CityRender.h"
#import "Common.h"
#define CHECK(v) do {if(!(v)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#v);exit(1);}}while(0)
enum {W=768,H=576};
typedef struct {uint64_t bytes,blocks,footprint,device;} Memo;
static Memo Memory(id<MTLDevice>d){ malloc_statistics_t s={};malloc_zone_statistics(NULL,&s);
 task_vm_info_data_t t={};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&t,&n)==KERN_SUCCESS);
 return (Memo){s.size_in_use,s.blocks_in_use,t.phys_footprint,d.currentAllocatedSize};
}
static NSDictionary *Stats(Memo x){return @{@"heapBytes":@(x.bytes),@"heapBlocks":@(x.blocks),@"physicalFootprint":@(x.footprint),@"metalDeviceBytes":@(x.device)};}
static NSUInteger Count(NSHashTable*t){@autoreleasepool{return t.allObjects.count;}}
static NSString *Hash(NSData*d){unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(d.bytes,(CC_LONG)d.length,digest);NSMutableString*s=[NSMutableString string];for(int i=0;i<32;i++)[s appendFormat:@"%02x",digest[i]];return s.copy;}
static void WriteJSON(id a,NSURL*u){NSData*d=[NSJSONSerialization dataWithJSONObject:a options:NSJSONWritingSortedKeys error:NULL];CHECK(d&&[d writeToURL:u atomically:YES]);}
static NSArray<NSString*>* Names(NSURL*data){
 NSMutableSet *out=[NSMutableSet new];for(NSString *folder in @[@"street-props",@"waterfront",@"coast",@"industrial"]){
  NSURL*u=[data URLByAppendingPathComponent:folder];NSArray *names=[NSFileManager.defaultManager contentsOfDirectoryAtPath:u.path error:NULL];CHECK(names);
  for(NSString*p in names)if([p.pathExtension isEqual:@"hprop"]){NSString*m=p.stringByDeletingPathExtension;
     if(![m isEqual:@"container20"]&&![m isEqual:@"container40"]){CHECK(![out containsObject:m]);[out addObject:m];}}
 }for(int i=0;i<8;i++)[out addObject:[NSString stringWithFormat:@"container%d",i]];return [out.allObjects sortedArrayUsingSelector:@selector(compare:)];
}
static uint64_t ImageBytes(NSArray<SCNMaterial*>*materials){
 NSHashTable *imgs=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
 for(SCNMaterial*m in materials)for(SCNMaterialProperty*p in @[m.diffuse,m.emission])if(p.contents&&![p.contents isKindOfClass:NSColor.class]&&CFGetTypeID((__bridge CFTypeRef)p.contents)==CGImageGetTypeID())[imgs addObject:p.contents];
 uint64_t bytes=0;for(id im in imgs){CGImageRef x=(__bridge CGImageRef)im;bytes+=CGImageGetBytesPerRow(x)*CGImageGetHeight(x);}return bytes;
}
static NSArray *LevelSignature(SCNGeometry*g,NSHashTable*mats,NSHashTable*meshes,NSMutableDictionary*frames){
 [meshes addObject:g];NSMutableArray*a=[NSMutableArray array];
 for(SCNGeometrySource*x in g.geometrySources){
    [a addObject:@[x.semantic,@(x.vectorCount),@(x.dataOffset),@(x.dataStride),@(x.componentsPerVector),@(x.bytesPerComponent),Hash(x.data)]];
 }
 for(NSUInteger i=0;i<g.geometryElementCount;i++){
   SCNGeometryElement*e=g.geometryElements[i];SCNMaterial*m=g.materials[i];[mats addObject:m];
   NSMutableArray *sig=[NSMutableArray arrayWithArray:@[m.name?:@"",m.lightingModelName,@(e.primitiveCount),@(e.bytesPerIndex),Hash(e.data),m.shaderModifiers?:@{},@(m.doubleSided),@(m.locksAmbientWithDiffuse)]];
   for(SCNMaterialProperty*p in @[m.diffuse,m.emission,m.multiply]) {
     SCNMatrix4 x=p.contentsTransform;NSArray *tr=@[@(x.m11),@(x.m12),@(x.m13),@(x.m14),@(x.m21),@(x.m22),@(x.m23),@(x.m24),@(x.m31),@(x.m32),@(x.m33),@(x.m34),@(x.m41),@(x.m42),@(x.m43),@(x.m44)];
     NSString*surface=@"none";
     if(p.contents&&![p.contents isKindOfClass:NSColor.class]&&CFGetTypeID((__bridge CFTypeRef)p.contents)==CGImageGetTypeID()){
       CGImageRef im=(__bridge CGImageRef)p.contents;NSValue *key=[NSValue valueWithNonretainedObject:p.contents];NSString *identity=frames[key];
       if(!identity){CFDataRef b=CGDataProviderCopyData(CGImageGetDataProvider(im));CHECK(b);identity=[NSString stringWithFormat:@"%zux%zu:%@",CGImageGetWidth(im),CGImageGetHeight(im),Hash((__bridge NSData*)b)];CFRelease(b);frames[key]=identity;}surface=identity;
     }else if([p.contents isKindOfClass:NSColor.class]){NSColor*c=[p.contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace];CHECK(c);surface=[NSString stringWithFormat:@"rgba:%.9g,%.9g,%.9g,%.9g",c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent];}
     [sig addObject:@[surface,@(p.intensity),@(p.wrapS),@(p.wrapT),@(p.minificationFilter),@(p.magnificationFilter),@(p.mipFilter),@(p.maxAnisotropy),tr]];
   }
   [a addObject:sig];
 }return a;
}
static SCNMaterial *Lens(SCNGeometry*g){for(SCNMaterial*m in g.materials)if([m.name isEqual:@"lampLens"])return m;return nil;}
static void DrawMountedModels(id<MTLDevice>dev,NSDictionary *models,NSURL*out,int number,BOOL capture){
 NSArray*show=@[@"lampCobra",@"hydrant",@"container2",@"gantry",@"vendorCart",@"industrialTankTall",@"parkPergola",@"wheelieBin",@"parasol",@"bench",@"launchPier",@"bikeRack"];
 SCNScene*scene=SCNScene.scene;scene.background.contents=[NSColor colorWithRed:.055 green:.070 blue:.085 alpha:1];
 SCNNode*camera=SCNNode.node;camera.camera=SCNCamera.camera;camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=3.65;camera.simdPosition=(simd_float3){0,0,9};camera.camera.zNear=.01;camera.camera.zFar=100;[scene.rootNode addChildNode:camera];
 SCNNode*ambient=SCNNode.node;ambient.light=SCNLight.light;ambient.light.type=SCNLightTypeAmbient;ambient.light.intensity=450;[scene.rootNode addChildNode:ambient];
 SCNNode*sun=SCNNode.node;sun.light=SCNLight.light;sun.light.type=SCNLightTypeDirectional;sun.light.intensity=850;sun.eulerAngles=SCNVector3Make(-.60,-.48,0);[scene.rootNode addChildNode:sun];
 SCNRenderer*r=[SCNRenderer rendererWithDevice:dev options:nil];r.scene=scene;r.pointOfView=camera;r.autoenablesDefaultLighting=NO;
 MTLTextureDescriptor*desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:W height:H mipmapped:NO];desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>target=[dev newTextureWithDescriptor:desc];
 MTLTextureDescriptor*dd=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:W height:H mipmapped:NO];dd.storageMode=MTLStorageModePrivate;dd.usage=MTLTextureUsageRenderTarget;id<MTLTexture>depth=[dev newTextureWithDescriptor:dd];id<MTLCommandQueue>q=[dev newCommandQueue];CHECK(r&&target&&depth&&q);
 for(int lod=0;lod<2;lod++)@autoreleasepool{
  NSMutableArray*nodes=[NSMutableArray array];NSUInteger i=0;
  for(NSString *name in show){SCNGeometry*near=models[name];CHECK(near);SCNGeometry*g=lod&&near.levelsOfDetail.firstObject.geometry?near.levelsOfDetail.firstObject.geometry:near;
   SCNVector3 a,b;CHECK([g getBoundingBoxMin:&a max:&b]);simd_float3 lo=SCNVector3ToFloat3(a),hi=SCNVector3ToFloat3(b),c=(lo+hi)*.5f;
   float size=MAX(hi.x-lo.x,MAX(hi.y-lo.y,hi.z-lo.z));CHECK(size>0);SCNNode*p=SCNNode.node,*n=[SCNNode nodeWithGeometry:g];
   n.simdPosition=-c;[p addChildNode:n];float scale=1.60f/size;p.simdScale=(simd_float3){scale,scale,scale};p.eulerAngles=SCNVector3Make(.15,.55,0);
   p.simdPosition=(simd_float3){(float)(i%4)*2.02f-3.03f,2.1f-(float)(i/4)*2.08f,0};[scene.rootNode addChildNode:p];[nodes addObject:p];i++;
  }
  [SCNTransaction flush];MTLRenderPassDescriptor*pass=MTLRenderPassDescriptor.renderPassDescriptor;pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;pass.depthAttachment.clearDepth=1;
  for(int j=0;j<3;j++){id<MTLCommandBuffer>cb=q.commandBuffer;[r renderAtTime:1 viewport:CGRectMake(0,0,W,H) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];CHECK(cb.status==MTLCommandBufferStatusCompleted);}
  if(capture){NSMutableData*img=[NSMutableData dataWithLength:(NSUInteger)W*H*4];[target getBytes:img.mutableBytes bytesPerRow:4*W fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
  NSString *filename=[NSString stringWithFormat:@"%d-%d.bgra",number,lod];
  CHECK([img writeToURL:[out URLByAppendingPathComponent:filename] atomically:YES]);}for(SCNNode *p in nodes)[p removeFromParentNode];
 }
 r.scene=nil;r.pointOfView=nil;[SCNTransaction flush];
}
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==4);FSSetGame(@"HarborDistrict");NSURL*data=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];bool pics=atoi(argv[3]);NSArray*names=Names(data);CHECK(names.count>=65);id<MTLDevice>d=MTLCreateSystemDefaultDevice();CHECK(d);
 NSMutableArray*all=[NSMutableArray new];
 for(int cycle=0;cycle<3;cycle++){
   NSHashTable*mats=[NSHashTable weakObjectsHashTable],*meshes=[NSHashTable weakObjectsHashTable];NSMutableDictionary*record=[NSMutableDictionary new];record[@"before"]=Stats(Memory(d));record[@"names"]=@(names.count);
   @autoreleasepool{
     NSArray*roots=@[data];NSMutableDictionary*models=[NSMutableDictionary new];
#if SCOPED
     LCStreetPropCatalog*catalog=[[LCStreetPropCatalog alloc] initWithRoots:roots];
#endif
     @autoreleasepool{NSMutableDictionary*signatures=[NSMutableDictionary new],*images=[NSMutableDictionary new];
     for(NSString*n in names)@autoreleasepool{
#if SCOPED
       SCNGeometry*g=[catalog geometryNamed:n];CHECK(g==[catalog geometryNamed:n]);
#else
       SCNGeometry*g=LCStreetProp(roots,n);
#endif
       CHECK(g);models[n]=g;NSMutableArray*levels=[NSMutableArray new];
       [levels addObject:LevelSignature(g,mats,meshes,images)];
       for(SCNLevelOfDetail*l in g.levelsOfDetail){[levels addObject:@[@(l.worldSpaceDistance),LevelSignature(l.geometry,mats,meshes,images)]];}
       signatures[n]=levels;
     }
     record[@"semanticDigest"]=Hash([NSJSONSerialization dataWithJSONObject:signatures options:NSJSONWritingSortedKeys error:NULL]);record[@"mountedModels"]=@(Count(meshes));record[@"mountedMaterials"]=@(Count(mats));record[@"mountedImagePayload"]=@(ImageBytes(mats.allObjects));
     // Drop inspection strings/maps before measuring mounted memory. Do not retain source models in the receipt.
     }
     // No-readback controls must still be real rendered presentations. An
     // uncommitted geometry-only construction leaves SceneKit transactions
     // holding every source until the first frame; that is not game teardown.
     DrawMountedModels(d,models,out,cycle,pics);
     record[@"mounted"]=Stats(Memory(d));
#if SCOPED
     // Two live presentations must own independent shutters; don't disable the originals.
     @autoreleasepool {
       LCStreetPropCatalog*other=[[LCStreetPropCatalog alloc] initWithRoots:roots];SCNMaterial*a=Lens(models[@"lamp"]),*b=Lens([other geometryNamed:@"lamp"]);CHECK(a&&b&&a!=b&&a.emission.contents==a.diffuse.contents&&b.emission.contents==b.diffuse.contents);
       [catalog setLampIntensity:1.15f];[other setLampIntensity:0];CHECK(fabs(a.emission.intensity-1.15)<.00001&&b.emission.intensity==0);
     }
#endif
   }
   record[@"after"]=Stats(Memory(d));record[@"heldMaterials"]=@(Count(mats));record[@"heldGeometry"]=@(Count(meshes));
   @autoreleasepool{record[@"heldNominalImageBytes"]=@(ImageBytes(mats.allObjects));}
   [all addObject:record];printf("cycle %d models=%s materials %s -> %s geometry %s -> %s\n",cycle,[record[@"names"] description].UTF8String,[record[@"mountedMaterials"] description].UTF8String,[record[@"heldMaterials"] description].UTF8String,[record[@"mountedModels"] description].UTF8String,[record[@"heldGeometry"] description].UTF8String);
 }
 WriteJSON(all,[out URLByAppendingPathComponent:@"ownership.json"]);return 0;
}}
