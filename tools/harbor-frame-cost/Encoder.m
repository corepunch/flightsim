#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>

@interface Hook : NSObject <SCNNodeRendererDelegate>
@end
@implementation Hook
- (void)renderNode:(SCNNode *)node renderer:(id<SCNSceneRenderer>)r arguments:(NSDictionary *)arguments {
    printf("PROBE %s encoder=%s formats=%lu,%lu,%lu reverse=%d keys=%s\n",node.name.UTF8String,r.currentRenderCommandEncoder?"yes":"no",(unsigned long)r.colorPixelFormat,(unsigned long)r.depthPixelFormat,(unsigned long)r.stencilPixelFormat,r.usesReverseZ,arguments.allKeys.description.UTF8String);
}
@end

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
        SCNScene *scene=[SCNScene scene];r.scene=scene;
        SCNNode *eye=[SCNNode node];eye.camera=[SCNCamera camera];eye.position=SCNVector3Make(0,0,6);[scene.rootNode addChildNode:eye];r.pointOfView=eye;
        SCNNode *light=[SCNNode node];light.light=[SCNLight light];light.light.type=SCNLightTypeDirectional;light.light.castsShadow=YES;light.position=SCNVector3Make(0,0,4);[scene.rootNode addChildNode:light];
        __attribute__((objc_precise_lifetime)) Hook *hook=[Hook new];
        SCNNode *box=[SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0]];box.name=@"box";box.rendererDelegate=hook;box.geometry.firstMaterial.lightingModelName=SCNLightingModelConstant;box.geometry.firstMaterial.diffuse.contents=NSColor.redColor;[scene.rootNode addChildNode:box];
        SCNNode *empty=[SCNNode node];empty.name=@"empty";empty.rendererDelegate=hook;[empty setBoundingBoxMin:&(SCNVector3){-1,-1,-1} max:&(SCNVector3){1,1,1}];[scene.rootNode addChildNode:empty];
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:128 height:128 mipmapped:NO];d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor new];pass.colorAttachments[0].texture=[device newTextureWithDescriptor:d];pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        d.pixelFormat=MTLPixelFormatDepth32Float;d.storageMode=MTLStorageModePrivate;pass.depthAttachment.texture=[device newTextureWithDescriptor:d];pass.depthAttachment.loadAction=MTLLoadActionClear;
        id<MTLCommandQueue> queue=[device newCommandQueue];
        for(int i=0;i<2;++i){
            id<MTLCommandBuffer> cmd=[queue commandBuffer];
            [r renderAtTime:i viewport:CGRectMake(0,0,128,128) commandBuffer:cmd passDescriptor:pass];
            [cmd commit];[cmd waitUntilCompleted];
            uint32_t v=0;[pass.colorAttachments[0].texture getBytes:&v bytesPerRow:4 fromRegion:MTLRegionMake2D(64,64,1,1) mipmapLevel:0];
            printf("PROBE pixel=%x result=%s\n",v,cmd.error?cmd.error.localizedDescription.UTF8String:"ok");
            box.rendererDelegate=nil;
        }
    }
}
