#import "BreachDepot.h"
#import <Metal/Metal.h>

// Project onto the actual scenery, including walls, lamps and raised cover.
// The same world coordinates drive the tactical grid on the deck.
static NSString *const FogShader =
    @"#pragma arguments\n"
     "texture2d<float> squadFog;\n"
     "float4 fogBounds;\n"
     "#pragma body\n"
     "constexpr sampler fogSampler(filter::linear, address::clamp_to_zero);\n"
     "float2 deck = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
     "float2 fogUV = (deck - fogBounds.xy) * fogBounds.zw;\n"
     "float sight = squadFog.sample(fogSampler,fogUV).r;\n"
     "float3 scene = _output.color.rgb;\n"
     "float grey = dot(scene,float3(0.2126,0.7152,0.0722));\n"
     "float3 memory = float3(0.65,0.82,1.0) * grey;\n"
     "float3 terrain = mix(memory,scene,smoothstep(0.33,1.0,sight));\n"
     "_output.color.rgb = mix(float3(0.003,0.006,0.010),terrain,sight);";

@implementation BreachDepotFog {
    id<MTLDevice> _device;
    __weak id<WorldMetalSurfaceRenderer> _world;
    simd_float4 _bounds;
    NSSet<SCNMaterial *> *_surfaces;
}

- (instancetype)initWithDepot:(BreachDepot *)depot map:(const BreachTacticsMap *)map {
    if (!(self=[super init])) return nil;
    _world=depot.staticWorld;
    _device=depot.metalDevice;
    NSMutableSet *materials=[NSMutableSet set];
    [depot.node enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        if (node.geometry) [materials addObjectsFromArray:node.geometry.materials];
    }];
    _surfaces=[materials copy];
    const float step=BreachTacticsCellMeters;
    _bounds=(simd_float4){map->originX-step*.5f,map->originZ-step*.5f,1/(map->width*step),1/(map->height*step)};
    NSValue *bounds=[NSValue valueWithSCNVector4:SCNVector4Make(_bounds.x,_bounds.y,_bounds.z,_bounds.w)];
    for (SCNMaterial *surface in _surfaces) {
        NSMutableDictionary *shaders=[surface.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
        shaders[SCNShaderModifierEntryPointFragment]=FogShader;
        surface.shaderModifiers=shaders;
        [surface setValue:bounds forKey:@"fogBounds"];
    }
    return self;
}

- (void)update:(const BreachTacticsFog *)fog map:(const BreachTacticsMap *)map {
    const int width=map->width*BreachFogSamples, height=map->height*BreachFogSamples;
    NSMutableData *mask=[NSMutableData dataWithLength:width*height];
    BreachTacticsFogMask(fog,map,0,mask.mutableBytes);
    // Publish a complete snapshot while SceneKit can still be drawing the previous one.
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                                                width:width height:height mipmapped:NO];
    desc.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[_device newTextureWithDescriptor:desc];
    if (!texture) return;
    [texture replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0 withBytes:mask.bytes bytesPerRow:width];
    [_world setVisibilityTexture:texture bounds:_bounds];
    SCNMaterialProperty *property=[SCNMaterialProperty materialPropertyWithContents:texture];
    for (SCNMaterial *surface in _surfaces) [surface setValue:property forKey:@"squadFog"];
}
@end
