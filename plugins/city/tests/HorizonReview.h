#pragma once
#import "Review.h"
#import "../../sky/render/SkyRender.h"

// Only the native review uses this small explicit render target. Production
// sky is drawn in the existing scene pass, with no second color/depth target.
static inline SCNNode *ReviewSkyNode(SCNScene *scene) {
    SCNNode *node=[scene.rootNode childNodeWithName:@"HorizonTileSky" recursively:YES];
    ReviewRequire(node&&node.geometry.materials.count==1&&node.categoryBitMask==RenderCategoryBackground&&!node.castsShadow,@"Missing isolated single sky background");
    return node;
}
static inline id<MTLTexture> ReviewSkyTexture(SCNScene *scene) {
    SCNNode *node=ReviewSkyNode(scene);
    SCNMaterialProperty *property=[node.geometry.firstMaterial valueForKey:@"horizonTile"];
    id<MTLTexture> texture=property.contents;
    ReviewRequire([texture conformsToProtocol:@protocol(MTLTexture)]&&texture.width==512&&texture.height==256&&texture.textureType==MTLTextureType2D,@"Expected precisely one native horizon tile");
    ReviewRequire(!node.geometry.firstMaterial.writesToDepthBuffer&&!node.geometry.firstMaterial.readsFromDepthBuffer,@"Sky touched world depth");
    return texture;
}
static inline simd_float3 ReviewFogRGB(SCNScene *scene) {
    NSColor *rgb=[(NSColor *)scene.fogColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    ReviewRequire(rgb!=nil,@"Fog color not available in sRGB");
    CGFloat r,g,b,a;[rgb getRed:&r green:&g blue:&b alpha:&a];return(simd_float3){r,g,b};
}
static inline simd_float3 ReviewNativeHorizon(SCNRenderer *renderer,SCNScene *scene,SCNNode *original,double time) {
    SCNNode *sky=ReviewSkyNode(scene),*sun=[scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
    id<MTLTexture> tile=ReviewSkyTexture(scene);
    ReviewRequire(sun!=nil&&!(sun.light.categoryBitMask&RenderCategoryBackground),@"Sun must exclude only the background category");
    __block NSUInteger excluded=0;
    [scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
        if (n!=sky&&n.geometry&&!(n.categoryBitMask&sun.light.categoryBitMask)) excluded++;
    }];
    ReviewRequire(excluded==0,@"Original city geometry was excluded from sunlight");

    id<MTLDevice> device=renderer.device;
    const NSUInteger width=320,height=180;
    MTLTextureDescriptor *colorDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:width height:height mipmapped:NO];
    colorDesc.storageMode=MTLStorageModePrivate;colorDesc.usage=MTLTextureUsageRenderTarget;
    MTLTextureDescriptor *depthDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:width height:height mipmapped:NO];
    depthDesc.storageMode=MTLStorageModePrivate;depthDesc.usage=MTLTextureUsageRenderTarget;
    id<MTLTexture> color=[device newTextureWithDescriptor:colorDesc],depth=[device newTextureWithDescriptor:depthDesc];
    id<MTLCommandQueue> queue=device.newCommandQueue;
    id<MTLBuffer> staging=[device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    ReviewRequire(color&&depth&&queue&&staging,@"Metal review target unavailable");
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=color;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;pass.depthAttachment.clearDepth=1;
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.fieldOfView=45;camera.camera.zNear=.1;camera.camera.zFar=1000;
    simd_float3 center=original.simdWorldPosition+(simd_float3){0,800,0};
    camera.simdPosition=center;[scene.rootNode addChildNode:camera];
    renderer.scene=scene;renderer.pointOfView=camera;
    simd_float3 fog=ReviewFogRGB(scene),mean=0;float worst=0;
    for(int dir=0;dir<4;dir++)@autoreleasepool {
        float phi=dir*M_PI_2;
        [SCNTransaction begin];[SCNTransaction setDisableActions:YES];
        [camera simdLookAt:center+(simd_float3){sinf(phi),0,-cosf(phi)} up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        sky.simdWorldPosition=center;[SCNTransaction commit];[SCNTransaction flush];
        for (int frame=0;frame<2;frame++) {
            id<MTLCommandBuffer> cb=queue.commandBuffer;
            [renderer renderAtTime:time+dir*.06+frame*.015 viewport:CGRectMake(0,0,width,height) commandBuffer:cb passDescriptor:pass];
            [cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"Sky horizon render failed");
        }
        id<MTLCommandBuffer> cb=queue.commandBuffer;id<MTLBlitCommandEncoder> blit=cb.blitCommandEncoder;
        [blit copyFromTexture:color sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(width/2,height/2,0)
             sourceSize:MTLSizeMake(1,1,1) toBuffer:staging destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256];
        [blit endEncoding];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"Sky horizon readback failed");
        const uint8_t *px=staging.contents;simd_float3 sample=(simd_float3){px[2],px[1],px[0]}/255.f;
        mean+=sample*.25f;worst=fmaxf(worst,simd_distance(sample,fog));
    }
    renderer.pointOfView=original;[camera removeFromParentNode];sky.simdWorldPosition=original.simdWorldPosition;[SCNTransaction flush];
    ReviewRequire(ReviewSkyTexture(scene)==tile,@"Sky texture changed during review");
    printf("Four actual Metal sky rays, maximum horizon/fog divergence %.5f, tile allocation %llu B\n",worst,(unsigned long long)tile.allocatedSize);fflush(stdout);
    ReviewRequire(worst<.045f,@"Fog color no longer matches actual rendered horizon");
    return mean;
}
