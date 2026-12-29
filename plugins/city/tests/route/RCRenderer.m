#import "Route.h"

// MARK: - View and directional shadow volume
static simd_float4x4 Projection(SCNCamera *lens) {
    float z=lens.zNear,f=lens.zFar,sy=1/tanf(lens.fieldOfView*M_PI/360.f);
    return (simd_float4x4){.columns={{sy*SCHeight/SCWidth,0,0,0},{0,sy,0,0},
        {0,0,z/(f-z),-1},{0,0,z*f/(f-z),0}}};
}

// Enclose the visible first 84 metres in light space. Keep the receiver
// volume on whole shadow texels to avoid crawling along stationary edges.
static simd_float4x4 SunClip(SCNNode *sun,SCNNode *camera,simd_float4x4 projection) {
    simd_float4x4 light=simd_inverse(sun.simdWorldTransform);
    simd_float4x4 basis=simd_mul(light,camera.simdWorldTransform);
    simd_float3 low=(simd_float3)FLT_MAX,high=(simd_float3)-FLT_MAX;
    for (int i=0;i<8;i++) {
        float z=i&1 ? sun.light.maximumShadowDistance : camera.camera.zNear;
        float x=z/projection.columns[0].x,y=z/projection.columns[1].y;
        simd_float3 p=simd_mul(basis,(simd_float4){i&2?x:-x,i&4?y:-y,-z,1}).xyz;
        low=simd_min(low,p); high=simd_max(high,p);
    }
    simd_float3 extent=(high-low)*.5f;
    extent.xy+=.5f;
    extent.z+=150;
    simd_float3 center=(low+high)*.5f;
    simd_float2 units=extent.xy*2.f/SCShadowSize;
    center.x=roundf(center.x/units.x)*units.x; center.y=roundf(center.y/units.y)*units.y;
    simd_float4x4 ortho={.columns={{1/extent.x,0,0,0},{0,1/extent.y,0,0},{0,0,-.5f/extent.z,0},
        {-center.x/extent.x,-center.y/extent.y,.5f+center.z*.5f/extent.z,1}}};
    return simd_mul(ortho,light);
}

static simd_float4 Radiance(SCNNode *node) {
    simd_float4 color=RCColor(node.light.color,(simd_float4)1);
    color.xyz*=node.light.intensity*.001f;
    return color;
}

static BOOL Visible(RCInstance *instance,simd_float4 planes[6]) {
    for (int i=0;i<6;i++) {
        simd_float4 p=planes[i];
        if (simd_dot(p.xyz,simd_select(instance->low,instance->high,p.xyz>=0))+p.w<0) return NO;
    }
    return YES;
}

static id<MTLDepthStencilState> Depth(id<MTLDevice> device,MTLCompareFunction compare,BOOL write) {
    MTLDepthStencilDescriptor *desc=[MTLDepthStencilDescriptor new];
    desc.depthCompareFunction=compare; desc.depthWriteEnabled=write;
    return [device newDepthStencilStateWithDescriptor:desc];
}

static id<MTLRenderPipelineState> Pipeline(id<MTLDevice> device,id<MTLLibrary> lib,BOOL sky) {
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:sky ? @"horizonVertex" : @"castShadow"];
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.layouts[4].stride=sky ? 3*sizeof(float) : sizeof(RCVertex);
    v.attributes[0].bufferIndex=4;
    v.attributes[0].format=MTLVertexFormatFloat3;
    p.vertexDescriptor=v;
    if (sky) {
        p.fragmentFunction=[lib newFunctionWithName:@"horizonPixel"];
        p.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    }
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError *error=nil;
    id<MTLRenderPipelineState> result=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if (!result) [NSException raise:@"CityPass" format:@"%@",error];
    return result;
}

// MARK: - Render passes
@implementation RCRenderer {
    SCNScene *_scene;
    SCNNode *_root;
    SCNNode *_ambient,*_sun,*_fill;
    RCStream *_stream;
    RCPalette *_palette;
    id<MTLRenderPipelineState> _sky,_caster;
    id<MTLDepthStencilState> _background,_depth,_transparent,_shadow;
    id<MTLTexture> _tile,_sunMap;
    id<MTLBuffer> _skyIndices;
    MTLRenderPassDescriptor *_shadowPass;
    NSMutableArray *_blended;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue scene:(SCNScene *)scene root:(SCNNode *)root {
    if (!(self=[super init])) return nil;
    _scene=scene;
    _root=root;
    _ambient=[root childNodeWithName:@"CityMap:sky-ambient" recursively:YES];
    _sun=[root childNodeWithName:@"CityMap:sun" recursively:YES];
    _fill=[root childNodeWithName:@"CityMap:sky-fill" recursively:YES];
    SCNNode *sky=[root childNodeWithName:@"HorizonTileSky" recursively:YES];
    SCNMaterialProperty *horizon=[sky.geometry.firstMaterial valueForKey:@"horizonTile"];
    _tile=horizon.contents;
    if (!_sun || !_ambient || !_fill || !_tile) [NSException raise:@"CityLighting" format:@"Missing production sky or daylight rig"];
    _stream=[[RCStream alloc] initWithDevice:device];
    _palette=[[RCPalette alloc] initWithDevice:device textures:[[RCTextures alloc] initWithDevice:device queue:queue]];
    _blended=[NSMutableArray array];
    NSString *source=[NSString stringWithContentsOfFile:@"plugins/sky/shaders/HorizonTileSky.metal" encoding:NSUTF8StringEncoding error:NULL];
    source=[source stringByAppendingString:@"\nvertex float4 castShadow(V v [[stage_in]],constant float4x4& clip [[buffer(1)]]) { return clip*float4(v.p,1); }"];
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];
    if (!lib) [NSException raise:@"CitySky" format:@"%@",error];
    _sky=Pipeline(device,lib,YES); _caster=Pipeline(device,lib,NO);
    _background=Depth(device,MTLCompareFunctionAlways,NO);
    _depth=Depth(device,MTLCompareFunctionGreaterEqual,YES);
    _transparent=Depth(device,MTLCompareFunctionGreaterEqual,NO);
    _shadow=Depth(device,MTLCompareFunctionLessEqual,YES);
    static const uint16_t indices[]={4,5,6,4,6,7,5,1,2,5,2,6,1,0,3,1,3,2,0,4,7,0,7,3,3,7,6,3,6,2,0,1,5,0,5,4};
    _skyIndices=[device newBufferWithBytes:indices length:sizeof(indices) options:MTLResourceStorageModeShared];
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
        width:SCShadowSize height:SCShadowSize mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    d.storageMode=MTLStorageModePrivate;
    _sunMap=[device newTextureWithDescriptor:d];
    _shadowPass=[MTLRenderPassDescriptor renderPassDescriptor];
    _shadowPass.depthAttachment.texture=_sunMap;
    _shadowPass.depthAttachment.loadAction=MTLLoadActionClear;
    _shadowPass.depthAttachment.storeAction=MTLStoreActionStore;
    _shadowPass.depthAttachment.clearDepth=1;
    return self;
}

- (void)sky:(id<MTLRenderCommandEncoder>)encoder frame:(RCFrame *)frame {
    static const float points[][3]={{-1,-1,-1},{1,-1,-1},{1,1,-1},{-1,1,-1},
                                    {-1,-1,1},{1,-1,1},{1,1,1},{-1,1,1}};
    NSColor *clear=[_scene.fogColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    simd_float4 grade[]={{1,1,1,0},{0},{clear.redComponent,clear.greenComponent,clear.blueComponent,0},{0}};
    [encoder setRenderPipelineState:_sky];
    [encoder setDepthStencilState:_background];
    [encoder setVertexBytes:points length:sizeof(points) atIndex:4];
    [encoder setVertexBytes:frame length:3*sizeof(simd_float4x4) atIndex:0];
    [encoder setFragmentTexture:_tile atIndex:0];
    [encoder setFragmentBytes:grade length:sizeof(grade) atIndex:2];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:36 indexType:MTLIndexTypeUInt16
                       indexBuffer:_skyIndices indexBufferOffset:0];
}

- (void)draw:(NSArray<RCInstance *> *)objects encoder:(id<MTLRenderCommandEncoder>)encoder
        frame:(RCFrame *)frame shadow:(BOOL)shadow translucent:(BOOL)translucent {
    simd_float4x4 clip=shadow ? frame->light : simd_mul(frame->projection,frame->viewTransform);
    simd_float4x4 t=simd_transpose(clip);
    simd_float4 x=t.columns[0],y=t.columns[1],z=t.columns[2],w=t.columns[3];
    simd_float4 planes[]={w+x,w-x,w+y,w-y,z,w-z};
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    if (shadow) {
        [encoder setDepthStencilState:_shadow];
        [encoder setDepthBias:1 slopeScale:1.5 clamp:0];
    } else {
        [encoder setVertexBytes:frame length:sizeof(*frame) atIndex:1];
        [encoder setFragmentBytes:frame length:sizeof(*frame) atIndex:1];
        [encoder setFragmentTexture:_sunMap atIndex:1];
    }
    id<MTLRenderPipelineState> previous=nil;
    for (RCInstance *item in objects) {
        if (shadow && !item->castsShadow) continue;
        if (!Visible(item,planes)) continue;
        RCMesh *mesh=item->mesh;
        if (!mesh->data) [_stream prepare:mesh];
        BOOL added=NO,prepared=NO;
        for (RCPart *part in mesh->parts) {
            SCNMaterial *material=part->material;
            RCSurface *surface=shadow && !part->alphaTest ? nil : [_palette surface:material];
            if (!shadow && surface->blend!=translucent) {
                if (!translucent && !added) { [_blended addObject:item]; added=YES; }
                continue;
            }
            if (!prepared) {
                if (shadow) {
                    simd_float4x4 transform=simd_mul(clip,item->model);
                    [encoder setVertexBytes:&transform length:sizeof(transform) atIndex:1];
                } else {
                    RCNode node={0};
                    node.shadeWords=mesh->shadeWords;
                    [encoder setVertexBuffer:mesh->shading offset:mesh->shadeOffset atIndex:3];
                    node.modelViewTransform=simd_mul(frame->viewTransform,item->model);
                    node.normalTransform=simd_transpose(simd_inverse(node.modelViewTransform));
                    [encoder setVertexBytes:&node length:sizeof(node) atIndex:2];
                }
                [encoder setVertexBuffer:mesh->data offset:0 atIndex:shadow?4:0];
                prepared=YES;
            }
            [encoder setCullMode:material.doubleSided ? MTLCullModeNone :
                material.cullMode==SCNCullModeFront ? MTLCullModeFront : MTLCullModeBack];
            if (shadow) {
                id<MTLRenderPipelineState> caster=part->alphaTest ? surface->cutout : _caster;
                if (previous!=caster) {
                    [encoder setRenderPipelineState:caster];
                    previous=caster;
                }
                if (part->alphaTest) {
                    [encoder setVertexBuffer:mesh->data offset:0 atIndex:0];
                    [encoder setFragmentBytes:&surface->uniforms length:sizeof(RCUniforms) atIndex:2];
                    [encoder setFragmentSamplerState:surface->sampler atIndex:0];
                    [encoder setFragmentTexture:surface->maps.firstObject atIndex:0];
                }
            } else {
                if (previous!=surface->pipeline) {
                    previous=surface->pipeline;
                    [encoder setRenderPipelineState:previous];
                }
                [encoder setDepthStencilState:material.writesToDepthBuffer ? _depth : _transparent];
                [encoder setFragmentBytes:&surface->uniforms length:sizeof(RCUniforms) atIndex:2];
                [encoder setFragmentSamplerState:surface->sampler atIndex:0];
                NSUInteger slot=0;
                for (id<MTLTexture> texture in surface->maps) {
                    [encoder setFragmentTexture:texture atIndex:slot ? slot+1 : 0];
                    slot++;
                }
            }
            [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:part->count indexType:part->type
                               indexBuffer:mesh->data indexBufferOffset:part->offset];
        }
    }
}

- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass
        camera:(SCNNode *)camera time:(double)time {
    RCFrame frame={0};
    frame.inverseViewTransform=camera.simdWorldTransform;
    frame.viewTransform=simd_inverse(frame.inverseViewTransform);
    frame.projection=Projection(camera.camera);
    frame.light=SunClip(_sun,camera,frame.projection);
    frame.ambient=Radiance(_ambient); frame.sun=Radiance(_sun); frame.fill=Radiance(_fill);
    frame.sunDirection=simd_mul(frame.viewTransform,simd_make_float4(-_sun.simdWorldFront,0));
    frame.fillDirection=simd_mul(frame.viewTransform,simd_make_float4(-_fill.simdWorldFront,0));
    frame.fogColor=RCColor(_scene.fogColor,(simd_float4)0);
    frame.fog=(simd_float4){_scene.fogStartDistance,_scene.fogEndDistance,_scene.fogDensityExponent,
                            [(NSColor *)_sun.light.shadowColor alphaComponent]};
    frame.time=time;
    NSArray *objects=[_stream update:_root camera:camera];
    id<MTLRenderCommandEncoder> sun=[command renderCommandEncoderWithDescriptor:_shadowPass];
    [self draw:objects encoder:sun frame:&frame shadow:YES translucent:NO];
    [sun endEncoding];
    pass.depthAttachment.clearDepth=0;
    id<MTLRenderCommandEncoder> color=[command renderCommandEncoderWithDescriptor:pass];
    [self sky:color frame:&frame];
    [_blended removeAllObjects];
    [self draw:objects encoder:color frame:&frame shadow:NO translucent:NO];
    [self draw:_blended encoder:color frame:&frame shadow:NO translucent:YES];
    [color endEncoding];
    [_blended removeAllObjects];
}
@end
