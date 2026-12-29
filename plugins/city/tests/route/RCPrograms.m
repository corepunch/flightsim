#import "Route.h"

// MARK: - Compile the authored geometry, surface, lighting and fragment stages
@interface RCProgram : NSObject {
@public
    id<MTLRenderPipelineState> pipeline,cutout;
    NSArray<NSString *> *maps,*values;
}
@end
@implementation RCProgram
@end
@implementation RCSurface
@end

static NSString *Body(NSString *source,NSMutableArray *maps,NSMutableArray *values,
                      NSMutableString *declarations,NSMutableString *bindings,NSMutableString *varyings) {
    if (!source.length) return @"";
    NSRange start=[source rangeOfString:@"#pragma body"];
    if (start.location==NSNotFound) return source;
    NSString *section=@"";
    for (NSString *raw in [[source substringToIndex:start.location] componentsSeparatedByString:@"\n"]) {
        NSString *line=[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!line.length || [line hasPrefix:@"//"]) continue;
        if ([line hasPrefix:@"#pragma"]) { section=line; continue; }
        if ([section isEqual:@"#pragma varyings"]) { [varyings appendFormat:@"%@\n",line]; continue; }
        for (NSString *field in [line componentsSeparatedByString:@";"]) {
            NSString *decl=[field stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!decl.length || [decl hasPrefix:@"//"]) continue;
            NSArray *tokens=[decl componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSString *type=tokens.firstObject,*name=tokens.lastObject;
            if ([type hasPrefix:@"texture"]) {
                if ([maps containsObject:name]) continue;
                [declarations appendFormat:@", %@ [[texture(%lu)]]",decl,(unsigned long)maps.count+2];
                [maps addObject:name];
            } else {
                if ([values containsObject:name]) continue;
                NSString *channels=@{@"float":@"x",@"float2":@"xy",@"float3":@"xyz",@"float4":@"xyzw"}[type];
                if (!channels || values.count>=12)
                    [NSException raise:@"CityMaterial" format:@"Unsupported shader field %@",decl];
                [bindings appendFormat:@"%@=mat.args[%lu].%@;\n",decl,(unsigned long)values.count,channels];
                [values addObject:name];
            }
        }
    }
    return [source substringFromIndex:NSMaxRange(start)];
}

static RCProgram *Compile(id<MTLDevice> device,NSString *base,NSDictionary *modifiers,BOOL blend,NSString *label) {
    NSMutableString *source=[base mutableCopy],*textures=[NSMutableString string],*bindings=[NSMutableString string];
    NSMutableString *varyings=[NSMutableString string];
    NSMutableArray *maps=[NSMutableArray array],*values=[NSMutableArray array];
    BOOL alphaTest=[modifiers[SCNShaderModifierEntryPointFragment] containsString:@"discard_fragment"];
    if (alphaTest) {
        NSString *depth=[NSString stringWithContentsOfFile:@"plugins/city/tests/route/Cutout.metal" encoding:NSUTF8StringEncoding error:NULL];
        [source appendString:depth];
    }
    NSArray *stages=@[SCNShaderModifierEntryPointGeometry,SCNShaderModifierEntryPointSurface,
                      SCNShaderModifierEntryPointLightingModel,SCNShaderModifierEntryPointFragment];
    NSArray *tokens=@[@"// @geometry",@"// @surface",@"// @lighting",@"// @fragment"];
    for (NSUInteger i=0;i<stages.count;i++) {
        NSString *body=Body(modifiers[stages[i]],maps,values,textures,bindings,varyings);
        if (!body.length && i==2)
            // SceneKit exposes the unoccluded light to custom lighting modifiers.
            body=@"_lightingContribution.diffuse+=saturate(dot(_surface.normal,_light.direction))*_light.intensity.rgb*(k==0 ? shade : 1.f);";
        [source replaceOccurrencesOfString:tokens[i] withString:body options:0 range:NSMakeRange(0,source.length)];
    }
    [source replaceOccurrencesOfString:@"// @varyings" withString:varyings options:0 range:NSMakeRange(0,source.length)];
    [source replaceOccurrencesOfString:@"/* @maps */" withString:textures options:0 range:NSMakeRange(0,source.length)];
    [source replaceOccurrencesOfString:@"// @uniforms" withString:bindings options:0 range:NSMakeRange(0,source.length)];
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];
    if (!lib) [NSException raise:@"CityMaterial" format:@"%@ shader failed: %@",label,error.localizedDescription];
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.label=label;
    p.vertexFunction=[lib newFunctionWithName:@"cityVertex"];
    p.fragmentFunction=[lib newFunctionWithName:@"cityPixel"];
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.layouts[0].stride=sizeof(RCVertex);
    v.attributes[0].format=MTLVertexFormatFloat3;
    v.attributes[1].format=MTLVertexFormatFloat2;
    v.attributes[1].offset=offsetof(RCVertex,uv);
    p.vertexDescriptor=v;
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    MTLRenderPipelineColorAttachmentDescriptor *color=p.colorAttachments[0];
    color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    if (blend) {
        color.blendingEnabled=YES;
        color.sourceRGBBlendFactor=color.sourceAlphaBlendFactor=MTLBlendFactorOne;
        color.destinationRGBBlendFactor=color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    }
    RCProgram *program=[RCProgram new];
    program->pipeline=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if (!program->pipeline) [NSException raise:@"CityMaterial" format:@"%@ pipeline: %@",label,error];
    if (alphaTest) {
        MTLRenderPipelineDescriptor *shadow=[MTLRenderPipelineDescriptor new];
        shadow.vertexDescriptor=v;
        shadow.vertexFunction=[lib newFunctionWithName:@"cutoutVertex"];
        shadow.fragmentFunction=[lib newFunctionWithName:@"cutoutPixel"];
        shadow.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
        program->cutout=[device newRenderPipelineStateWithDescriptor:shadow error:&error];
        if (!program->cutout) [NSException raise:@"CityMaterial" format:@"Cutout pipeline: %@",error];
    }
    program->values=values;
    program->maps=maps;
    return program;
}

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
        program=Compile(_device,_base,modifiers,blend,m.name ?: @"Harbor");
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
