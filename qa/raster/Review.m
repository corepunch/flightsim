#import <AppKit/AppKit.h>
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <ImageIO/ImageIO.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#include "Material.inc"
#define CHECK(v) do { if(!(v)){ fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#v);exit(1); } }while(0)
enum{W=768,H=576};
static NSDictionary* Metrics(id<MTLDevice>d){task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
 malloc_statistics_t h={};malloc_zone_statistics(NULL,&h);return @{@"phys":@(vm.phys_footprint),@"heap":@(h.size_in_use),@"device":@(d.currentAllocatedSize)};}
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==4);NSString*game=@(argv[1]),*out=@(argv[3]);NSString*folder=[@(argv[2]) stringByAppendingPathComponent:game];BOOL harbor=[game isEqual:@"harbor"];
 NSUInteger expected=harbor?36:28,slots=harbor?374:308;
 id<MTLDevice>d=MTLCreateSystemDefaultDevice();CHECK(d);id<MTLCommandQueue>q=d.newCommandQueue;
 SCNRenderer*r=[SCNRenderer rendererWithDevice:d options:nil];SCNScene*s=SCNScene.scene;r.scene=s;SCNNode*cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=3.15;cam.position=SCNVector3Make(0,0,10);[s.rootNode addChildNode:cam];r.pointOfView=cam;
 SCNNode*ambient=SCNNode.node;ambient.light=SCNLight.light;ambient.light.type=SCNLightTypeAmbient;ambient.light.intensity=850;[s.rootNode addChildNode:ambient];SCNNode*root=SCNNode.node;[s.rootNode addChildNode:root];
 MTLTextureDescriptor*desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture> tex=[d newTextureWithDescriptor:desc];
 void (^draw)(void)=^{@autoreleasepool{MTLRenderPassDescriptor*pass=MTLRenderPassDescriptor.renderPassDescriptor;pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;id<MTLCommandBuffer> cb=q.commandBuffer;[r renderAtTime:0 viewport:CGRectMake(0,0,W,H) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];CHECK(cb.status==MTLCommandBufferStatusCompleted);}};
 NSMutableDictionary*stages=[NSMutableDictionary new];draw();stages[@"empty"]=Metrics(d);
 NSMutableArray*actorSlots=[NSMutableArray new];NSUInteger apps=0,cgs=0;
 @autoreleasepool{
  NSMutableDictionary*images=[NSMutableDictionary new];NSMutableArray*unique=[NSMutableArray new];
  for(NSUInteger i=0;i<expected;i++){@autoreleasepool{NSString*f=[NSString stringWithFormat:@"%02lu.png",(unsigned long)i];NSData*x=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:f]];CHECK(x);NSDictionary*e=@{@"imageBytes":x};id k=DiffuseKey(e,images);CHECK(k&&SameDiffuseKey(k,DiffuseKey(@{@"imageBytes":[x mutableCopy]},images)));[unique addObject:k];if([k isKindOfClass:NSImage.class])apps++;else {CHECK(CFGetTypeID((__bridge CFTypeRef)k)==CGImageGetTypeID());cgs++;}}}
  CHECK(images.count==expected&&unique.count==expected);
  NSUInteger actors=harbor?37:28;
  // Slot-aligned handles alias distinct mutable recipes within each actor;
  // the actual pack does not create one SCNMaterial per triangle element.
  for(NSUInteger a=0;a<actors;a++) @autoreleasepool {
    NSUInteger j=a%expected, count=slots/actors+(a<slots%actors);NSMutableDictionary *recipes=[NSMutableDictionary new];
    BOOL hair=j>=(harbor?27:21)&&(harbor||j<expected-1);
    for(NSUInteger slot=0;slot<count;slot++){
      BOOL alpha=hair && slot%4!=3;NSDictionary*e=@{@"doubleSided":@(slot%5==1),@"alpha":alpha?@"blend":@"opaque"};uint8_t flags=MaterialFlags(e);
      SCNMaterial*m=recipes[@(flags)];if(!m){m=MakeActorMaterial(DiffuseContents(unique[j]),flags);recipes[@(flags)]=m;}
      CHECK(m.diffuse.contents==unique[j]&&m.diffuse.wrapT==SCNWrapModeClamp&&m.writesToDepthBuffer!=alpha);[actorSlots addObject:m];
      if(slot==0&&a<expected){SCNPlane*mesh=[SCNPlane planeWithWidth:.92 height:.92];mesh.materials=@[m];SCNNode*n=[SCNNode nodeWithGeometry:mesh];n.simdPosition=(simd_float3){(float)(j%6)-2.5f,2.5f-(float)(j/6),0};[root addChildNode:n];}
    }
  }
 }
 CHECK((apps==expected&&cgs==0)||(cgs==expected&&apps==0));stages[@"loaded"]=Metrics(d);
 CHECK([r prepareObject:s shouldAbortBlock:nil]);draw();draw();draw();stages[@"drawn"]=Metrics(d);
 for(int k=0;k<4;k++){@autoreleasepool{BOOL bright=k&1;cam.camera.orthographicScale=k<2?3.15:4.65; s.background.contents=bright?[NSColor colorWithRed:.83 green:.77 blue:.4 alpha:1]:[NSColor colorWithRed:.04 green:.1 blue:.22 alpha:1];draw();draw();
   NSMutableData*first=[NSMutableData dataWithLength:W*H*4],*again=[NSMutableData dataWithLength:W*H*4];[tex getBytes:first.mutableBytes bytesPerRow:4*W fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];draw();[tex getBytes:again.mutableBytes bytesPerRow:4*W fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];CHECK([first isEqual:again]);CHECK(([first writeToFile:[out stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.bgra",k]] atomically:YES]));
  }}
 stages[@"settled"]=Metrics(d);
 NSDictionary*j=@{@"mode":apps?@"NSImage":@"CGImage",@"game":game,@"unique":@(expected),@"slots":@(actorSlots.count),@"actualNSImage":@(apps),@"actualCGImage":@(cgs),@"stages":stages};
 CHECK([[NSJSONSerialization dataWithJSONObject:j options:NSJSONWritingSortedKeys error:NULL] writeToFile:[out stringByAppendingPathComponent:@"receipt.json"] atomically:YES]);
 NSLog(@"PASS %@ %@ %@ slots=%lu",game,j[@"mode"],stages,(unsigned long)actorSlots.count);return 0;
}}
