#import "Review.h"
#import "../../../games/harbor-district/cgame/HCharacterVisual.h"
#import "Common.h"
#import "../metal/CityMetal.h"
#import "../../mesh/Mesh.h"
#import <QuartzCore/QuartzCore.h>
#include <string.h>

static void SetFixtureActorShadowHull(SCNNode *node,float height,float radius) {
    static NSData *positions,*faces;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        simd_float3 points[18];
        RCFace triangles[32];
        for(unsigned i=0;i<8;i++) {
            float a=(float)(2*M_PI*i/8);
            points[i]=(simd_float3){radius*cosf(a),-height*.5f,radius*sinf(a)};
            points[i+8]=(simd_float3){radius*cosf(a),height*.5f,radius*sinf(a)};
        }
        points[16]=(simd_float3){0,-height*.5f,0};
        points[17]=(simd_float3){0,height*.5f,0};
        for(unsigned i=0;i<8;i++) {
            uint16_t j=(i+1)%8;
            triangles[4*i]=(RCFace){16,(uint16_t)i,j};
            triangles[4*i+1]=(RCFace){17,(uint16_t)(8+j),(uint16_t)(8+i)};
            triangles[4*i+2]=(RCFace){(uint16_t)i,(uint16_t)(8+i),j};
            triangles[4*i+3]=(RCFace){j,(uint16_t)(8+i),(uint16_t)(8+j)};
        }
        positions=[NSData dataWithBytes:points length:sizeof(points)];
        faces=[NSData dataWithBytes:triangles length:sizeof(triangles)];
    });
    MeshSetShadowHull(node,positions,faces);
}

// The lamp test needs moving occluders at the gameplay anchors. A shared
// opaque capsule keeps those occluders in both renders without any skin data.
@interface ShadowActor : NSObject <HCharacterVisual>
@property(nonatomic,strong) SCNCapsule *shape;
@property(nonatomic,strong) SCNNode *node;
@end
@implementation ShadowActor
- (float)presentationHeight { return (float)_shape.height; }
- (BOOL)resumePresentation {
    if (!_node) {
        _node = [SCNNode nodeWithGeometry:_shape];
        _node.simdPosition = (simd_float3){0,self.presentationHeight*.5f,0};
        _node.castsShadow = YES;
        SetFixtureActorShadowHull(_node,self.presentationHeight,.22f);
    }
    return YES;
}
- (BOOL)suspendPresentation { [_node removeFromParentNode]; _node = nil; return YES; }
- (void)setVisible:(BOOL)visible { _node.hidden = !visible; }
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    // Rigid actors follow the parent transform for every action.
    return YES;
}
- (int)footContacts { return 0; }
- (double)verticalMotionDuration:(NSString *)semantic { return 0; }
- (NSDictionary *)animationReceipt { return @{}; }
- (NSArray<SCNMaterial *> *)materialInstances { return _shape.materials; }
@end

@interface ShadowActors : NSObject <HCharacterVisualSource>
@end
@implementation ShadowActors {
    SCNCapsule *_shape;
}
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue { return YES; }
- (void)commitSkinning {}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                                clothVariant:(NSUInteger)variant presented:(BOOL)presented {
    if (!_shape) {
        _shape = [SCNCapsule capsuleWithCapRadius:.22 height:1.75];
        _shape.radialSegmentCount = 8;
        _shape.capSegmentCount = 2;
        _shape.heightSegmentCount = 1;
    }
    ShadowActor *actor = [ShadowActor new];
    actor.shape = _shape;
    if (presented) [actor resumePresentation];
    return actor;
}
@end

static double Render(WorldScene *worldScene,SCNRenderer *r,id<MTLCommandQueue> queue,
                     id<MTLTexture> tex,id<MTLTexture> depth,float time,void *bytes) {
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=tex;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.texture=depth;
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.storeAction=MTLStoreActionStore;
    pass.depthAttachment.clearDepth=0;
    id<MTLCommandBuffer> cb=queue.commandBuffer;
    [worldScene renderAtTime:time renderer:r bounds:CGRectMake(0,0,tex.width,tex.height)
                    commands:cb pass:pass];
    [cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"No frame");
    [tex getBytes:bytes bytesPerRow:4*tex.width fromRegion:MTLRegionMake2D(0,0,tex.width,tex.height) mipmapLevel:0];
    return (cb.GPUEndTime-cb.GPUStartTime)*1000;
}
static simd_float2 Project(SCNNode*cam,simd_float3 p,int w,int h) {
    simd_float4 local=simd_mul(simd_inverse(cam.simdWorldTransform),(simd_float4){p.x,p.y,p.z,1});
    float t=tanf(cam.camera.fieldOfView*M_PI/360),a=w/(float)h;
    return (simd_float2){w*.5f*(1+local.x/(-local.z*t*a))-.5f,h*.5f*(1-local.y/(-local.z*t))-.5f};
}
// Intersect the actual sloping street, preserving the fixture's sidewalk offset.
static simd_float3 Receiver(id<HCity> city,simd_float3 foot,simd_float3 ray,float shaftHeight) {
    NSNumber *origin=[city groundSurfaceAt:foot.xz];
    ReviewRequire(origin!=nil,@"Fixture missing ground");
    simd_float3 start=foot+(simd_float3){0,shaftHeight,0};
    float y=foot.y;
    for(int i=0;i<4;i++){
        simd_float3 hit=start+ray*((y-start.y)/ray.y);
        NSNumber *bed=[city groundSurfaceAt:hit.xz];
        ReviewRequire(bed!=nil,@"Shadow witness missing ground");
        y=foot.y+bed.floatValue-origin.floatValue;
    }
    return start+ray*((y-start.y)/ray.y);
}

// Read the actual caster contribution, not the darkness of a photo texture.
// Project the mid-shaft onto the ground and sample a narrow band along it.
static float ShaftContrast(SCNNode *camera,simd_float3 first,simd_float3 last,
                          const uint8_t *lit,const uint8_t *control,int w,int h) {
    simd_float2 start=Project(camera,first,w,h),end=Project(camera,last,w,h);
    simd_float2 tangent=simd_normalize(end-start),normal={-tangent.y,tangent.x};
    float total=0;
    for(int k=0;k<24;k++){
        simd_float2 p=simd_mix(start,end,k/23.f);
        float peak=0;
        for(int j=-4;j<=4;j++){
            simd_float2 s=p+normal*(float)j;
            int x=lroundf(s.x),y=lroundf(s.y);
            ReviewRequire(x>=0&&x<w&&y>=0&&y<h,@"Shadow witness left the view");
            size_t i=4*(y*w+x)+1;
            peak=fmaxf(peak,(int)control[i]-(int)lit[i]);
        }
        total+=peak;
    }
    return total/24;
}

static LCFixture *NearestStreetLamp(LCCityMap *city,simd_float2 anchor) {
    float distance=INFINITY;
    LCFixture *best=nil;
    simd_int2 cell=[city cell:anchor];
    NSMutableArray<LCFixture *> *fixtures=[NSMutableArray array];
    for(int z=MAX(0,cell.y-1);z<=MIN((int)city.grid.rows-1,cell.y+1);z++)
        for(int x=MAX(0,cell.x-1);x<=MIN((int)city.grid.columns-1,cell.x+1);x++)
        {
            NSInteger key=LCSurveyGridKey(city.grid,x,z);
            [fixtures addObjectsFromArray:[city fixturesForKey:key]];
            [fixtures addObjectsFromArray:[city streetlightsForKey:key]];
        }
    for(LCFixture *fixture in fixtures) {
        if(fixture.kind!=LCFixtureLamp)continue;
        float d=simd_distance(fixture.position.xz,anchor);
        if(d<distance){best=fixture;distance=d;}
    }
    ReviewRequire(best && distance<60,@"Missing real street lamp");
    return best;
}

@interface ShadowHarness : NSObject
@property(nonatomic,strong) HWorld *world;
@property(nonatomic,strong) WorldScene *worldScene;
@property(nonatomic,strong) HRenderer *view;
@property(nonatomic,strong) SCNRenderer *sceneRenderer;
@end
@implementation ShadowHarness @end

static ShadowHarness *MakeHarness(NSURL *map,id<MTLDevice> device,id<MTLCommandQueue> queue,BOOL fixtureActors) {
    ShadowHarness *h=[ShadowHarness new];
    h.world=ReviewWorld(map);
    SCNScene *scene=SCNScene.scene;
    SCNNode *camera=[SCNNode node];
    [scene.rootNode addChildNode:camera];
    h.worldScene=[[WorldScene alloc]initWithParent:scene.rootNode device:device];
    h.worldScene.supportsWorldPass=YES;
    h.worldScene.commandQueue=queue;
    h.view=fixtureActors
        ? [[HRenderer alloc]initWithWorld:h.world scene:scene camera:camera parent:scene.rootNode
                              worldScene:h.worldScene characters:[ShadowActors new]]
        : [[HRenderer alloc]initWithWorld:h.world scene:scene camera:camera parent:scene.rootNode worldScene:h.worldScene];
    ReviewRequire(h.view!=nil,@"Cannot initialize a production Metal city shadow world");
    ReviewRequire([h.worldScene.renderer respondsToSelector:@selector(encodeWorld:pass:camera:)],
                  @"The production Metal city world pass is unavailable");
    h.sceneRenderer=[SCNRenderer rendererWithDevice:device options:nil];
    h.sceneRenderer.scene=h.view.scene;
    h.sceneRenderer.pointOfView=h.view.camera;
    h.sceneRenderer.usesReverseZ=YES;
    return h;
}

static void Link(NSURL *source,NSURL *destination) {
    NSError *error=nil;
    ReviewRequire([[NSFileManager defaultManager] createSymbolicLinkAtURL:destination
                                                      withDestinationURL:source error:&error],
                  [NSString stringWithFormat:@"Cannot link %@: %@",destination.path,error]);
}

static NSURL *ControlMap(NSURL *sourceMap,NSURL *temporaryRoot,NSArray<LCFixture *> *lamps) {
    ReviewRequire(lamps.count==2,@"Expected two measured lamp fixtures");
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *map=[[[temporaryRoot URLByAppendingPathComponent:@"data" isDirectory:YES]
                 URLByAppendingPathComponent:@"maps" isDirectory:YES]
                URLByAppendingPathComponent:sourceMap.lastPathComponent isDirectory:YES];
    NSError *error=nil;
    ReviewRequire([fm createDirectoryAtURL:map withIntermediateDirectories:YES attributes:nil error:&error],
                  [NSString stringWithFormat:@"Cannot create control map: %@",error]);
    NSArray<NSURL *> *mapFiles=[fm contentsOfDirectoryAtURL:sourceMap includingPropertiesForKeys:nil
                                                    options:NSDirectoryEnumerationSkipsHiddenFiles error:&error];
    ReviewRequire(mapFiles!=nil,[NSString stringWithFormat:@"Cannot read map inputs: %@",error]);
    for(NSURL *source in mapFiles) {
        if([source.lastPathComponent isEqual:@"metal"])continue;
        Link(source,[map URLByAppendingPathComponent:source.lastPathComponent]);
    }

    NSURL *resource=[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"city" isDirectory:YES];
    NSURL *sourcePack=[resource URLByAppendingPathComponent:sourceMap.lastPathComponent isDirectory:YES];
    NSURL *targetPack=[map URLByAppendingPathComponent:@"metal" isDirectory:YES];
    ReviewRequire([fm createDirectoryAtURL:targetPack withIntermediateDirectories:YES attributes:nil error:&error],
                  [NSString stringWithFormat:@"Cannot create control pack: %@",error]);
    NSURL *sourceIndex=[sourcePack URLByAppendingPathComponent:@"world.bin"];
    NSMutableData *index=[[NSData dataWithContentsOfURL:sourceIndex options:0 error:&error] mutableCopy];
    ReviewRequire(index!=nil,[NSString stringWithFormat:@"Cannot read packed city index %@: %@",sourceIndex.path,error]);
    ReviewRequire(index.length>=sizeof(RCPWorld),@"Packed city index is truncated");
    RCPWorld header;
    memcpy(&header,index.bytes,sizeof(header));
    NSUInteger cells=(NSUInteger)header.columns*header.rows;
    uint64_t expected=sizeof(RCPWorld)+(uint64_t)(cells+1)*sizeof(RCPSlice)+
        (uint64_t)header.meshCount*sizeof(RCPMeshInfo)+(uint64_t)header.itemCount*sizeof(RCPItem);
    ReviewRequire(header.magic==RCPMagic && cells && expected==index.length,@"Packed city index is malformed");
    NSUInteger offset=sizeof(RCPWorld)+(cells+1)*sizeof(RCPSlice)+(NSUInteger)header.meshCount*sizeof(RCPMeshInfo);
    RCPItem *items=(RCPItem *)((uint8_t *)index.mutableBytes+offset);
    NSUInteger matched[2]={0},disabled[2]={0};
    for(NSUInteger i=0;i<header.itemCount;i++) {
        if(items[i].mesh==UINT32_MAX ||
           (items[i].layer!=RCPGlobal && items[i].layer!=RCPBase && items[i].layer!=RCPDetail))continue;
        simd_float3 origin={items[i].transform[3][0],items[i].transform[3][1],items[i].transform[3][2]};
        BOOL clear=NO,casts=items[i].castsShadow;
        for(NSUInteger lamp=0;lamp<lamps.count;lamp++) {
            if(simd_distance(origin,lamps[lamp].position)>.001f)continue;
            ++matched[lamp];
            if(casts){++disabled[lamp];clear=YES;}
        }
        if(clear)items[i].castsShadow=0;
    }
    for(NSUInteger lamp=0;lamp<lamps.count;lamp++)
        ReviewRequire(matched[lamp]>0 && disabled[lamp]>0,
                      [NSString stringWithFormat:@"No shadow-enabled packed fixture matched lamp %.2f,%.2f",
                       lamps[lamp].position.x,lamps[lamp].position.z]);
    printf("Control pack cleared %lu / %lu fixture shadow item(s) at the measured lamps\n",
           (unsigned long)disabled[0],(unsigned long)disabled[1]);
    NSArray<NSURL *> *packFiles=[fm contentsOfDirectoryAtURL:sourcePack includingPropertiesForKeys:nil
                                                     options:NSDirectoryEnumerationSkipsHiddenFiles error:&error];
    ReviewRequire(packFiles!=nil,[NSString stringWithFormat:@"Cannot read installed city pack: %@",error]);
    for(NSURL *source in packFiles) {
        if([source.lastPathComponent isEqual:@"world.bin"])continue;
        Link(source,[targetPack URLByAppendingPathComponent:source.lastPathComponent]);
    }
    NSURL *targetIndex=[targetPack URLByAppendingPathComponent:@"world.bin"];
    ReviewRequire([index writeToURL:targetIndex options:NSDataWritingAtomic error:&error],
                  [NSString stringWithFormat:@"Cannot write control city index: %@",error]);
    return map;
}

int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc>=2&&argc<=4,@"Expected cooked Harbor map [--oblique-only] [--fixture-actors]");
    BOOL obliqueOnly=NO,fixtureActors=NO;
    for(int i=2;i<argc;i++) {
        if(strcmp(argv[i],"--oblique-only")==0)obliqueOnly=YES;
        else if(strcmp(argv[i],"--fixture-actors")==0)fixtureActors=YES;
        else ReviewRequire(NO,@"Unsupported shadow review argument");
    }
    [NSApplication sharedApplication];FSSetGame(@"HarborDistrict");
    NSURL *sourceMap=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSURL *temporaryRoot=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                          URLByAppendingPathComponent:[NSString stringWithFormat:@"HarborShadowControl-%@",NSUUID.UUID.UUIDString]
                          isDirectory:YES];
    NSError *cleanupError=nil;
    @try {
        ReviewRequire([NSFileManager.defaultManager createDirectoryAtURL:temporaryRoot withIntermediateDirectories:YES
                                                                  attributes:nil error:&cleanupError],
                      [NSString stringWithFormat:@"Cannot create temporary shadow control: %@",cleanupError]);
        @autoreleasepool {
            id<MTLDevice> device=MTLCreateSystemDefaultDevice();
            ReviewRequire(device!=nil,@"Metal unavailable");
            id<MTLCommandQueue> queue=device.newCommandQueue;
            ReviewRequire(queue!=nil,@"Cannot create the Metal command queue");
            simd_float2 anchors[]={{717,-233},{-120,65}};
            ShadowHarness *lit=MakeHarness(sourceMap,device,queue,fixtureActors);
            LCCityMap *city=(LCCityMap *)lit.world.city;
            LCFixture *lamps[]={NearestStreetLamp(city,anchors[0]),NearestStreetLamp(city,anchors[1])};
            NSURL *controlMap=ControlMap(sourceMap,temporaryRoot,@[lamps[0],lamps[1]]);
            ShadowHarness *control=MakeHarness(controlMap,device,queue,fixtureActors);
            if(fixtureActors)puts("Testing lamp shadows with rigid actor occluders.");

            const int w=960,h=540;CGSize vp={w,h};
            MTLTextureDescriptor *colorDescriptor=[MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:w height:h mipmapped:NO];
            colorDescriptor.usage=MTLTextureUsageRenderTarget;colorDescriptor.storageMode=MTLStorageModeShared;
            id<MTLTexture> litTexture=[device newTextureWithDescriptor:colorDescriptor];
            id<MTLTexture> controlTexture=[device newTextureWithDescriptor:colorDescriptor];
            MTLTextureDescriptor *depthDescriptor=[MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:w height:h mipmapped:NO];
            depthDescriptor.usage=MTLTextureUsageRenderTarget;depthDescriptor.storageMode=MTLStorageModePrivate;
            id<MTLTexture> litDepth=[device newTextureWithDescriptor:depthDescriptor];
            id<MTLTexture> controlDepth=[device newTextureWithDescriptor:depthDescriptor];
            ReviewRequire(litTexture&&controlTexture&&litDepth&&controlDepth,
                          @"Cannot allocate the Metal shadow review targets");
            NSMutableData *litPixels=[NSMutableData dataWithLength:w*h*4];
            NSMutableData *controlPixels=[NSMutableData dataWithLength:w*h*4];
            SCNNode *sun=[lit.view.scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
            SCNNode *controlSun=[control.view.scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
            ReviewRequire(sun&&controlSun&&sun.simdWorldFront.y<-.5f&&
                          simd_distance(sun.simdWorldFront,controlSun.simdWorldFront)<1e-5f,
                          @"Expected matched daytime sun");
            puts("Production Metal world pass, packed fixture shadow control");fflush(stdout);

            for(int route=obliqueOnly?1:0;route<2;route++)@autoreleasepool {
                simd_float3 foot=lamps[route].position,ray=sun.simdWorldFront;
                simd_float3 first=Receiver(lit.world.city,foot,ray,.85f);
                simd_float3 last=Receiver(lit.world.city,foot,ray,2.35f);
                [lit.world.player enter:HActivityOnFoot vehicle:nil at:anchors[route]];
                [control.world.player enter:HActivityOnFoot vehicle:nil at:anchors[route]];
                lit.world.cameraYaw=lit.world.player.yaw=M_PI_2;
                control.world.cameraYaw=control.world.player.yaw=M_PI_2;
                float minimum=255;double gpu=0;
                for(int f=0;f<42;f++)@autoreleasepool {
                    if(route==0) {
                        // Ocean Downtown: the real non-overridden gameplay follow camera,
                        // including the player briefly occluding part of the footprint.
                        simd_float2 position=foot.xz+(simd_float2){-5.5f+f*.14f,1};
                        lit.world.player.position=control.world.player.position=position;
                        [lit.view updateWorld:lit.world dt:0 viewport:vp];
                        [control.view updateWorld:control.world dt:0 viewport:vp];
                    } else {
                        // Independent downtown pole, viewing the same receiver on a moving
                        // oblique camera rather than the axis-aligned gameplay route.
                        simd_float3 eye=foot+(simd_float3){-8+f*.065f,3.8,4.0f+f*.035f};
                        lit.view.camera.simdPosition=eye;
                        [lit.view.camera simdLookAt:foot+(simd_float3){1,.3,1}
                                                  up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
                        simd_float4x4 pose=lit.view.camera.simdTransform;
                        control.view.camera.simdTransform=pose;
                        simd_float2 player=eye.xz-(simd_float2){2,0};
                        lit.world.player.position=control.world.player.position=player;
                        [lit.view updateWorld:lit.world dt:0 viewport:vp cameraPose:&pose];
                        [control.view updateWorld:control.world dt:0 viewport:vp cameraPose:&pose];
                    }
                    ReviewRequire(simd_distance(lit.view.camera.simdWorldPosition,
                                                control.view.camera.simdWorldPosition)<1e-4f,
                                  @"Lamp control camera diverged");
                    if(f==0) {
                        for(int warm=0;warm<2;warm++) {
                            Render(lit.worldScene,lit.sceneRenderer,queue,litTexture,litDepth,1,litPixels.mutableBytes);
                            Render(control.worldScene,control.sceneRenderer,queue,controlTexture,controlDepth,1,controlPixels.mutableBytes);
                        }
                    }
                    gpu+=Render(lit.worldScene,lit.sceneRenderer,queue,litTexture,litDepth,1,litPixels.mutableBytes);
                    Render(control.worldScene,control.sceneRenderer,queue,controlTexture,controlDepth,1,controlPixels.mutableBytes);
                    float contrast=ShaftContrast(lit.view.camera,first,last,litPixels.bytes,controlPixels.bytes,w,h);
                    minimum=fminf(minimum,contrast);
                    if(contrast<10)fprintf(stderr,"shadow below threshold route %d frame %d contrast %.2f\n",route,f,contrast);
                }
                printf("Native lamp %.1f,%.1f: 42 frames, minimum shaft contribution %.1f/255, mean GPU %.2fms\n",
                       foot.x,foot.z,minimum,gpu/42);fflush(stdout);
                ReviewRequire(minimum>=10,@"Shaft shadow disappeared during camera motion");
            }
        }
    } @finally {
        [NSFileManager.defaultManager removeItemAtURL:temporaryRoot error:NULL];
    }
    return 0;
}}
