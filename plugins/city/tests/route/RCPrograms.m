#import "Route.h"

// MARK: - Compile the authored geometry, surface, lighting and fragment stages

// MARK: - Immutable bindings shared by resident instances
static MTLSamplerAddressMode Address(SCNWrapMode wrap) {
    switch (wrap) {
        case SCNWrapModeRepeat: return MTLSamplerAddressModeRepeat;
        case SCNWrapModeMirror: return MTLSamplerAddressModeMirrorRepeat;
        case SCNWrapModeClampToBorder: return MTLSamplerAddressModeClampToZero;
        default: return MTLSamplerAddressModeClampToEdge;
    }
}

simd_float4 RCColor(id value,simd_float4 fallback) {
    if (![value isKindOfClass:NSColor.class]) return fallback;
    static NSColorSpace *linear;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
        linear=[[NSColorSpace alloc] initWithCGColorSpace:space];
        CGColorSpaceRelease(space);
    });
    NSColor *c=[value colorUsingColorSpace:linear];
    return (simd_float4){c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent};
}

static simd_float4 Argument(id value) {
    if ([value isKindOfClass:NSNumber.class]) return (simd_float4){[value floatValue],0,0,0};
    if ([value isKindOfClass:NSValue.class]) {
        const char *type=[value objCType];
        if (!strcmp(type,@encode(SCNVector3))) {
            SCNVector3 v=[value SCNVector3Value];
            return (simd_float4){v.x,v.y,v.z,0};
        }
        if (!strcmp(type,@encode(SCNVector4)) || !strcmp(type,@encode(NSRect))) {
            SCNVector4 v=[value SCNVector4Value];
            return (simd_float4){v.x,v.y,v.z,v.w};
        }
    }
    [NSException raise:@"CityMaterial" format:@"Unsupported uniform %@",value];
    return (simd_float4)0;
}

@implementation RCPalette {
    id<MTLDevice> _device;
    RCTextures *_textures;
    NSString *_base;
    NSMapTable *_resident;
    NSMutableDictionary *_programs,*_samplers;
    id<MTLTexture> _white;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device textures:(RCTextures *)textures {
    if (!(self=[super init])) return nil;
    _device=device; _textures=textures;
    _resident=[NSMapTable weakToStrongObjectsMapTable];
    _programs=[NSMutableDictionary dictionary];
    _samplers=[NSMutableDictionary dictionary];
    _white=[textures texture:NSColor.whiteColor];
    _base=[NSString stringWithContentsOfFile:@"plugins/city/tests/route/City.metal" encoding:NSUTF8StringEncoding error:NULL];
    if (!_base.length) [NSException raise:@"CityMaterial" format:@"Missing City.metal"];
    return self;
}
- (RCSurface *)surface:(SCNMaterial *)m {
    RCSurface *surface=[_resident objectForKey:m];
    if (surface) return surface;
    surface=[RCSurface new];
    NSDictionary *modifiers=m.shaderModifiers ?: @{};
    BOOL blend=!m.writesToDepthBuffer || m.transparency<1;
    for (NSString *modifier in modifiers.allValues)
        if ([modifier containsString:@"#pragma transparent"]) blend=YES;
    surface->blend=blend;
    NSArray *key=@[modifiers,@(blend)];
    RCProgram *program=_programs[key];
    if (!program) {
        NSDictionary *stages=@{@"geometry":modifiers[SCNShaderModifierEntryPointGeometry] ?: @"",
                               @"surface":modifiers[SCNShaderModifierEntryPointSurface] ?: @"",
                               @"lighting":modifiers[SCNShaderModifierEntryPointLightingModel] ?: @"",
                               @"fragment":modifiers[SCNShaderModifierEntryPointFragment] ?: @""};
        program=[RCShader compileDevice:_device base:_base modifiers:stages blend:blend label:m.name ?: @"Harbor" direct:NO];
        _programs[key]=program;
    }
    surface->pipeline=program->pipeline;
    surface->cutout=program->cutout;
    SCNMaterialProperty *diffuse=m.diffuse;
    RCUniforms *u=&surface->uniforms;
    u->tint=RCColor(diffuse.contents,(simd_float4)1);
    u->tint.xyz*=diffuse.intensity;
    u->ambient=RCColor(m.ambient.contents,(simd_float4){.2,.2,.2,1});
    u->ambient.xyz*=m.ambient.intensity;
    u->multiply=RCColor(m.multiply.contents,(simd_float4)1);
    u->emission=RCColor(m.emission.contents,(simd_float4)0);
    SCNMatrix4 t=diffuse.contentsTransform;
    u->uv0=(simd_float4){t.m11,t.m21,t.m41,0};
    u->uv1=(simd_float4){t.m12,t.m22,t.m42,0};
    u->params=(simd_float4){[m.lightingModelName isEqual:SCNLightingModelConstant],m.transparency,m.locksAmbientWithDiffuse,0};
    for (NSUInteger i=0;i<program->values.count;i++)
        u->args[i]=Argument([m valueForKey:program->values[i]]);
    id<MTLTexture> base=(!diffuse.contents || [diffuse.contents isKindOfClass:NSColor.class]) ?
        _white : [_textures texture:diffuse.contents];
    if (!base) [NSException raise:@"CityMaterial" format:@"Missing diffuse %@",m.name];
    NSMutableArray *maps=[NSMutableArray arrayWithObject:base];
    for (NSString *name in program->maps) {
        id property=[m valueForKey:name];
        id contents=[property isKindOfClass:SCNMaterialProperty.class] ? [property contents] : property;
        id<MTLTexture> texture=[_textures texture:contents];
        if (!texture) [NSException raise:@"CityMaterial" format:@"Missing %@ on %@",name,m.name];
        [maps addObject:texture];
    }
    surface->maps=maps;
    NSArray *sampling=@[@(diffuse.wrapS),@(diffuse.wrapT),@(diffuse.mipFilter),@(diffuse.maxAnisotropy)];
    surface->sampler=_samplers[sampling];
    if (!surface->sampler) {
        MTLSamplerDescriptor *s=[MTLSamplerDescriptor new];
        s.sAddressMode=Address(diffuse.wrapS); s.tAddressMode=Address(diffuse.wrapT);
        s.minFilter=s.magFilter=MTLSamplerMinMagFilterLinear;
        if (diffuse.mipFilter!=SCNFilterModeNone) s.mipFilter=MTLSamplerMipFilterLinear;
        s.maxAnisotropy=MIN(16,MAX(1,diffuse.maxAnisotropy));
        surface->sampler=[_device newSamplerStateWithDescriptor:s];
        _samplers[sampling]=surface->sampler;
    }
    [_resident setObject:surface forKey:m];
    return surface;
}
@end
