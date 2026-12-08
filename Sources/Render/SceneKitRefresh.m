#import "Render.h"
#import "Shared.h"
#import "Common.h"
#import <ImageIO/ImageIO.h>
#import <mach/mach.h>
#import <QuartzCore/CAMetalLayer.h>


typedef NS_ENUM(int, RefModelKind) { RefKindNone, RefKindShip, RefKindCapital, RefKindProjectile, RefKindPickup };

// A registered model: what its name says and the prototype that keeps it on the GPU.
@interface RefModelEntry : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) RefModelKind kind;
@property (nonatomic) const ShipDef *ship;
@property (nonatomic) const ProjectileDef *projectile;
@property (nonatomic) const PickupDef *pickup;
@property (nonatomic, copy) NSString *asset, *style;
@property (nonatomic, strong) ModelInfo *info;
@property (nonatomic, strong) SCNNode *prototype;
@property (nonatomic, strong) SCNNode *preview;   // -previewForModel:, built on first use
@end
@implementation RefModelEntry
@end

// The nodes drawing one entity.
@interface RefEntityNode : NSObject
@property (nonatomic) RefModel model;
@property (nonatomic) uint8_t kind;
@property (nonatomic, strong) SCNNode *node;
@property (nonatomic, strong) ShipView *ship;
@property (nonatomic, strong) CapitalView *capital;
@property (nonatomic, strong) ProjectileTrail *trail;
@property (nonatomic, strong) SCNNode *spinner;     // pickups: the mesh, turned about its up axis each frame
@property (nonatomic, strong) SCNNode *halo;        // pickups: the glow, pulsing with the mesh
@property (nonatomic) float spin;                   // radians per second
@property (nonatomic) float phase;                  // pickups: where in the pulse this one starts
@property (nonatomic) BOOL seen;
@end
@implementation RefEntityNode
@end

// Scenery is game data: an authored model with a panorama, or the procedural terrain
// with its own sky dome. This view owns whichever the level asks for, and the haze.
@interface WorldBackdrop : NSObject <WorldRenderer>
@property (nonatomic, readonly) SCNNode *node;
@property (nonatomic, readonly) LevelEnvironment definition;
@property (nonatomic, readonly) NSURL *sky;
@property (nonatomic, readonly) SCNNode *skyClouds;
@property (nonatomic, readonly) ProceduralTerrain *terrain;
- (instancetype)initWithDefinition:(LevelEnvironment)definition device:(id<MTLDevice>)device cells:(NSUInteger)cells
                         treeCells:(NSUInteger)treeCells mapTexels:(NSUInteger)mapTexels hdr:(BOOL)hdr
                      fixedTerrain:(BOOL)fixedTerrain;
@end
@implementation WorldBackdrop {
    BSPWorld *_bspWorld;
}

// A path can keep all the assets for a landscape in its own directory.
static NSURL *BackdropAsset(NSString *name, NSString *folder, NSString *extension) {
    NSString *directory = name.stringByDeletingLastPathComponent;
    return FSURL(directory.length ? directory : folder, name.lastPathComponent, extension);
}

static simd_float3 BackdropSunDirection(void) {
    return simd_normalize(simd_make_float3(-0.4f, 0.7f, -0.5f));
}

static SCNNode *BackdropCloudVolume(LevelCloud *definition, LevelEnvironment environment, id<MTLDevice> device) {
    enum { Width = 64, SliceHeight = 32, Slices = 48, BytesPerTexel = 2 };
    NSURL *asset = BackdropAsset(definition.image, @"Textures", @"rg8");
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
        .sun = simd_make_float4(BackdropSunDirection(), environment.sunStrength),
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
static SCNNode *BackdropCloud(LevelCloud *definition) {
    NSURL *image = BackdropAsset(definition.image, @"Textures", @"png");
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

- (instancetype)initWithDefinition:(LevelEnvironment)definition device:(id<MTLDevice>)device cells:(NSUInteger)cells
                         treeCells:(NSUInteger)treeCells mapTexels:(NSUInteger)mapTexels hdr:(BOOL)hdr
                      fixedTerrain:(BOOL)fixedTerrain {
    if ((self = [super init])) {
        _definition = definition;
        if (definition.terrain) {
            NSURL *shaders = [[NSBundle.mainBundle URLForResource:@"Terrain" withExtension:@"metal" subdirectory:@"Shaders"] URLByDeletingLastPathComponent];
            _terrain = [[ProceduralTerrain alloc] initWithLibrary:[ProceduralTerrain libraryWithDevice:device shaderDirectory:shaders]
                                                            cells:cells treeCells:treeCells mapTexels:mapTexels hdr:hdr fixedTerrain:fixedTerrain];
            _terrain.environment = definition;
            if (definition.terrainImage.length) {
                NSURL *image = FSURL(@"Data/Terrain", definition.terrainImage, @"jpg");
                if (!image) NSLog(@"Could not load terrain image %@", definition.terrainImage);
                [_terrain setSatelliteImage:image width:definition.terrainImageSize];
            }
            _node = _terrain.node;
        } else if (definition.terrainMap.length) {
            NSURL *map = BackdropAsset(definition.terrainMap, @"Terrain", @"json");
            NSURL *buildingTextures = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Terrain/Buildings" isDirectory:YES];
            _node = (map ? TerrainMapNode(map, buildingTextures, treeCells > 0, definition.fogEnd > definition.fogStart ? definition.fogEnd : 0, BackdropSunDirection(), device) : nil) ?: [SCNNode node];
            if (!map) NSLog(@"Could not load terrain map %@", definition.terrainMap);
        } else if (definition.bsp.length) {
            NSURL *url=BackdropAsset(definition.bsp, @"Maps", @"bsp");
            NSError *error=nil;
            BSPWorld *world=url ? [[BSPWorld alloc] initWithURL:url unitsPerMeter:32 materialFor:^SCNMaterial *(NSString *name, CGSize *size) {
                NSString *asset=[name hasPrefix:@"textures/"] ? [name substringFromIndex:@"textures/".length] : name;
                NSString *directory=[@"Textures" stringByAppendingPathComponent:asset.stringByDeletingLastPathComponent];
                NSURL *texture=FSURL(directory,asset.lastPathComponent,@"png") ?:
                    FSURL(directory,asset.lastPathComponent,@"tga") ?: FSURL(directory,asset.lastPathComponent,@"jpg");
                CGImageSourceRef src=texture ? CGImageSourceCreateWithURL((__bridge CFURLRef)texture,NULL) : NULL;
                NSDictionary *info=src ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src,0,NULL)) : nil;
                if (src) CFRelease(src);
                SCNMaterial *m=[SCNMaterial material];
                m.lightingModelName=SCNLightingModelConstant;
                m.diffuse.contents=texture ?: [SKColor grayColor];
                m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;
                m.diffuse.mipFilter=SCNFilterModeLinear;
                *size=info ? CGSizeMake([info[(__bridge id)kCGImagePropertyPixelWidth] doubleValue],
                                        [info[(__bridge id)kCGImagePropertyPixelHeight] doubleValue]) : CGSizeMake(1,1);
                return m;
            } error:&error] : nil;
            _bspWorld=world;
            _node=world.node ?: [SCNNode node];
            if (!world) NSLog(@"Could not load BSP world %@: %@",definition.bsp,error.localizedDescription ?: @"file missing");
        } else {
            NSURL *url = BackdropAsset(definition.model, @"Models", @"scn");
            SCNScene *scene = url ? [SCNScene sceneWithURL:url options:nil error:nil] : nil;
            _node = [scene.rootNode clone] ?: [SCNNode node];
            [_node enumerateHierarchyUsingBlock:^(SCNNode *child, BOOL *stop) {
                for (SCNMaterial *material in child.geometry.materials) {
                    material.lightingModelName = SCNLightingModelPhysicallyBased;
                    material.roughness.contents = @1;
                    material.metalness.contents = @0;
                    material.diffuse.mipFilter = SCNFilterModeLinear;
                    material.diffuse.maxAnisotropy = 8;
                }
            }];
        }
        _skyClouds = [SCNNode node];
        for (LevelCloud *placement in definition.clouds) {
            SCNNode *cloud = placement.size.z > 0 ? BackdropCloudVolume(placement, definition, device) : BackdropCloud(placement);
            if (cloud) [_skyClouds addChildNode:cloud];
        }
        SCNNode *root=[SCNNode node];
        [root addChildNode:_node];
        [root addChildNode:_skyClouds];
        if (_terrain) [root addChildNode:_terrain.skyNode];
        _node=root;
        _sky = BackdropAsset(definition.sky, @"Textures", @"jpg");
    }
    return self;
}
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    [_terrain updateForCamera:camera viewport:viewport time:time];
    [_bspWorld updateForCamera:camera viewport:viewport time:time];
}
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue { [_terrain bakeWithQueue:queue]; }
@end

@implementation SceneKitRefresh {
    __weak id<SCNSceneRenderer> _renderer;
    CGSize _size;
    struct {
        simd_float3 eye;
        simd_quatf worldToCamera;
        CGFloat focalLength;
        CGPoint centre;
    } _hudProjection;
    id<MTLDevice> _device;

    NSMutableArray<RefModelEntry *> *_models;          // handle - 1
    NSMutableDictionary<NSString *, NSNumber *> *_handles;
    NSMutableArray *_pending;                           // built, not yet uploaded

    SpaceSky *_sky, *_nextSky;
    WorldBackdrop *_backdrop, *_nextBackdrop;
    SCNNode *_sunLight, *_engineLight, *_dust, *_nextDust, *_world;
    Effects *_fx;
    Cockpit *_cockpit;
    SCNNode *_boltNodes[REF_MAX_BOLTS];
    simd_float3 _boltAxis[REF_MAX_BOLTS];      // flight direction, the streak's +Y
    simd_float3 _boltSpawn[REF_MAX_BOLTS];     // where the bolt left the gun; the streak grows from there

    NSMutableDictionary<NSNumber *, RefEntityNode *> *_entities;
    NSMutableArray<ProjectileTrail *> *_trails;

    SCNNode *_playerNode;
    ShipView *_playerView;
    RefModel _playerModel;
    uint16_t _playerKey;
    BOOL _playerShown;

    double _time;
    float _dt;
    SCNMaterial *_tracer;
    Cvar *_shadowSize, *_terrainGrid, *_terrainTrees, *_terrainMap, *_terrainFixed;
    Cvar *_post, *_bloom, *_vignette, *_spaceBloom;
    BOOL _postPending;      // the world was built on the load queue; the frame thread sets its technique
}

- (instancetype)initWithRenderer:(id<SCNSceneRenderer>)renderer size:(CGSize)size {
    if ((self = [super init])) {
        _renderer = renderer;
        _size = size;
        _device = renderer.device ?: MTLCreateSystemDefaultDevice();
        [RenderTextures useDevice:_device];
        _models = [NSMutableArray array];
        _handles = [NSMutableDictionary dictionary];
        _pending = [NSMutableArray array];
        _entities = [NSMutableDictionary dictionary];
        _trails = [NSMutableArray array];
        _dt = 1.0f / 60.0f;
        _shadowSize = [Cvar get:@"r_shadowSize" defaultValue:TARGET_OS_IOS ? @"512" : @"1024" flags:CVAR_ARCHIVE
                          help:@"Sun shadow map edge in pixels (restart required)"];
        _terrainGrid = [Cvar get:@"r_terrainGrid" defaultValue:TARGET_OS_IOS ? @"96" : @"128" flags:CVAR_ARCHIVE
                           help:@"Cells per edge of each procedural terrain ring, a multiple of 4 from 16 to 252 (applies on the next level)"];
        _terrainTrees = [Cvar get:@"r_terrainTrees" defaultValue:TARGET_OS_IOS ? @"64" : @"96" flags:CVAR_ARCHIVE
                            help:@"Tree slots per edge of the near procedural tree ring (5 m apart), up to 256; the three far rings have twice as many; 0 draws none (applies on the next level)"];
        _terrainMap = [Cvar get:@"r_terrainMap" defaultValue:TARGET_OS_IOS ? @"512" : @"1024" flags:CVAR_ARCHIVE
                          help:@"Texels per edge of each procedural ground map level, a power of two from 256 to 2048, 8 bytes a texel; the finest level is a metre per texel (applies on the next level)"];
        _terrainFixed = [Cvar get:@"r_terrainFixed" defaultValue:@"0" flags:0
                            help:@"Compare fixed ground textures and cutout tree cards (applies on the next terrain level)"];
        _post = [Cvar get:@"r_post" defaultValue:@"1" flags:CVAR_ARCHIVE
                     help:@"Post-processes the frame: in space, high dynamic range with bloom; on terrain, bloom from the bright sky and a colour filter (applies on the next level)"];
        _bloom = [Cvar get:@"r_bloom" defaultValue:@"0.3" flags:CVAR_ARCHIVE
                      help:@"Bloom intensity in terrain levels, the share of blurred sky light added back; 0 draws none (applies on the next level)"];
        _vignette = [Cvar get:@"r_vignette" defaultValue:@"0.3" flags:CVAR_ARCHIVE
                         help:@"Darkening of the frame's corners in terrain levels, 0 to 1 (applies on the next level)"];
        _spaceBloom = [Cvar get:@"r_spaceBloom" defaultValue:@"0.8" flags:CVAR_ARCHIVE
                           help:@"Bloom intensity in space, the share of blurred light above white added back; 0 draws none (applies on the next level)"];
    }
    return self;
}

- (CGSize)viewSize {
    id<SCNSceneRenderer> r = _renderer;
#if TARGET_OS_IOS
    if ([(id)r isKindOfClass:UIView.class]) return ((UIView *)r).bounds.size;
#else
    if ([(id)r isKindOfClass:NSView.class]) return ((NSView *)r).bounds.size;
#endif
    return _size;
}

// The 3D drawable in pixels: what the view's layer presents, or the view scaled.
- (CGSize)drawableSize {
    id<SCNSceneRenderer> r = _renderer;
    if ([(id)r isKindOfClass:SCNView.class]) {
        CALayer *layer = ((SCNView *)r).layer;
        if ([layer isKindOfClass:CAMetalLayer.class]) {
            CGSize drawable = ((CAMetalLayer *)layer).drawableSize;
            if (drawable.width > 0 && drawable.height > 0) return drawable;
        }
    }
    CGSize size = self.viewSize;
#if TARGET_OS_IOS
    CGFloat scale = [(id)r isKindOfClass:UIView.class] ? ((UIView *)r).contentScaleFactor : 1;
#else
    CGFloat scale = [(id)r isKindOfClass:NSView.class] ? ((NSView *)r).window.backingScaleFactor : 1;
#endif
    return CGSizeMake(size.width * MAX(scale, 1), size.height * MAX(scale, 1));
}

- (void)printStats {
    task_vm_info_data_t memory = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&memory, &count) == KERN_SUCCESS)
        NSLog(@"Render: app footprint %.1f MiB, resident %.1f MiB, Metal allocations %.1f MiB, %lu models, %lu entities",
              memory.phys_footprint / 1048576.0, memory.resident_size / 1048576.0,
              _device.currentAllocatedSize / 1048576.0, (unsigned long)_models.count, (unsigned long)_entities.count);
    [RenderTextures printStats];
    if (_backdrop.terrain) NSLog(@"%@", _backdrop.terrain.stats);
    BOOL post = [(id)_renderer conformsToProtocol:@protocol(SCNTechniqueSupport)] && ((id<SCNTechniqueSupport>)_renderer).technique;
    NSLog(@"Render pipeline: post-process %@, colour pixel format %lu",
          !post ? @"off" : _backdrop ? @"on (display-ready scene)" : @"on (half-float scene)", (unsigned long)_renderer.colorPixelFormat);
#if TARGET_OS_IOS
    if ([(id)_renderer isKindOfClass:SCNView.class]) {
        SCNView *view = (SCNView *)_renderer;
        NSLog(@"Render target: %@ pixels, %.2f pixels/point, mesh sky",
              NSStringFromCGSize(((CAMetalLayer *)view.layer).drawableSize), view.contentScaleFactor);
    }
#endif
}

- (simd_float3)sunDirection { return _backdrop ? BackdropSunDirection() : _sky.sunDirection; }

#pragma mark - World

- (SCNNode *)makeCamera:(BOOL)studio {
    SCNCamera *cam = [SCNCamera camera];
    cam.fieldOfView = studio ? 60 : 70;
    cam.zNear = 0.3;
    cam.zFar = studio ? 5000 : 40000;
    cam.wantsHDR = NO;
    cam.wantsExposureAdaptation = NO;
    cam.bloomIntensity = 0;
    SCNNode *n = [SCNNode node];
    n.camera = cam;
    return n;
}

// Effects, the bolt pool and the player's rig: shared by the game and the studio.
- (void)buildCommon:(BOOL)studio {
    _tracer = [SCNMaterial material];
    _tracer.lightingModelName = SCNLightingModelConstant;
    _tracer.diffuse.contents = [SKColor colorWithRed:1 green:0.8 blue:0.36 alpha:1];
    _tracer.emission.contents = [SKColor colorWithRed:1 green:0.65 blue:0.15 alpha:1];
    _cameraNode = [self makeCamera:studio];
    [_scene.rootNode addChildNode:_cameraNode];

    _playerNode = [SCNNode node];
    _cockpit = nil;
    _playerNode.name = @"Player";
    _playerNode.hidden = YES;
    [_scene.rootNode addChildNode:_playerNode];

    SCNLight *glow = [SCNLight light];
    glow.type = SCNLightTypeOmni;
    glow.color = [SKColor colorWithRed:0.35 green:0.6 blue:1.0 alpha:1];
    glow.attenuationStartDistance = 0;
    glow.attenuationEndDistance = 18;
    glow.intensity = 0;
    _engineLight = [SCNNode node];
    _engineLight.light = glow;
    _engineLight.position = SCNVector3Make(0, 0.5, 6.0);
    [_playerNode addChildNode:_engineLight];

    _fx = [[Effects alloc] initWithScene:_scene];
    for (int i = 0; i < REF_MAX_BOLTS; i++) {
        SCNNode *n = [_fx makeBoltNode];
        n.hidden = YES;
        [_scene.rootNode addChildNode:n];
        _boltNodes[i] = n;
    }
    _world = [SCNNode node];
    _world.name = @"World";
    [_scene.rootNode addChildNode:_world];
    _worldScene=[[WorldScene alloc] initWithParent:_scene.rootNode];
    [_pending addObject:_scene];
    [_pending addObjectsFromArray:[_fx warmupNodes]];
}

- (void)buildWorld {
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    _scene = [SCNScene scene];
    [self applySky:[[SpaceSky alloc] initWithDevice:_device seed:1337 hdr:self.spaceHDR] dust:nil];

    SCNLight *sun = [SCNLight light];
    sun.type = SCNLightTypeDirectional;
    sun.color = [SKColor colorWithRed:1.0 green:0.94 blue:0.86 alpha:1];
    sun.castsShadow = YES;
    NSInteger shadowSize = MAX(256, MIN(2048, _shadowSize.integer));
    sun.shadowMapSize = CGSizeMake(shadowSize, shadowSize);
    sun.shadowSampleCount = 8;
    sun.shadowRadius = 2;
    sun.orthographicScale = 40;
    sun.zNear = 1;
    sun.zFar = 600;
    sun.shadowColor = [SKColor colorWithWhite:0 alpha:0.85];
    _sunLight = [SCNNode node];
    _sunLight.light = sun;
    [_scene.rootNode addChildNode:_sunLight];

    [self buildCommon:NO];

    [SCNTransaction commit];
    [SCNTransaction flush];
    _postPending = YES;
}

- (SCNNode *)localWorld { return _world; }
- (Effects *)localEffects { return _fx; }

- (void)buildLocalWorld {
    _scene = [SCNScene scene];
    _cameraNode = [self makeCamera:NO];
    _cameraNode.camera.zFar = 125;
    [_scene.rootNode addChildNode:_cameraNode];
    _world = [SCNNode node];
    _world.name = @"Local World";
    [_scene.rootNode addChildNode:_world];
    _worldScene=[[WorldScene alloc] initWithParent:_world];
    _fx = [[Effects alloc] initWithScene:_scene];
}

- (void)buildStudio {
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    _scene = [SCNScene scene];
#if TARGET_OS_IOS
    _scene.background.contents = UIColor.blackColor;
#else
    _scene.background.contents = NSColor.blackColor;
#endif
    // Neutral key + fill so hulls and debris read on black.
    SCNNode *key = [SCNNode node];
    key.light = [SCNLight light];
    key.light.type = SCNLightTypeDirectional;
    key.light.intensity = 1500;
    key.eulerAngles = SCNVector3Make(-0.8, 0.6, 0);
    [_scene.rootNode addChildNode:key];
    SCNNode *fill = [SCNNode node];
    fill.light = [SCNLight light];
    fill.light.type = SCNLightTypeAmbient;
    fill.light.intensity = 250;
    [_scene.rootNode addChildNode:fill];
    [self buildCommon:YES];
    [SCNTransaction commit];
    [SCNTransaction flush];
    _postPending = YES;
}

- (void)applySky:(SpaceSky *)sky dust:(SCNNode *)dust {
    [_sky.node removeFromParentNode];
    _sky = sky;
    _scene.background.contents = nil;
    _scene.lightingEnvironment.contents = nil;
    [_scene.rootNode addChildNode:_sky.node];
    [_dust removeFromParentNode];
    _dust = dust ?: [sky makeDustNode];
    [_scene.rootNode addChildNode:_dust];
}

#pragma mark - Registration

- (void)beginRegistration:(uint32_t)skySeed {
    _nextBackdrop = nil;
    _nextSky = [[SpaceSky alloc] initWithDevice:_device seed:skySeed ?: 1337 hdr:self.spaceHDR];
    _nextDust = [_nextSky makeDustNode];
    @synchronized (_pending) { [_pending addObject:_nextSky.node]; [_pending addObject:_nextDust]; }
}

- (void)registerEnvironment:(LevelEnvironment)environment {
    if (!environment.model.length && !environment.terrain && !environment.terrainMap.length && !environment.bsp.length) return;
    _nextBackdrop = [[WorldBackdrop alloc] initWithDefinition:environment device:_device
                                                        cells:(NSUInteger)MAX(0, _terrainGrid.integer)
                                                    treeCells:(NSUInteger)MAX(0, _terrainTrees.integer)
                                                    mapTexels:(NSUInteger)MAX(0, _terrainMap.integer) hdr:_cameraNode.camera.wantsHDR
                                                 fixedTerrain:_terrainFixed.integer != 0];
    @synchronized (_pending) {
        [_pending addObject:_nextBackdrop.node];
    }
}

- (RefModel)registerModel:(NSString *)name {
    if (!name.length) return 0;
    @synchronized (_handles) {
        NSNumber *h = _handles[name];
        if (h) return h.unsignedIntValue;
    }
    RefModelEntry *m = [RefModelEntry new];
    m.name = name;
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    if ([name hasPrefix:@"ship:"]) {
        m.kind = RefKindShip;
        m.ship = ShipDefForModel(name);
        if (!m.ship) NSLog(@"Refresh: no ship definition for model \"%@\"", name);
        else m.prototype = [ShipView shipWithDefinition:m.ship smoke:YES].node;
    } else if ([name hasPrefix:@"proj:"]) {
        m.kind = RefKindProjectile;
        m.projectile = ProjectileDefForModel(name);
        if (!m.projectile) NSLog(@"Refresh: no projectile definition for model \"%@\"", name);
    } else if ([name hasPrefix:@"pickup:"]) {
        m.pickup = PickupDefForModel(name);
        if (!m.pickup) NSLog(@"Refresh: no pickup definition for model \"%@\"", name);
        else {
            m.kind = RefKindPickup;
            m.asset = @(m.pickup->asset);
            m.style = @(m.pickup->style);
            m.info = [ModelInfo capitalAsset:m.asset];
            m.prototype = [CapitalView prototypeForAsset:m.asset style:m.style];
        }
    } else if ([name hasPrefix:@"cap:"]) {
        NSArray *f = [name componentsSeparatedByString:@":"];
        if (f.count >= 3) {
            m.kind = RefKindCapital;
            m.asset = f[1];
            m.style = f[2];
            m.info = [ModelInfo capitalAsset:m.asset];
            m.prototype = [CapitalView prototypeForAsset:m.asset style:m.style];
        }
    }
    [SCNTransaction commit];
    if (m.kind == RefKindNone) NSLog(@"Refresh: unknown model \"%@\"", name);
    @synchronized (_handles) {
        NSNumber *h = _handles[name];
        if (h) return h.unsignedIntValue;   // registered meanwhile from another thread
        [_models addObject:m];
        RefModel handle = (RefModel)_models.count;
        _handles[name] = @(handle);
        if (m.prototype) @synchronized (_pending) { [_pending addObject:m.prototype]; }
        return handle;
    }
}

- (RefModelEntry *)entry:(RefModel)model {
    @synchronized (_handles) {
        return model > 0 && model <= _models.count ? _models[model - 1] : nil;
    }
}

- (NSUInteger)upload:(void (^)(float))progress {
    NSArray *objects;
    @synchronized (_pending) {
        objects = [_pending copy];
        [_pending removeAllObjects];
    }
    [SCNTransaction flush];
    id<SCNSceneRenderer> r = _renderer;
    NSUInteger n = objects.count;
    for (NSUInteger i = 0; i < n; i++) {
        [r prepareObject:objects[i] shouldAbortBlock:nil];
        if (progress) progress((float)(i + 1) / (float)n);
    }
    return n;
}

#pragma mark - Level

- (void)endRegistration {
    [_trails removeAllObjects];
    if (_nextSky) [self applySky:_nextSky dust:_nextDust];
    _nextSky = nil;
    _nextDust = nil;
    [_world removeFromParentNode];
    _world = [SCNNode node];
    _world.name = @"World";
    [_scene.rootNode addChildNode:_world];
    _worldScene.renderer = _nextBackdrop;
    _backdrop = _nextBackdrop;
    _nextBackdrop = nil;
    _scene.fogStartDistance = _backdrop ? _backdrop.definition.fogStart : 0;
    _scene.fogEndDistance = _backdrop ? _backdrop.definition.fogEnd : 0;
    if (_backdrop) {
        LevelEnvironment environment = _backdrop.definition;
        _scene.fogColor = [SKColor colorWithRed:environment.fogColor.x green:environment.fogColor.y blue:environment.fogColor.z alpha:1];
        [_sky.node removeFromParentNode];
        // The procedural sky dome draws the background itself; the panorama, when the
        // level has one, still lights the aircraft.
        _scene.background.contents = _backdrop.terrain ? nil : _backdrop.sky;
        _scene.lightingEnvironment.contents = _backdrop.sky;
        _scene.lightingEnvironment.intensity = 0.8;
        [_dust removeFromParentNode];
        _dust = nil;
        if (_backdrop.terrain) {
            _backdrop.terrain.sunDirection = self.sunDirection;
        }
    }
    _postPending = NO;
    [self applyPost];
    _playerShown = NO;
}

// Whether a space sky made now should write scene-linear light: the post-process
// technique has to be there to bring it back into the display range.
- (BOOL)spaceHDR {
    return _post.integer && [(id)_renderer conformsToProtocol:@protocol(SCNTechniqueSupport)];
}

// How the frame reaches the screen. Space is drawn in scene-linear light, and the
// technique blooms what is brighter than white and maps the frame to the display;
// a landscape is drawn display-ready, and the technique blooms and grades it. A level
// around a model with a panorama sky is drawn straight to the screen.
- (void)applyPost {
    if (![(id)_renderer conformsToProtocol:@protocol(SCNTechniqueSupport)]) return;
    id<SCNTechniqueSupport> target = (id<SCNTechniqueSupport>)_renderer;
    BOOL space = !_backdrop && (_sky ? _sky.hdr : self.spaceHDR);
    BOOL terrain = _backdrop.terrain && _post.integer;
    PostSettings settings = {0};
    _fx.fireRadiance = space ? 1.7f : 1;
    if (space) settings = (PostSettings){ .hdr = YES, .bloom = MAX(0, _spaceBloom.value), .bloomKnee = 1.0f };
    if (terrain) settings = (PostSettings){ .bloom = MAX(0, _bloom.value), .bloomKnee = 0.8f,
                                             .vignette = MIN(1, MAX(0, _vignette.value)), .grade = 1 };
    SCNTechnique *technique = nil;
    if (space || terrain) {
        NSURL *shaders = [[NSBundle.mainBundle URLForResource:@"Post" withExtension:@"metal" subdirectory:@"Shaders"] URLByDeletingLastPathComponent];
        technique = [PostProcess techniqueWithDevice:_device shaderDirectory:shaders settings:settings];
    }
    if (technique || target.technique) target.technique = technique;
}

- (void)clearWorld {
    [_trails removeAllObjects];
    [_entities removeAllObjects];
    _worldScene.renderer = nil;
    [_world removeFromParentNode];
    _world = nil;
    if (_backdrop) {
        _backdrop = nil;
        _scene.fogStartDistance = 0;
        _scene.fogEndDistance = 0;
        [self applySky:_sky dust:nil];
        [self applyPost];
    }
    for (int i = 0; i < REF_MAX_BOLTS; i++) _boltNodes[i].hidden = YES;
    _playerNode.hidden = YES;
    _cockpit.node.hidden = YES;
    _playerKey = 0;
    [self ensurePlayerShip:0];
}

#pragma mark - Entities

- (RefEntityNode *)makeEntity:(const RefEntity *)e {
    RefEntityNode *v = [RefEntityNode new];
    v.model = e->model;
    v.kind = e->kind;
    RefModelEntry *m = [self entry:e->model];
    if (e->kind == EntityPickup && m.kind == RefKindPickup) {
        // The mesh turning inside a camera-facing glow, both from the pickup definition.
        const PickupDef *p = m.pickup;
        SCNNode *n = [SCNNode node];
        v.capital = [[CapitalView alloc] initWithAsset:m.asset style:m.style];
        v.spinner = v.capital.node;
        v.spin = p->spin * (float)M_PI / 180;
        [n addChildNode:v.spinner];
        SCNPlane *glow = [SCNPlane planeWithWidth:p->size height:p->size];
        glow.firstMaterial = [Effects additiveTextureMaterial:@(p->glow) tint:p->tint];
        SCNNode *g = [SCNNode nodeWithGeometry:glow];
        g.constraints = @[[SCNBillboardConstraint billboardConstraint]];
        g.castsShadow = NO;
        [n addChildNode:g];
        v.halo = g;
        v.phase = (float)(e->key % 7) / 7.0f;
        v.node = n;
    } else if (e->kind == EntityProjectile) {
        // A camera-facing glow sized and tinted by the projectile definition.
        const ProjectileDef *p = m.projectile;
        SCNNode *n = [SCNNode node];
        float size = p ? p->size : 5;
        SCNPlane *glow = [SCNPlane planeWithWidth:size height:size];
        glow.firstMaterial = [Effects additiveTextureMaterial:p ? @(p->glow) : @"flare_01" tint:p ? p->tint : simd_make_float3(2, 2, 2)];
        SCNNode *g = [SCNNode nodeWithGeometry:glow];
        g.constraints = @[[SCNBillboardConstraint billboardConstraint]];
        g.castsShadow = NO;
        [n addChildNode:g];
        v.node = n;
        v.trail = [[ProjectileTrail alloc] initWithParent:_world size:size];
        [_trails addObject:v.trail];
    } else if (e->kind == EntityFighter) {
        v.ship = [ShipView shipWithDefinition:m.ship smoke:YES];
        v.node = v.ship.node ?: [SCNNode node];
    } else {
        if (m.kind == RefKindCapital) v.capital = [[CapitalView alloc] initWithAsset:m.asset style:m.style];
        v.node = v.capital.node ?: [SCNNode node];
    }
    [_world addChildNode:v.node];
    return v;
}

- (void)beginFrame:(double)time {
    _dt = _time > 0 ? (float)fmin(fmax(time - _time, 0.0005), 1.0 / 20.0) : 1.0f / 60.0f;
    _time = time;
    [CapitalView updateSharedMaterials:time];
    for (RefEntityNode *v in _entities.allValues) v.seen = NO;
}

- (void)addEntity:(const RefEntity *)e {
    RefEntityNode *v = _entities[@(e->key)];
    if (v && (v.model != e->model || v.kind != e->kind)) {
        [v.node removeFromParentNode];
        v = nil;
    }
    if (!v) _entities[@(e->key)] = v = [self makeEntity:e];
    v.seen = YES;
    v.node.simdPosition = e->origin;
    [v.trail addOrigin:e->origin time:_time];
    if (e->kind != EntityProjectile) v.node.simdOrientation = e->orientation;
    if (v.spinner) {
        // Turning, and pulsing about once a second: the halo brightens and
        // grows, the mesh swells a little.
        v.spinner.simdOrientation = simd_quaternion((float)fmod(_time * v.spin, 2 * M_PI), simd_make_float3(0, 1, 0));
        float pulse = 0.5f + 0.5f * sinf((float)(2 * M_PI * fmod(_time * 1.1 + v.phase, 1.0)));
        float swell = 1 + 0.08f * pulse;
        v.spinner.simdScale = simd_make_float3(swell, swell, swell);
        v.halo.opacity = 0.5 + 0.5 * pulse;
        float grow = 0.85f + 0.3f * pulse;
        v.halo.simdScale = simd_make_float3(grow, grow, grow);
    } else if (v.ship) {
        [v.ship updateThrottle:e->throttle boost:e->boost hull:e->hull alive:YES dt:_dt];
    } else if (v.capital) {
        float k = e->scale > 0 ? e->scale : 1;
        v.node.simdScale = simd_make_float3(k, k, k);
        v.capital.deadParts = e->hiddenParts;
    }
}

- (void)endFrame {
    for (NSNumber *k in _entities.allKeys) {
        RefEntityNode *v = _entities[k];
        if (v.seen) continue;
        [v.node removeFromParentNode];
        [_entities removeObjectForKey:k];
    }
    for (ProjectileTrail *trail in [_trails copy])
        if (![trail drawAtTime:_time camera:_cameraNode.simdWorldPosition]) [_trails removeObject:trail];
}

// The player state names our ship's model; (re)build the view of it when
// that changes. The level's registration already uploaded its geometry.
- (void)ensurePlayerShip:(RefModel)model {
    if (model == _playerModel && (_playerView || !model)) return;
    _playerModel = model;
    [_playerView.node removeFromParentNode];
    _playerView = nil;
    const ShipDef *def = [self entry:model].ship;
    if (!def) return;
    _playerView = [ShipView shipWithDefinition:def smoke:YES];
    [_playerNode addChildNode:_playerView.node];
    _cockpit.node.simdPosition = def->cockpitEye;
    [_cockpit setSelfGeometry:[ShipView geometryForDefinition:def]];
    _playerShown = NO;   // a new hull: reset the alive/hidden bookkeeping
}

- (void)setPlayer:(const RefEntity *)p alive:(BOOL)alive interior:(BOOL)interior {
    if (!p) {
        _playerNode.hidden = YES;
        _cockpit.node.hidden = YES;
        return;
    }
    _playerKey = p->key;
    [self ensurePlayerShip:p->model];
    if (alive != !_playerNode.hidden || !_playerShown) {
        [_playerView setAlive:alive];
        _playerNode.hidden = !alive;
    }
    _playerShown = YES;
    _playerNode.simdPosition = p->origin;
    _playerNode.simdOrientation = p->orientation;
    if (alive) [_playerView updateThrottle:p->throttle boost:p->boost hull:p->hull alive:YES dt:_dt];
    BOOL aircraft = _playerView.definition && _playerView.definition->params.gravity > 0;
    if (interior && !aircraft && !_cockpit) {
        _cockpit = [[Cockpit alloc] initWithDevice:_device];
        const ShipDef *def = _playerView.definition;
        _cockpit.node.simdPosition = def ? def->cockpitEye : RefCockpitEye;
        if (def) [_cockpit setSelfGeometry:[ShipView geometryForDefinition:def]];
        [_playerNode addChildNode:_cockpit.node];
    }
    _engineLight.light.intensity = alive && _playerView && !aircraft ? 60 + 900 * _playerView.exhaust.level : 0;
    _playerView.model.hidden = interior && !aircraft;
    _cockpit.node.hidden = !interior || aircraft;
}

- (void)setCamera:(RefCamera)c {
    if (_postPending) {
        _postPending = NO;
        [self applyPost];
    }
    _cameraNode.simdPosition = c.origin;
    _cameraNode.simdOrientation = c.orientation;
    SCNCamera *cam = _cameraNode.camera;
    if (c.fov > 0) cam.fieldOfView = c.fov;
    if (c.zNear > 0) cam.zNear = c.zNear;
    CGSize size = self.viewSize;
    _hudProjection.eye = c.origin;
    _hudProjection.worldToCamera = simd_inverse(c.orientation);
    _hudProjection.centre = RectCenter(RectWithSize(size));
    _hudProjection.focalLength = 0.5 * size.height / tan(cam.fieldOfView * M_PI / 360.0);
    if (_sunLight) {
        _sunLight.light.intensity = 2600 * (_backdrop ? _backdrop.definition.sunStrength : 1);
        _sunLight.simdPosition = c.focus + self.sunDirection * 250.0f;
        [_sunLight simdLookAt:c.focus];
    }
    _sky.node.simdPosition = c.origin;
    if (_dust) [_sky updateDust:_dust cameraPosition:c.origin velocity:c.velocity];
    [_worldScene updateForCamera:_cameraNode viewport:self.drawableSize time:_time];
}

- (SCNNode *)nodeFor:(uint16_t)key {
    if (!key) return nil;
    if (key == _playerKey) return _playerNode;
    return _entities[@(key)].node;
}

#pragma mark - Effects

- (void)showBolt:(int)slot at:(simd_float3)position velocity:(simd_float3)velocity friendly:(BOOL)friendly ion:(BOOL)ion {
    if (slot < 0 || slot >= REF_MAX_BOLTS) return;
    SCNNode *n = _boltNodes[slot];
    [_fx styleBolt:n player:friendly ion:ion];
    [n childNodeWithName:@"glow" recursively:NO].hidden = _backdrop != nil;
    n.simdScale = _backdrop ? simd_make_float3(0.4f, 0.22f, 0.4f) : simd_make_float3(1, 1, 1);
    if (_backdrop) [_fx styleBoltAsTracer:n material:_tracer];
    _boltAxis[slot] = simd_normalize(velocity);
    _boltSpawn[slot] = position;
    [self placeBolt:slot at:position];
    n.hidden = NO;
}

// The streak's +Y is the flight direction; it turns about that axis so its
// face (+Z) points at the camera: a billboard with one axis pinned. The
// streak trails the bolt's head and is no longer than the way it has come,
// so a shot leaves the gun as a growing streak rather than a bar through the ship.
- (void)placeBolt:(int)slot at:(simd_float3)position {
    SCNNode *n = _boltNodes[slot];
    simd_float3 axis = _boltAxis[slot];
    simd_float3 toCamera = _cameraNode.simdWorldPosition - position;
    simd_float3 x = simd_cross(axis, toCamera);
    if (simd_length_squared(x) < 1e-6f) x = simd_cross(axis, simd_make_float3(0, 1, 0));
    if (simd_length_squared(x) < 1e-6f) x = simd_cross(axis, simd_make_float3(1, 0, 0));
    x = simd_normalize(x);
    n.simdOrientation = simd_quaternion(simd_matrix(x, axis, simd_cross(x, axis)));
    n.simdPosition = position;
    [_fx setBolt:n length:simd_distance(position, _boltSpawn[slot])];
}

- (void)moveBolt:(int)slot to:(simd_float3)position {
    if (slot >= 0 && slot < REF_MAX_BOLTS) [self placeBolt:slot at:position];
}

- (void)hideBolt:(int)slot {
    if (slot >= 0 && slot < REF_MAX_BOLTS) _boltNodes[slot].hidden = YES;
}

- (void)muzzleFlashOn:(uint16_t)key local:(simd_float3)local friendly:(BOOL)friendly {
    SCNNode *n = [self nodeFor:key];
    if (n) [_fx muzzleFlashOn:n local:local player:friendly];
}

- (void)impactAt:(simd_float3)position friendly:(BOOL)friendly shielded:(BOOL)shielded {
    [_fx impactAt:position player:friendly shielded:shielded];
}

- (SCNMaterial *)hullMaterialForModel:(RefModel)model {
    RefModelEntry *m = [self entry:model];
    if (m.kind == RefKindShip) return [ShipView geometryForDefinition:m.ship].firstMaterial;
    if (m.kind == RefKindCapital)
        return [m.prototype childNodeWithName:@"Body" recursively:NO].geometry.firstMaterial ?: m.prototype.childNodes.firstObject.geometry.firstMaterial;
    return nil;
}

- (void)explosionAt:(simd_float3)position velocity:(simd_float3)velocity model:(RefModel)model scale:(float)scale {
    [_fx explosionAt:position velocity:velocity hullMaterial:[self hullMaterialForModel:model] scale:scale > 0 ? scale : 1];
}

- (void)jumpFlashAt:(simd_float3)position scale:(float)scale {
    SCNNode *s = [_fx streakWithColor:[SKColor colorWithRed:0.6 green:0.8 blue:1 alpha:1] width:400 * fmaxf(scale, 0.3f) height:6];
    s.simdPosition = position;
    [_scene.rootNode addChildNode:s];
    [s runAction:[SCNAction sequence:@[[SCNAction fadeOutWithDuration:0.8], [SCNAction removeFromParentNode]]]];
}

- (void)flashShieldOn:(uint16_t)key from:(simd_float3)direction {
    if (key && key == _playerKey) [_playerView flashShieldFrom:direction];
    else [_entities[@(key)].ship flashShieldFrom:direction];
}

#pragma mark - Queries

- (float)radiusOfModel:(RefModel)model {
    RefModelEntry *m = [self entry:model];
    if (m.ship) return m.ship->radius;
    if (m.info) return m.info.radius;
    return 2;
}

- (const GameModelInfo *)infoForModel:(RefModel)model { return [self entry:model].info.info; }

- (id)previewForModel:(RefModel)model {
    RefModelEntry *m = [self entry:model];
    if (!m.preview) {
        if (m.kind == RefKindShip) {
            SCNNode *holder = [SCNNode node];
            SCNNode *mesh = [SCNNode nodeWithGeometry:[ShipView geometryForDefinition:m.ship]];
            mesh.eulerAngles = SCNVector3Make(0, M_PI, 0);   // OBJ +Z nose -> ship -Z nose, as ShipView
            [holder addChildNode:mesh];
            m.preview = holder;
        } else if (m.kind == RefKindCapital || m.kind == RefKindPickup) {
            m.preview = m.prototype;
        }
    }
    return m.preview;
}

- (BOOL)projectPoint:(simd_float3)world to:(CGPoint *)out {
    // The HUD and its ship pose belong to this update. Asking the live renderer
    // to project a marker can wait for a different frame on the render queue.
    simd_float3 local = simd_act(_hudProjection.worldToCamera, world - _hudProjection.eye);
    if (local.z >= -0.1f) return NO;
    *out = PointAdd(_hudProjection.centre, PointScale(CGPointMake(local.x, local.y),
                                                       _hudProjection.focalLength / -local.z));
    return YES;
}

#pragma mark - Cockpit

- (void)updateCockpit:(CockpitFrame)frame contacts:(const CockpitContact *)contacts count:(NSUInteger)count {
    [_cockpit updateFrame:frame contacts:contacts count:count];
}

- (void)renderDisplaysWithQueue:(id<MTLCommandQueue>)queue time:(NSTimeInterval)time {
    [self bakeTerrainWithQueue:queue];
    [_cockpit renderDisplaysWithQueue:queue time:time];
}

- (void)bakeTerrainWithQueue:(id<MTLCommandQueue>)queue {
    [_worldScene bakeWithQueue:queue];
}

@end
