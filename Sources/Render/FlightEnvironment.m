#import "Render.h"
#import "SkyPanorama.h"
#import "../World/BSPWorld.h"
#import <ImageIO/ImageIO.h>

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

static SCNMaterial *EnvironmentBSPMaterial(NSString *name, CGSize *size) {
    BOOL quake3 = [name hasPrefix:@"textures/"];
    NSString *asset = quake3 ? [name substringFromIndex:@"textures/".length] : name;
    NSArray<NSString *> *roots = quake3 ? @[@"textures", @"Textures"] : @[@"Textures", @"textures"];
    NSURL *texture = nil;
    for (NSString *root in roots) {
        NSString *directory = [root stringByAppendingPathComponent:asset.stringByDeletingLastPathComponent];
        texture = FSURLWithFallbackExtension(directory, asset.lastPathComponent, @"jpg", @"png") ?:
                  FSURL(directory, asset.lastPathComponent, @"tga");
        if (texture) break;
    }
    CGImageSourceRef source = texture ? CGImageSourceCreateWithURL((__bridge CFURLRef)texture, NULL) : NULL;
    NSDictionary *info = source ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL)) : nil;
    if (source) CFRelease(source);
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = texture ?: [SKColor grayColor];
    material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeRepeat;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    *size = info ? CGSizeMake([info[(__bridge id)kCGImagePropertyPixelWidth] doubleValue],
                              [info[(__bridge id)kCGImagePropertyPixelHeight] doubleValue]) : CGSizeMake(1, 1);
    return material;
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
    ProceduralTerrain *_terrain;
    BSPWorld *_bspWorld;
}

- (instancetype)initWithDefinition:(LevelEnvironment)definition device:(id<MTLDevice>)device
                   terrainSettings:(FlightTerrainSettings)settings {
    if (!definition.terrain && !definition.terrainMap.length && !definition.bsp.length && !definition.model.length) return nil;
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
    if (definition.terrain) {
        NSURL *shaders = [[NSBundle.mainBundle URLForResource:@"Terrain" withExtension:@"metal" subdirectory:@"Shaders"] URLByDeletingLastPathComponent];
        id<MTLLibrary> library = [ProceduralTerrain libraryWithDevice:device shaderDirectory:shaders];
        _terrain = [[ProceduralTerrain alloc] initWithLibrary:library cells:settings.cells treeCells:settings.treeCells
                                                   mapTexels:settings.mapTexels hdr:settings.hdr fixedTerrain:settings.fixedTerrain];
        _terrain.environment = definition;
        _terrain.sunDirection = _presentation.sunDirection;
        if (definition.terrainImage.length) {
            NSURL *image = FSURL(@"Data/Terrain", definition.terrainImage, @"jpg");
            if (!image) NSLog(@"Could not load terrain image %@", definition.terrainImage);
            [_terrain setSatelliteImage:image width:definition.terrainImageSize];
        }
        scenery = _terrain.node;
    } else if (definition.terrainMap.length) {
        NSURL *map = EnvironmentAsset(definition.terrainMap, @"Terrain", @"json");
        NSURL *buildingTextures = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Terrain/Buildings" isDirectory:YES];
        float fogEnd = definition.fogEnd > definition.fogStart ? definition.fogEnd : 0;
        if (map) scenery = TerrainMapNode(map, buildingTextures, settings.treeCells > 0, fogEnd, _presentation.sunDirection, device);
        else NSLog(@"Could not load terrain map %@", definition.terrainMap);
    } else if (definition.bsp.length) {
        NSURL *url = EnvironmentAsset(definition.bsp, @"Maps", @"bsp");
        NSError *error = nil;
        if (url) _bspWorld = [[BSPWorld alloc] initWithURL:url unitsPerMeter:32 materialFor:^SCNMaterial *(NSString *name, CGSize *size) {
            return EnvironmentBSPMaterial(name, size);
        } error:&error];
        if (!_bspWorld) NSLog(@"Could not load BSP world %@: %@", definition.bsp, error.localizedDescription ?: @"file missing");
        scenery = _bspWorld.node;
    } else {
        scenery = EnvironmentModel(definition.model);
    }

    _node = [SCNNode node];
    if (scenery) [_node addChildNode:scenery];
    for (LevelCloud *placement in definition.clouds) {
        SCNNode *cloud = placement.size.z > 0 ? EnvironmentCloudVolume(placement, definition, device) : EnvironmentCloud(placement);
        if (cloud) [_node addChildNode:cloud];
    }
    if (_terrain) [_node addChildNode:_terrain.skyNode];
    return self;
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    [_terrain updateForCamera:camera viewport:viewport time:time];
    [_bspWorld updateForCamera:camera viewport:viewport time:time];
}

- (void)bakeWithQueue:(id<MTLCommandQueue>)queue { [_terrain bakeWithQueue:queue]; }
- (NSString *)stats { return _terrain.stats; }
@end
