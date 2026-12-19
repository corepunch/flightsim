#import "Render.h"
#import "SkyPanorama.h"

// A path can keep all the assets for a landscape in its own directory.
static NSURL *EnvironmentAsset(NSString *name, NSString *folder, NSString *extension) {
    NSString *directory = name.stringByDeletingLastPathComponent;
    return FSURL(directory.length ? directory : folder, name.lastPathComponent, extension);
}

static simd_float3 EnvironmentSunDirection(void) {
    return simd_normalize(simd_make_float3(-0.4f, 0.7f, -0.5f));
}

static SCNNode *EnvironmentCloudVolume(LevelCloud *definition, LevelEnvironment environment, id<MTLDevice> device) {
    enum { Width = 64, SliceHeight = 32, Slices = 48, BytesPerTexel = 2 };
    NSURL *asset = EnvironmentAsset(definition.image, @"Textures", @"rg8");
    NSData *data = asset ? [NSData dataWithContentsOfURL:asset] : nil;
    if (data.length != Width * SliceHeight * Slices * BytesPerTexel) {
        NSLog(@"Cloud volume: missing or invalid atlas %@", definition.image);
        return nil;
    }

    static id<MTLLibrary> library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"CloudVolume" withExtension:@"metal" subdirectory:@"Shaders"];
        NSString *source = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] : nil;
        NSError *error = nil;
        if (source) library = [device newLibraryWithSource:source options:nil error:&error];
        if (!library) NSLog(@"Cloud volume: shader unavailable %@", error);
    });
    if (!library) return nil;

    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm
                                                                                            width:Width
                                                                                           height:SliceHeight * Slices
                                                                                        mipmapped:NO];
    descriptor.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> atlas = [device newTextureWithDescriptor:descriptor];
    if (!atlas) return nil;
    [atlas replaceRegion:MTLRegionMake2D(0, 0, descriptor.width, descriptor.height)
             mipmapLevel:0 withBytes:data.bytes bytesPerRow:Width * BytesPerTexel];

    const struct { simd_float4 centre, size, sun, haze; } params = {
        .centre = simd_make_float4(definition.position, 0),
        .size = simd_make_float4(definition.size, 0),
        .sun = simd_make_float4(EnvironmentSunDirection(), environment.sunStrength),
        .haze = simd_make_float4(environment.fogColor, environment.fogEnd),
    };
    SCNProgram *program = [SCNProgram new];
    program.library = library;
    program.vertexFunctionName = @"cloudVolumeVertex";
    program.fragmentFunctionName = @"cloudVolumeFragment";
    program.opaque = NO;
    [program handleBindingOfBufferNamed:@"cloud" frequency:SCNBufferFrequencyPerShadable
                            usingBlock:^(id<SCNBufferStream> stream, SCNNode *node, id<SCNShadable> shadable, SCNRenderer *renderer) {
        [stream writeBytes:&params length:sizeof(params)];
    }];

    SCNBox *box = [SCNBox boxWithWidth:definition.size.x height:definition.size.y length:definition.size.z chamferRadius:0];
    SCNMaterial *material = box.firstMaterial;
    material.program = program;
    material.doubleSided = YES;
    material.blendMode = SCNBlendModeAlpha;
    material.writesToDepthBuffer = NO;
    [material setValue:[SCNMaterialProperty materialPropertyWithContents:atlas] forKey:@"densityAtlas"];
    SCNNode *node = [SCNNode nodeWithGeometry:box];
    node.simdPosition = definition.position;
    node.castsShadow = NO;
    return node;
}

// A translucent cloud has depth and parallax while the sky panorama remains at infinity.
static SCNNode *EnvironmentCloud(LevelCloud *definition) {
    NSURL *image = EnvironmentAsset(definition.image, @"Textures", @"png");
    if (!image) return nil;
    SCNPlane *plane = [SCNPlane planeWithWidth:definition.size.x height:definition.size.y];
    SCNMaterial *material = plane.firstMaterial;
    material.diffuse.contents = image;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.lightingModelName = SCNLightingModelConstant;
    material.blendMode = SCNBlendModeAlpha;
    material.writesToDepthBuffer = NO;
    SCNNode *cloud = [SCNNode nodeWithGeometry:plane];
    cloud.simdPosition = definition.position;
    cloud.constraints = @[[SCNBillboardConstraint billboardConstraint]];
    cloud.castsShadow = NO;
    return cloud;
}

static SCNNode *EnvironmentModel(NSString *name) {
    NSURL *url = EnvironmentAsset(name, @"Models", @"scn");
    SCNScene *scene = url ? [SCNScene sceneWithURL:url options:nil error:nil] : nil;
    SCNNode *node = [scene.rootNode clone];
    [node enumerateHierarchyUsingBlock:^(SCNNode *child, BOOL *stop) {
        for (SCNMaterial *material in child.geometry.materials) {
            material.lightingModelName = SCNLightingModelPhysicallyBased;
            material.roughness.contents = @1;
            material.metalness.contents = @0;
            material.diffuse.mipFilter = SCNFilterModeLinear;
            material.diffuse.maxAnisotropy = 8;
        }
    }];
    return node;
}

@implementation FlightEnvironment {
    id<FlightTerrainRenderer> _terrain;
}

- (instancetype)initWithDefinition:(LevelEnvironment)definition device:(id<MTLDevice>)device
                   terrainSettings:(FlightTerrainSettings)settings {
    if (!definition.terrain && !definition.terrainMap.length && !definition.model.length) return nil;
    if (!(self = [super init])) return nil;

    NSURL *url = EnvironmentAsset(definition.sky, @"Textures", @"jpg");
    CGImageRef panorama = url ? SkyPanoramaCreateFromURL((__bridge CFURLRef)url) : NULL;
    PlatformImage *sky = panorama ? PlatformImageFromCGImage(panorama) : nil;
    if (panorama) CGImageRelease(panorama);
    if (definition.sky.length && !sky) NSLog(@"Could not load upper sky %@", definition.sky);
    _presentation = (FlightEnvironmentPresentation){
        .background = definition.terrain ? nil : sky,
        .lightingEnvironment = sky,
        .fogColor = definition.fogColor,
        .sunDirection = EnvironmentSunDirection(),
        .fogStart = definition.fogStart,
        .fogEnd = definition.fogEnd,
        .sunStrength = definition.sunStrength,
        .grade = definition.terrain,
    };

    SCNNode *scenery = nil;
    if (definition.terrain || definition.terrainMap.length) {
        NSError *error = nil;
        id<FlightTerrainV1> terrain = [EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"terrain")
                interface:@protocol(FlightTerrainV1) version:PluginInterfaceV1 error:&error];
        if (terrain) _terrain = [terrain makeTerrain:definition device:device settings:settings sun:_presentation.sunDirection];
        else NSLog(@"Could not select the terrain renderer: %@", error.localizedDescription);
        scenery = _terrain.node;
    } else {
        scenery = EnvironmentModel(definition.model);
    }

    _node = [SCNNode node];
    if (scenery) [_node addChildNode:scenery];
    for (LevelCloud *placement in definition.clouds) {
        SCNNode *cloud = placement.size.z > 0 ? EnvironmentCloudVolume(placement, definition, device) : EnvironmentCloud(placement);
        if (cloud) [_node addChildNode:cloud];
    }
    if ([_terrain respondsToSelector:@selector(skyNode)] && _terrain.skyNode) [_node addChildNode:_terrain.skyNode];
    return self;
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    if ([_terrain respondsToSelector:_cmd]) [_terrain updateForCamera:camera viewport:viewport time:time];
}

- (void)bakeWithQueue:(id<MTLCommandQueue>)queue {
    if ([_terrain respondsToSelector:_cmd]) [_terrain bakeWithQueue:queue];
}
- (NSString *)stats { return [_terrain respondsToSelector:_cmd] ? _terrain.stats : nil; }
@end
