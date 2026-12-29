#import "Review.h"
#import "../../../games/harbor-district/cgame/HCharacterVisual.h"
#import "Common.h"
#import <QuartzCore/QuartzCore.h>
#include <string.h>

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

static double Render(SCNRenderer *r,id<MTLCommandQueue> queue,id<MTLTexture> tex,float time,void *bytes) {
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=tex;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandBuffer> cb=queue.commandBuffer;
    [r renderAtTime:time viewport:CGRectMake(0,0,tex.width,tex.height) commandBuffer:cb passDescriptor:pass];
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

static SCNNode *NearestStreetLamp(SCNNode *root,simd_float2 anchor) {
    __block float distance=INFINITY;
    __block SCNNode *best=nil;
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        float d=simd_distance(node.simdWorldPosition.xz,anchor);
        if(d>=distance)return;
        for(SCNMaterial *m in node.geometry.materials)if([m.name isEqual:@"lampLens"]){
            best=node;distance=d;break;
        }
    }];
    ReviewRequire(best && distance<60,@"Missing real street lamp");
    return best;
}

int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc>=2&&argc<=5,@"Expected cooked Harbor map [--oblique-only] [--baseline-2560] [--fixture-actors]");
    BOOL obliqueOnly=NO,baseline=NO,fixtureActors=NO;
    for(int i=2;i<argc;i++) {
        if(strcmp(argv[i],"--oblique-only")==0)obliqueOnly=YES;
        else if(strcmp(argv[i],"--baseline-2560")==0)baseline=YES;
        else if(strcmp(argv[i],"--fixture-actors")==0)fixtureActors=YES;
        else ReviewRequire(NO,@"Unsupported shadow review argument");
    }
    [NSApplication sharedApplication];FSSetGame(@"HarborDistrict");
    HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
    WorldScene *ws;
    HRenderer *view=ReviewRendererWithCharacters(world,&ws,fixtureActors ? [ShadowActors new] : nil);
    ReviewRequire(view!=nil,@"Cannot initialize the city shadow renderer");
    if (fixtureActors) puts("Testing lamp shadows with rigid actor occluders.");
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"Metal unavailable");
    id<MTLCommandQueue> queue=device.newCommandQueue;
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    r.scene=view.scene;r.pointOfView=view.camera;
    const int w=960,h=540;CGSize vp={w,h};
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
        width:w height:h mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> tex=[device newTextureWithDescriptor:d];
    NSMutableData *lit=[NSMutableData dataWithLength:w*h*4],*control=[NSMutableData dataWithLength:w*h*4];
    SCNNode *sun=[view.scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
    ReviewRequire(sun.light.castsShadow&&sun.simdWorldFront.y<-.5f,@"Expected daytime sun");
    // Comparison-only override: all other world/caster/range settings remain
    // actual production values. The default continues testing both routes.
    if(baseline)sun.light.shadowMapSize=CGSizeMake(2560,2560);
    printf("Native daylight shadow edge %.0f, oblique only %d\n",sun.light.shadowMapSize.width,obliqueOnly);fflush(stdout);
    simd_float2 anchors[]={{717,-233},{-120,65}};
    for(int route=obliqueOnly?1:0;route<2;route++)@autoreleasepool{
        [world.player enter:HActivityOnFoot vehicle:nil at:anchors[route]];
        world.cameraYaw=world.player.yaw=M_PI_2;
        [view updateWorld:world dt:0 viewport:vp];
        LCCityScenery *scenery=(LCCityScenery *)ws.renderer;
        for(int k=0;k<200&&!scenery.buildingsReady;k++){
            [NSThread sleepForTimeInterval:.01];
            [view updateWorld:world dt:0 viewport:vp];
        }
        SCNNode *lamp=NearestStreetLamp(view.scene.rootNode,anchors[route]);
        simd_float3 foot=lamp.simdWorldPosition,ray=sun.simdWorldFront;
        ReviewRequire(lamp.castsShadow,@"Physical lamp must cast");
        simd_float3 first=Receiver(world.city,foot,ray,.85f),last=Receiver(world.city,foot,ray,2.35f);
        float minimum=255;double gpu=0;
        for(int f=0;f<42;f++)@autoreleasepool{
            if(route==0){
                // Ocean Downtown: the real non-overridden gameplay follow camera,
                // including the player briefly occluding part of the footprint.
                world.player.position=foot.xz+(simd_float2){-5.5f+f*.14f,1};
                [view updateWorld:world dt:0 viewport:vp];
            }else{
                // Independent downtown pole, viewing the same receiver on a moving
                // oblique camera rather than the axis-aligned gameplay route.
                simd_float3 eye=foot+(simd_float3){-8+f*.065f,3.8,4.0+f*.035f};
                view.camera.simdPosition=eye;
                [view.camera simdLookAt:foot+(simd_float3){1,.3,1} up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
                simd_float4x4 pose=view.camera.simdTransform;
                world.player.position=eye.xz-(simd_float2){2,0};
                [view updateWorld:world dt:0 viewport:vp cameraPose:&pose];
            }
            lamp.castsShadow=YES;[SCNTransaction flush];
            if(f==0){Render(r,queue,tex,1,lit.mutableBytes);Render(r,queue,tex,1,lit.mutableBytes);}
            gpu+=Render(r,queue,tex,1,lit.mutableBytes);
            lamp.castsShadow=NO;[SCNTransaction flush];
            Render(r,queue,tex,1,control.mutableBytes);
            lamp.castsShadow=YES;
            float contrast=ShaftContrast(view.camera,first,last,lit.bytes,control.bytes,w,h);
            minimum=fminf(minimum,contrast);
            if(contrast<10)fprintf(stderr,"shadow below threshold route %d frame %d contrast %.2f\n",route,f,contrast);
        }
        printf("Native lamp %.1f,%.1f: 42 frames, minimum shaft contribution %.1f/255, mean GPU %.2fms\n",
            foot.x,foot.z,minimum,gpu/42);fflush(stdout);
        ReviewRequire(minimum>=10,@"Shaft shadow disappeared during camera motion");
    }
    return 0;
}}
