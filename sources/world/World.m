#import "World.h"

@implementation WorldSurfaceRecipe
- (instancetype)init {
    if ((self = [super init])) {
        _tint = (simd_float3){1, 1, 1};
        _emissionScale = 1;
    }
    return self;
}
@end

void WorldEnumerateStaticMaterials(id<WorldRenderer> renderer, WorldStaticMaterialVisitor visitor) {
    if (!renderer || !visitor) return;
    if ([renderer respondsToSelector:@selector(enumerateStaticMaterials:)]) {
        [renderer enumerateStaticMaterials:visitor];
        return;
    }
    NSHashTable *seen=[[NSHashTable alloc] initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
    [renderer.node enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        (void)stop;
        for (SCNMaterial *material in node.geometry.materials) {
            if ([seen containsObject:material]) continue;
            [seen addObject:material];
            visitor(node.name ?: material.name ?: @"",material);
        }
    }];
}

@implementation WorldScene {
    void (^_prepareGraph)(void);
    void (^_releaseGraph)(void);
}
- (instancetype)initWithParent:(SCNNode *)parent {
    return [self initWithParent:parent device:nil];
}
- (instancetype)initWithParent:(SCNNode *)parent device:(id<MTLDevice>)device {
    if ((self = [super init])) {_parent = parent; _device=device;}
    return self;
}
- (void)setRenderer:(id<WorldRenderer>)renderer {
    if (_renderer == renderer) return;
    [_renderer.node removeFromParentNode];
    _renderer = renderer;
    if (renderer.node) [_parent addChildNode:renderer.node];
}
- (BOOL)rendersCompleteFrame {
    return [_renderer respondsToSelector:@selector(encodeFrame:pass:bounds:)];
}
- (void)setSceneGraphPreparation:(void (^)(void))prepare release:(void (^)(void))release {
    _prepareGraph=[prepare copy];
    _releaseGraph=[release copy];
}
- (void)setSceneGraph:(SCNScene *)scene camera:(SCNNode *)camera parent:(SCNNode *)parent {
    if (_parent!=parent) {
        [_renderer.node removeFromParentNode];
        if (_renderer.node) [parent addChildNode:_renderer.node];
    }
    _scene=scene;
    _camera=camera;
    _parent=parent;
}
- (void)prepareSceneGraph {
    if (!_scene && _prepareGraph) _prepareGraph();
}
- (void)releaseSceneGraph {
    if (_releaseGraph) _releaseGraph();
}
- (void)renderAtTime:(NSTimeInterval)time renderer:(SCNRenderer *)renderer
              bounds:(CGRect)bounds commands:(id<MTLCommandBuffer>)commands
                pass:(MTLRenderPassDescriptor *)pass {
    [self renderAtTime:time renderer:renderer bounds:bounds commands:commands pass:pass sceneUpdated:NO];
}
- (void)renderAtTime:(NSTimeInterval)time renderer:(SCNRenderer *)renderer
              bounds:(CGRect)bounds commands:(id<MTLCommandBuffer>)commands
                pass:(MTLRenderPassDescriptor *)pass sceneUpdated:(BOOL)updated {
    if (self.rendersCompleteFrame) {
        [_renderer encodeFrame:commands pass:pass bounds:bounds];
        return;
    }
    BOOL resolve = [_renderer respondsToSelector:@selector(resolveWorld:pass:)];
    if ([_renderer respondsToSelector:@selector(encodeWorld:pass:camera:)]) {
        NSAssert(_supportsWorldPass && renderer.usesReverseZ,@"A native world requires a reverse-Z display");
        NSAssert(pass.depthAttachment.texture.storageMode!=MTLStorageModeMemoryless,@"Depth must survive into the actor pass");
        MTLRenderPassDescriptor *world=[pass copy];
        world.colorAttachments[0].loadAction=MTLLoadActionClear;
        world.colorAttachments[0].storeAction=MTLStoreActionStore;
        world.depthAttachment.loadAction=MTLLoadActionClear;
        world.depthAttachment.storeAction=MTLStoreActionStore;
        [_renderer encodeWorld:commands pass:world camera:renderer.pointOfView];
        pass=[pass copy];
        pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
        pass.depthAttachment.loadAction=MTLLoadActionLoad;
    }
    if (resolve) pass.depthAttachment.storeAction = MTLStoreActionStore;
    if (updated) [renderer renderWithViewport:bounds commandBuffer:commands passDescriptor:pass];
    else [renderer renderAtTime:time viewport:bounds commandBuffer:commands passDescriptor:pass];
    if (resolve) [_renderer resolveWorld:commands pass:pass];
}
- (CGImageRef)newWorldImageAtTime:(NSTimeInterval)time size:(CGSize)size {
    // A native world is absent from SCNRenderer.snapshot. Render four
    // subpixels per photo pixel and let Metal filter the linear colors
    // into the first sRGB mip. The ordinary drawable remains single-sample.
    if (!_device || !self.rendersCompleteFrame) return NULL;
    if (!(size.width>=1 && size.height>=1 && size.width<=8192 && size.height<=8192)) return NULL;
    NSUInteger w=(NSUInteger)size.width,h=(NSUInteger)size.height,row=(w*4+255)&~(NSUInteger)255;
    id<MTLCommandQueue> queue=_commandQueue ?: [_device newCommandQueue];
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                                                          width:w*2 height:h*2 mipmapped:NO];
    d.storageMode=MTLStorageModePrivate;
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    d.mipmapLevelCount=2;
    id<MTLTexture> color=[_device newTextureWithDescriptor:d];
    d.pixelFormat=MTLPixelFormatDepth32Float;
    if ([_device supportsFamily:MTLGPUFamilyApple1]) d.storageMode=MTLStorageModeMemoryless;
    d.usage=MTLTextureUsageRenderTarget;
    if ([_renderer respondsToSelector:@selector(resolveWorld:pass:)]) d.usage |= MTLTextureUsageShaderRead;
    d.mipmapLevelCount=1;
    id<MTLTexture> depth=[_device newTextureWithDescriptor:d];
    id<MTLBuffer> pixels=[_device newBufferWithLength:row*h options:MTLResourceStorageModeShared];
    if (!commands || !color || !depth || !pixels) return NULL;
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=color;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.texture=depth;
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.clearDepth=0;
    [self renderAtTime:time renderer:nil bounds:CGRectMake(0,0,w*2,h*2) commands:commands pass:pass];
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) return NULL;
    [blit generateMipmapsForTexture:color];
    [blit copyFromTexture:color sourceSlice:0 sourceLevel:1 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(w,h,1) toBuffer:pixels destinationOffset:0
    destinationBytesPerRow:row destinationBytesPerImage:row*h];
    [blit endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    if (commands.status!=MTLCommandBufferStatusCompleted) return NULL;
    NSData *data=[[NSData alloc] initWithBytesNoCopy:pixels.contents length:pixels.length
        deallocator:^(void *bytes,NSUInteger length){ (void)pixels; }];
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image=CGImageCreate(w,h,8,32,row,space,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,
                                   provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}
- (BOOL)takeRendererFrom:(WorldScene *)staging {
    if (!staging || staging == self || !staging.renderer) return NO;
    id<WorldRenderer> next = staging.renderer;
    staging.renderer = nil;
    self.renderer = next;
    return YES;
}
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue {
    if ([_renderer respondsToSelector:_cmd]) [_renderer bakeWithQueue:queue];
}
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    if ([_renderer respondsToSelector:_cmd]) [_renderer updateForCamera:camera viewport:viewport time:time];
}
@end
