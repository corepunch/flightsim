#import "BSPGeometry.h"
#import <MetalKit/MetalKit.h>

// MARK: - Static geometry

typedef struct {
    simd_float3 center, extent;
    uint32_t vertexOffset, indexOffset, count, group;
    uint16_t material, page;
    uint8_t wide;
} BSPMetalDraw;

typedef struct {
    simd_float4 tint, emission, effectPosition, effectColor, fogBounds;
} BSPSurfaceParameters;

@interface BSPMetalMaterial : NSObject {
@public
    NSString *sourceName;
    id<MTLTexture> base, emission;
    id<MTLSamplerState> sampler;
    simd_float4 tint, glow;
}
@end
@implementation BSPMetalMaterial
@end

static id<MTLTexture> SurfaceTexture(MTKTextureLoader *loader, NSMutableDictionary *textures, NSURL *url,
                                    NSError **error) {
    id<MTLTexture> texture=textures[url];
    if (!texture) {
        texture=[loader newTextureWithContentsOfURL:url options:@{MTKTextureLoaderOptionSRGB:@YES,
            MTKTextureLoaderOptionGenerateMipmaps:@YES} error:error];
        if (texture) textures[url]=texture;
    }
    return texture;
}

static BOOL Outside(const BSPMetalDraw *draw, const simd_float4 *planes) {
    for (int i=0;i<6;i++) {
        simd_float3 n=planes[i].xyz;
        if (simd_dot(draw->center,n)+simd_dot(draw->extent,simd_abs(n))+planes[i].w<0) return YES;
    }
    return NO;
}

@implementation BSPMetalWorld {
    SCNNode *_node;
    BSPQuake3Visibility *_visibility;
    float _scale;
    simd_float3 _low, _high;
    id<MTLLibrary> _library;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLDepthStencilState> _depth;
    MTLPixelFormat _colorFormat, _depthFormat, _stencilFormat;
    NSUInteger _samples;
    BOOL _reverse;
    id<MTLBuffer> _vertices, _indices;
    NSData *_rows;
    NSArray<BSPMetalMaterial *> *_materials;
    NSArray<id<MTLTexture>> *_pages;
    id<MTLTexture> _fog;
    BSPSurfaceParameters _parameters;
    NSUInteger _triangles, _encodedFrames, _lastDraws;
}

- (SCNNode *)node { return _node; }

- (instancetype)initWithFile:(NSData *)file scale:(float)scale patchGrid:(NSData *)grid
                      device:(id<MTLDevice>)device surfaces:(WorldSurfaceResolver)surfaces error:(NSError **)error {
    if (!(self=[super init])) return nil;
    NSURL *url=[NSBundle.mainBundle URLForResource:@"BSP" withExtension:@"metallib" subdirectory:@"shaders"];
    __block NSError *issue=nil;
    if (url) _library=[device newLibraryWithURL:url error:&issue];
    if (!_library) {
        if (error) *error=issue ?: [NSError errorWithDomain:@"BSP" code:1 userInfo:@{
            NSLocalizedDescriptionKey:@"Cannot load shaders/BSP.metallib for the active Metal device"}];
        return nil;
    }
    _scale=scale;
    _low=(simd_float3)INFINITY;
    _high=(simd_float3)-INFINITY;
    BSPVisibility *visibility=nil;
    _node=BSPQuake3World(file,scale,nil,&visibility,nil,nil,grid,surfaces,
        ^BOOL(NSArray<BSPDrawBatch *> *batches, NSArray *pages, NSDictionary *recipes, BSPVisibility *vis) {
            return [self upload:batches pages:pages recipes:recipes visibility:(BSPQuake3Visibility *)vis error:&issue];
        });
    if (!_node) {
        if (error) *error=issue ?: [NSError errorWithDomain:@"BSP" code:2 userInfo:@{
            NSLocalizedDescriptionKey:@"Invalid Quake III geometry or Metal surface resources"}];
        return nil;
    }
    _visibility=(BSPQuake3Visibility *)visibility;
    // One bounded, geometry-free mount. SceneKit schedules it in the main
    // scene pass even with an SCNTechnique that owns depth and stencil.
    SCNVector3 low=SCNVector3FromFloat3(_low),high=SCNVector3FromFloat3(_high);
    [_node setBoundingBoxMin:&low max:&high];
    _node.castsShadow=NO;
    _node.renderingOrder=-1;
    _node.rendererDelegate=self;
    return self;
}

// rendererDelegate is non-retaining. A retired mount can outlive its world.
- (void)dealloc { _node.rendererDelegate=nil; }

- (BOOL)upload:(NSArray<BSPDrawBatch *> *)batches pages:(NSArray *)images
       recipes:(NSDictionary<NSString *,WorldSurfaceRecipe *> *)recipes
    visibility:(BSPQuake3Visibility *)visibility error:(NSError **)error {
    id<MTLDevice> device=_library.device;
    if (!batches.count || images.count>UINT16_MAX || recipes.count>UINT16_MAX) return NO;
    NSUInteger vertexBytes=0, indexBytes=0;
    for (BSPDrawBatch *batch in batches) {
        if (!batch.vertexCount || !batch.indices.length || batch.indices.length%12 || batch.page>=images.count) return NO;
        vertexBytes+=batch.vertexCount*sizeof(BSPMetalVertex);
        indexBytes+=(batch.vertexCount>65536 ? batch.indices.length : batch.indices.length/2)+3;
        indexBytes&=~(NSUInteger)3;
        if (MAX(vertexBytes,indexBytes)>MIN(device.maxBufferLength,UINT32_MAX)) return NO;
    }
    _vertices=[device newBufferWithLength:vertexBytes options:MTLResourceStorageModeShared];
    _indices=[device newBufferWithLength:indexBytes options:MTLResourceStorageModeShared];
    if (!_vertices || !_indices) return NO;
    MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:device];
    NSMutableArray *pages=[NSMutableArray arrayWithCapacity:images.count];
    for (id image in images) {
        id<MTLTexture> page=[loader newTextureWithCGImage:(__bridge CGImageRef)image
            options:@{MTKTextureLoaderOptionSRGB:@NO} error:error];
        if (!page) return NO;
        [pages addObject:page];
    }
    _pages=pages;
    NSMutableDictionary *textures=[NSMutableDictionary dictionary], *slots=[NSMutableDictionary dictionary];
    NSMutableArray *materials=[NSMutableArray array];
    id<MTLSamplerState> samplers[4]={nil};
    NSMutableData *rows=[NSMutableData dataWithLength:batches.count*sizeof(BSPMetalDraw)];
    BSPMetalDraw *draw=rows.mutableBytes;
    uint32_t v=0,i=0;
    for (BSPDrawBatch *batch in batches) {
        NSNumber *slot=slots[batch.name];
        if (!slot) {
            WorldSurfaceRecipe *recipe=recipes[batch.name];
            if (!recipe.diffuse) return NO;
            BSPMetalMaterial *m=[BSPMetalMaterial new];
            m->sourceName=batch.name;
            m->base=SurfaceTexture(loader,textures,recipe.diffuse,error);
            if (!m->base) return NO;
            m->emission=recipe.emission ? SurfaceTexture(loader,textures,recipe.emission,error) : m->base;
            if (!m->emission) return NO;
            m->tint=simd_make_float4(recipe.tint,recipe.alphaThreshold);
            m->glow=simd_make_float4(recipe.glow,recipe.emission ? recipe.emissionScale : 0);
            unsigned s=(recipe.repeatU?1:0)|(recipe.repeatV?2:0);
            if (!samplers[s]) {
                MTLSamplerDescriptor *spec=[MTLSamplerDescriptor new];
                spec.sAddressMode=recipe.repeatU ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeClampToEdge;
                spec.tAddressMode=recipe.repeatV ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeClampToEdge;
                spec.minFilter=spec.magFilter=MTLSamplerMinMagFilterLinear;
                spec.mipFilter=MTLSamplerMipFilterLinear;
                spec.maxAnisotropy=4;
                samplers[s]=[device newSamplerStateWithDescriptor:spec];
                if (!samplers[s]) return NO;
            }
            m->sampler=samplers[s];
            slots[batch.name]=slot=@(materials.count);
            [materials addObject:m];
        }
        id<MTLTexture> page=_pages[batch.page];
        simd_float3 low,high;
        if (![batch writeMetalVertices:(BSPMetalVertex *)((uint8_t *)_vertices.contents+v)
            atlasSize:simd_make_float2(page.width,page.height) low:&low high:&high]) return NO;
        _low=simd_min(_low,low);
        _high=simd_max(_high,high);
        draw->center=(low+high)*.5f;
        draw->extent=(high-low)*.5f;
        draw->group=batch.alwaysVisible ? 0 : [visibility registerClusters:batch.clusters];
        draw->material=slot.unsignedShortValue;
        draw->page=(uint16_t)batch.page;
        draw->vertexOffset=v;
        draw->indexOffset=i;
        draw->wide=batch.vertexCount>65536;
        draw->count=(uint32_t)(batch.indices.length/sizeof(uint32_t));
        const uint32_t *source=batch.indices.bytes;
        void *dest=(uint8_t *)_indices.contents+i;
        for (uint32_t n=0;n<draw->count;n++) {
            if (source[n]>=batch.vertexCount) return NO;
            if (draw->wide) ((uint32_t *)dest)[n]=source[n];
            else ((uint16_t *)dest)[n]=(uint16_t)source[n];
        }
        v+=batch.vertexCount*sizeof(BSPMetalVertex);
        i=(i+draw->count*(draw->wide ? 4 : 2)+3)&~3u;
        _triangles+=draw->count/3;
        draw++;
    }
    _rows=rows;
    _materials=materials;
    return YES;
}

// MARK: - Shared actor depth pass

- (void)preparePipeline:(MTLRenderPassDescriptor *)pass reverseZ:(BOOL)reverseZ {
    id<MTLTexture> output=pass.colorAttachments[0].texture;
    MTLPixelFormat color=output.pixelFormat,depthFormat=pass.depthAttachment.texture.pixelFormat;
    MTLPixelFormat stencil=pass.stencilAttachment.texture.pixelFormat;
    if (_pipeline && _colorFormat==color && _depthFormat==depthFormat &&
        _stencilFormat==stencil && _samples==output.sampleCount && _reverse==reverseZ) return;
    MTLRenderPipelineDescriptor *spec=[MTLRenderPipelineDescriptor new];
    spec.label=@"Quake III world";
    spec.vertexFunction=[_library newFunctionWithName:@"bspVertex"];
    spec.fragmentFunction=[_library newFunctionWithName:@"bspFragment"];
    spec.colorAttachments[0].pixelFormat=_colorFormat=color;
    spec.depthAttachmentPixelFormat=_depthFormat=depthFormat;
    spec.stencilAttachmentPixelFormat=_stencilFormat=stencil;
    spec.rasterSampleCount=_samples=output.sampleCount;
    MTLDepthStencilDescriptor *depth=[MTLDepthStencilDescriptor new];
    _reverse=reverseZ;
    depth.depthCompareFunction=_reverse ? MTLCompareFunctionGreaterEqual : MTLCompareFunctionLessEqual;
    depth.depthWriteEnabled=YES;
    _depth=[_library.device newDepthStencilStateWithDescriptor:depth];
    NSError *issue=nil;
    _pipeline=[_library.device newRenderPipelineStateWithDescriptor:spec error:&issue];
    if (!_pipeline || !_depth) [NSException raise:NSInternalInconsistencyException format:@"BSP pipeline: %@",issue];
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    simd_float3 p=[_node simdConvertPosition:camera.simdWorldPosition fromNode:nil];
    [_visibility updateAtMapPoint:simd_make_float3(p.x,-p.z,p.y)*_scale];
}

- (void)setVisibilityTexture:(id<MTLTexture>)texture bounds:(simd_float4)bounds {
    _fog=texture;
    _parameters.fogBounds=texture ? bounds : simd_make_float4(0);
}

- (void)setEffectPosition:(simd_float4)position color:(simd_float4)color {
    _parameters.effectPosition=position;
    _parameters.effectColor=color;
}

- (void)renderNode:(SCNNode *)node renderer:(SCNRenderer *)renderer arguments:(NSDictionary<NSString *,id> *)arguments {
    id<MTLRenderCommandEncoder> encoder=renderer.currentRenderCommandEncoder;
    MTLRenderPassDescriptor *pass=renderer.currentRenderPassDescriptor;
    if (!encoder || !pass.colorAttachments[0].texture) return;
    [self preparePipeline:pass reverseZ:renderer.usesReverseZ];
    // These are the active pass matrices, including reverse Z, camera shifts
    // and orthographic projection. Do not reconstruct them from a nominal FOV.
    simd_float4x4 view=SCNMatrix4ToMat4([arguments[SCNModelViewTransform] SCNMatrix4Value]);
    simd_float4x4 clip=SCNMatrix4ToMat4([arguments[SCNModelViewProjectionTransform] SCNMatrix4Value]);
    simd_float4x4 matrices[2]={view,clip}, t=simd_transpose(clip);
    simd_float4 x=t.columns[0],y=t.columns[1],z=t.columns[2],w=t.columns[3];
    simd_float4 planes[6]={w+x,w-x,w+y,w-y,z,w-z};
    BSPSurfaceParameters parameters=_parameters;
    if (parameters.effectPosition.w>0) {
        simd_float4x4 camera=SCNMatrix4ToMat4([arguments[SCNViewTransform] SCNMatrix4Value]);
        parameters.effectPosition.xyz=simd_mul(camera,simd_make_float4(parameters.effectPosition.xyz,1)).xyz;
    }
    const uint8_t *hidden=_visibility.hiddenGroups;
    [encoder pushDebugGroup:@"BSP"];
    [encoder setRenderPipelineState:_pipeline];
    [encoder setDepthStencilState:_depth];
    [encoder setCullMode:MTLCullModeBack];
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    [encoder setVertexBuffer:_vertices offset:0 atIndex:0];
    [encoder setVertexBytes:matrices length:sizeof matrices atIndex:1];
    [encoder setFragmentTexture:_fog ?: _pages.firstObject atIndex:3];
    uint16_t material=UINT16_MAX,page=UINT16_MAX;
    const BSPMetalDraw *draw=_rows.bytes, *end=draw+_rows.length/sizeof(*draw);
    _lastDraws=0;
    for (;draw<end;draw++) {
        if ((hidden && hidden[draw->group]) || Outside(draw,planes)) continue;
        if (material!=draw->material) {
            material=draw->material;
            BSPMetalMaterial *m=_materials[material];
            parameters.tint=m->tint;
            parameters.emission=m->glow;
            [encoder setFragmentBytes:&parameters length:sizeof parameters atIndex:0];
            [encoder setFragmentTexture:m->base atIndex:0];
            [encoder setFragmentTexture:m->emission atIndex:2];
            [encoder setFragmentSamplerState:m->sampler atIndex:0];
        }
        if (page!=draw->page) {
            page=draw->page;
            [encoder setFragmentTexture:_pages[page] atIndex:1];
        }
        [encoder setVertexBufferOffset:draw->vertexOffset atIndex:0];
        [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:draw->count
            indexType:draw->wide ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16
            indexBuffer:_indices indexBufferOffset:draw->indexOffset];
        _lastDraws++;
    }
    _encodedFrames++;
    [encoder popDebugGroup];
}

// MARK: - Native inspection

- (void)enumerateVertexColors:(WorldVertexColorVisitor)visitor {
    const BSPMetalDraw *draw=_rows.bytes, *end=draw+_rows.length/sizeof(*draw);
    const uint8_t *vertices=_vertices.contents;
    for (;draw<end;draw++) {
        NSUInteger next=draw+1==end ? _vertices.length : draw[1].vertexOffset;
        const BSPMetalVertex *first=(const BSPMetalVertex *)(vertices+draw->vertexOffset);
        visitor(_materials[draw->material]->sourceName,first->color,
                (next-draw->vertexOffset)/sizeof(*first),sizeof(*first));
    }
}

- (NSDictionary *)metalGeometryStats {
    return @{@"triangles":@(_triangles),@"vertices":@(_vertices.length/sizeof(BSPMetalVertex)),
             @"vertexBytes":@(_vertices.length),@"indexBytes":@(_indices.length),
             @"draws":@(_rows.length/sizeof(BSPMetalDraw)),@"materials":@(_materials.count),
             @"lightmapPages":@(_pages.count),@"encodedFrames":@(_encodedFrames),@"lastDraws":@(_lastDraws)};
}
@end
