// Isolated admission test, not a city implementation. Uses original public
// indexed parking-fleet meshes, original material partitions and geometry.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "Mesh.h"
static void need(BOOL v,NSString *m){if(!v)[NSException raise:@"IndexProof" format:@"%@",m];}
static SCNGeometrySource *source(NSArray *values,NSString *semantic,NSUInteger width){
 NSUInteger n=values.count;need(n&&!(n%width),@"source width");
 NSMutableData *d=[NSMutableData dataWithLength:n*4];float *v=d.mutableBytes;
 for(NSUInteger i=0;i<n;i++)v[i]=[values[i] floatValue];
 return [SCNGeometrySource geometrySourceWithData:d semantic:semantic vectorCount:n/width floatComponents:YES componentsPerVector:width bytesPerComponent:4 dataOffset:0 dataStride:4*width];
}
static NSData *indices(NSDictionary *part){
 NSArray *arr=part[@"indices"];NSUInteger n=arr.count,verts=[part[@"positions"]count]/3;
 need(n&&!(n%3)&&verts<=65536,@"stock mesh triangle/u16 bounds");NSMutableData *d=[NSMutableData dataWithLength:n*2];
 uint16_t *v=d.mutableBytes;for(NSUInteger i=0;i<n;i++){NSUInteger ix=[arr[i]unsignedLongValue];need(ix<verts,@"index overflow");v[i]=(uint16_t)ix;}return d;
}
static void render(SCNRenderer *r,id<MTLCommandQueue> q,id<MTLTexture> tex,NSString *f){
 [SCNTransaction flush];MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];p.colorAttachments[0].texture=tex;p.colorAttachments[0].loadAction=MTLLoadActionClear;p.colorAttachments[0].storeAction=MTLStoreActionStore;p.colorAttachments[0].clearColor=MTLClearColorMake(.1,.13,.16,1);
 for(int j=0;j<4;j++){@autoreleasepool{id<MTLCommandBuffer> cb=q.commandBuffer;[r renderAtTime:0 viewport:CGRectMake(0,0,tex.width,tex.height) commandBuffer:cb passDescriptor:p];[cb commit];[cb waitUntilCompleted];need(cb.status==MTLCommandBufferStatusCompleted,@"native draw");}}
 NSMutableData *raw=[NSMutableData dataWithLength:tex.width*tex.height*4];[tex getBytes:raw.mutableBytes bytesPerRow:4*tex.width fromRegion:MTLRegionMake2D(0,0,tex.width,tex.height) mipmapLevel:0];need([raw writeToFile:f atomically:YES],@"frame");
}
int main(int argc,char **argv){@autoreleasepool{
 need(argc>=4,@"mode out one or more original mesh files");NSString *mode=@(argv[1]),*out=@(argv[2]);
 BOOL heapMode=[mode isEqual:@"heap"],direct=heapMode||[mode isEqual:@"independent"];
 id<MTLDevice>d=MTLCreateSystemDefaultDevice();need(d!=nil,@"Metal required");
 NSMutableArray *fleet=[NSMutableArray new],*allGroups=[NSMutableArray new];
 for(int i=3;i<argc;i++){NSString *f=@(argv[i]);NSDictionary *doc=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:f] options:0 error:NULL];
  NSMutableArray *parts=[NSMutableArray new];for(NSDictionary *s in doc[getenv("HQ_FAR_LOD")?@"farParts":@"parts"]){NSData *ix=indices(s);[allGroups addObject:ix];[parts addObject:@[s,ix]];}
  need(parts.count,@"original vehicle has no parts");[fleet addObject:@[[f.lastPathComponent stringByDeletingPathExtension],parts]];
 }
 MTLResourceOptions options=MTLResourceStorageModeShared;NSUInteger sum=0,logical=0;
 for(NSData *ix in allGroups){MTLSizeAndAlign a=[d heapBufferSizeAndAlignWithLength:ix.length options:options];need(a.align>0&&a.size>=ix.length,@"valid device heap alignment");sum=(sum+a.align-1)/a.align*a.align+a.size;logical+=ix.length;}
 NSUInteger base=d.currentAllocatedSize;
 id<MTLHeap> heap=nil;if(heapMode){MTLHeapDescriptor *desc=[MTLHeapDescriptor new];desc.storageMode=MTLStorageModeShared;desc.size=sum;heap=[d newHeapWithDescriptor:desc];need(heap!=nil,@"shared index heap unsupported; fail closed");}
 NSMutableArray *groups=[NSMutableArray new],*geometries=[NSMutableArray new];NSUInteger original=0,cpuBytesReadable=0,group=0;
 NSHashTable *weakPool=MeshCreateIndexPool16();
 NSMutableDictionary *canonical=[NSMutableDictionary new],*elements=[NSMutableDictionary new];
 NSHashTable *distinctElements=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
 NSHashTable *distinctData=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
 static const CGFloat colors[][3]={{.9,.27,.11},{.52,.83,.3},{.19,.53,.90},{.91,.73,.12},{.35,.24,.68},{.1,.69,.74},{.93,.48,.66},{.75,.71,.64}};
 for(NSArray *car in fleet){
  SCNNode *root=[SCNNode node];root.name=car[0];
  for(NSArray *pair in car[1]){
    NSDictionary *part=pair[0];NSData *ix=pair[1];NSUInteger n=ix.length/6;
    if([mode isEqual:@"shared-data"]||[mode isEqual:@"shared-element"]){NSData *existing=canonical[ix];if(existing)ix=existing;else{ix=[ix copy];canonical[ix]=ix;}}
    id<MTLBuffer>b=nil;if(direct){b=heapMode?[heap newBufferWithLength:ix.length options:options]:[d newBufferWithLength:ix.length options:options];need(b&&b.contents,@"native index storage");memcpy(b.contents,ix.bytes,ix.length);}
    SCNGeometryElement *e=[mode isEqual:@"shared-element"]?elements[ix]:nil;
    if([mode isEqual:@"bounded"])e=MeshPooledTriangleElement16(weakPool,ix);
    if(!e)e=direct?[SCNGeometryElement geometryElementWithBuffer:b primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:n bytesPerIndex:2]:[SCNGeometryElement geometryElementWithData:ix primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:n bytesPerIndex:2];
    if([mode isEqual:@"shared-element"])elements[ix]=e;
    [distinctElements addObject:e];[distinctData addObject:e.data];
    need(e&&e.primitiveCount==n&&e.bytesPerIndex==2,@"preserve true triangle count and index width");
    NSMutableArray *sources=[@[source(part[@"positions"],SCNGeometrySourceSemanticVertex,3),source(part[@"normals"],SCNGeometrySourceSemanticNormal,3)] mutableCopy];if([part[@"uvs"] count])[sources addObject:source(part[@"uvs"],SCNGeometrySourceSemanticTexcoord,2)];SCNGeometry *g=[SCNGeometry geometryWithSources:sources elements:@[e]];
    SCNMaterial *m=[SCNMaterial material];m.name=part[@"material"];m.lightingModelName=SCNLightingModelConstant;const CGFloat *c=colors[group++%8];m.diffuse.contents=[NSColor colorWithSRGBRed:c[0] green:c[1] blue:c[2] alpha:1];
    g.materials=@[m];SCNNode *node=[SCNNode nodeWithGeometry:g];node.name=part[@"material"];[root addChildNode:node];[groups addObject:@[e,ix]];original+=n;
  }
  [geometries addObject:root];
 }
 NSUInteger afterBuffer=d.currentAllocatedSize;
 // Store device bytes before asking for CPU index access. MeshReadIndex, face
 // picking and SceneKit's element semantics are part of the production contract.
 for(NSArray *pair in groups){SCNGeometryElement *e=pair[0];NSData *ix=pair[1];if([e.data isEqual:ix])cpuBytesReadable++;}
 SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.zNear=.01;cam.camera.zFar=100;cam.camera.fieldOfView=42;[scene.rootNode addChildNode:cam];
 SCNRenderer *r=[SCNRenderer rendererWithDevice:d options:nil];r.scene=scene;r.pointOfView=cam;id<MTLCommandQueue> q=d.newCommandQueue;
 MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:460 height:280 mipmapped:NO];td.usage=MTLTextureUsageRenderTarget;td.storageMode=MTLStorageModeShared;id<MTLTexture> target=[d newTextureWithDescriptor:td];
 NSMutableArray *hitRows=[NSMutableArray new];NSUInteger effective=0;
 for(SCNNode *car in geometries){@autoreleasepool{
  [scene.rootNode addChildNode:car];
  for(NSUInteger view=0;view<2;view++){
   cam.simdPosition=view?(simd_float3){-4,2.4,-5.7}:(simd_float3){4,2.4,5.7};[cam simdLookAt:(simd_float3){0,.7,0} up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
   render(r,q,target,[out stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%lu.rgba",car.name,(unsigned long)view]]);
  }
  for(int x=-2;x<=2;x++)for(int z=-3;z<=3;z++){
   SCNVector3 a=SCNVector3Make(x*.31,4,z*.48),b=SCNVector3Make(x*.31,-.5,z*.48);
   NSArray *hits=[car hitTestWithSegmentFromPoint:a toPoint:b options:@{SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest),SCNHitTestOptionBackFaceCulling:@NO}];SCNHitTestResult *hit=hits.firstObject;
   if(hit)effective++;[hitRows addObject:hit?@[car.name,@(x),@(z),hit.node.name?:@"unnamed",@(hit.geometryIndex),@(hit.faceIndex)]:@[car.name,@(x),@(z),@"miss"]];
  }
  [car removeFromParentNode];[SCNTransaction flush];
 }}
 NSDictionary *stats=@{@"mode":mode,@"uniqueElements":@(distinctElements.count),@"uniqueInputData":@(distinctData.count),@"models":@(fleet.count),@"groups":@(groups.count),@"triangles":@(original),@"logicalIndexBytes":@(logical),@"heapSizeAndAlignTotal":@(sum),@"physicalHeapSize":@(heap.size),@"deviceBefore":@(base),@"deviceAfterBuffers":@(afterBuffer),@"deviceAfterRendering":@(d.currentAllocatedSize),@"cpuReadableGroups":@(cpuBytesReadable),@"effectiveHits":@(effective),@"hitRows":hitRows};
 [[NSJSONSerialization dataWithJSONObject:stats options:NSJSONWritingSortedKeys error:NULL]writeToFile:[out stringByAppendingPathComponent:@"result.json"] atomically:YES];printf("INDEX groups=%lu tris=%lu cpuReadable=%lu hits=%lu physicalBufferDelta=%lu\n",(unsigned long)groups.count,(unsigned long)original,(unsigned long)cpuBytesReadable,(unsigned long)effective,(unsigned long)(afterBuffer-base));
 return 0;
}}
