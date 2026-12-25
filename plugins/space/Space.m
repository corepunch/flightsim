#import "Space.h"
#import "render/SpaceRender.h"

@interface FlightSpaceProvider : NSObject <FlightSpaceV1>
- (instancetype)initWithSky:(id<OrbitalSkyV1>)sky;
@end

@implementation FlightSpaceProvider { id<OrbitalSkyV1> _sky; }
- (instancetype)initWithSky:(id<OrbitalSkyV1>)sky {
    if (!sky) return nil;if ((self=[super init])) _sky=sky;return self;
}
- (id<FlightSkyRenderer>)makeSkyWithDevice:(id<MTLDevice>)device seed:(uint32_t)seed hdr:(BOOL)hdr {
    return [_sky makeSkyWithDevice:device seed:seed hdr:hdr];
}

- (id<FlightCapitalRenderer>)makeCapitalForAsset:(NSString *)asset style:(NSString *)style {
    return [[CapitalView alloc] initWithAsset:asset style:style];
}

- (SCNNode *)prototypeForAsset:(NSString *)asset style:(NSString *)style {
    return [CapitalView prototypeForAsset:asset style:style];
}

- (void)updateSharedMaterials:(double)time { UpdateHullMaterials(time); }
@end

void SpaceRegister(EngineRegistry *registry) {
    id<OrbitalSkyV1> sky=[registry providerWithIdentifier:@"corepunch.sky"
        interface:@protocol(OrbitalSkyV1) version:PluginInterfaceV1 error:NULL];
    FlightSpaceProvider *provider=[[FlightSpaceProvider alloc] initWithSky:sky];
    if (provider && [registry registerProvider:provider identifier:@"corepunch.space"
                           interface:@protocol(FlightSpaceV1) version:PluginInterfaceV1])
        [registry addPackage:@"space"];
    else NSLog(@"Could not register the corepunch.space renderer");
}
