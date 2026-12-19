#import "Terrain.h"
#import "Render/TerrainRender.h"

@interface SurveyedTerrain : NSObject <FlightTerrainRenderer>
@property (nonatomic, readonly) SCNNode *node;
- (instancetype)initWithNode:(SCNNode *)node;
@end

@implementation SurveyedTerrain
- (instancetype)initWithNode:(SCNNode *)node {
    if (!node) return nil;
    if ((self = [super init])) _node = node;
    return self;
}
@end

@interface FlightTerrainProvider : NSObject <FlightTerrainV1>
@end

@implementation FlightTerrainProvider
- (id<FlightTerrainRenderer>)makeTerrain:(LevelEnvironment)definition device:(id<MTLDevice>)device
                              settings:(FlightTerrainSettings)settings sun:(simd_float3)sun {
    if (definition.terrain) {
        NSURL *shaders = [[NSBundle.mainBundle URLForResource:@"Terrain" withExtension:@"metal"
                                                 subdirectory:@"Plugins/Terrain/Shaders"] URLByDeletingLastPathComponent];
        id<MTLLibrary> library = [ProceduralTerrain libraryWithDevice:device shaderDirectory:shaders];
        ProceduralTerrain *terrain = [[ProceduralTerrain alloc] initWithLibrary:library
              cells:settings.cells treeCells:settings.treeCells mapTexels:settings.mapTexels
                hdr:settings.hdr fixedTerrain:settings.fixedTerrain];
        terrain.environment = definition;
        terrain.sunDirection = sun;
        if (definition.terrainImage.length) {
            NSURL *image = FSURL(@"Data/Terrain", definition.terrainImage, @"jpg");
            if (!image) NSLog(@"Could not load terrain image %@", definition.terrainImage);
            [terrain setSatelliteImage:image width:definition.terrainImageSize];
        }
        return terrain;
    }
    NSString *directory = definition.terrainMap.stringByDeletingLastPathComponent;
    NSURL *map = FSURL(directory.length ? directory : @"Terrain", definition.terrainMap.lastPathComponent, @"json");
    if (!map) {
        NSLog(@"Could not load terrain map %@", definition.terrainMap);
        return nil;
    }
    NSURL *buildingTextures = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Terrain/Buildings" isDirectory:YES];
    float fogEnd = definition.fogEnd > definition.fogStart ? definition.fogEnd : 0;
    return [[SurveyedTerrain alloc] initWithNode:TerrainMapNode(map, buildingTextures, settings.treeCells > 0, fogEnd, sun, device)];
}

@end

void TerrainRegister(EngineRegistry *registry) {
    if ([registry registerProvider:[FlightTerrainProvider new] identifier:@"corepunch.terrain"
                           interface:@protocol(FlightTerrainV1) version:PluginInterfaceV1])
        [registry addPackage:@"terrain"];
    else NSLog(@"Could not register the corepunch.terrain renderer");
}
