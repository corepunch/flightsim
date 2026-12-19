#import "Space.h"
#import "Render/SpaceRender.h"

@interface FlightSpaceProvider : NSObject <FlightSpaceV1>
@end

@implementation FlightSpaceProvider
- (id<FlightSkyRenderer>)makeSkyWithDevice:(id<MTLDevice>)device seed:(uint32_t)seed hdr:(BOOL)hdr {
    return [[SpaceSky alloc] initWithDevice:device seed:seed hdr:hdr];
}

- (id<FlightCapitalRenderer>)makeCapitalForAsset:(NSString *)asset style:(NSString *)style {
    return [[CapitalView alloc] initWithAsset:asset style:style];
}

- (SCNNode *)prototypeForAsset:(NSString *)asset style:(NSString *)style {
    return [CapitalView prototypeForAsset:asset style:style];
}

- (void)updateSharedMaterials:(double)time { [CapitalView updateSharedMaterials:time]; }
@end

void SpaceRegister(EngineRegistry *registry) {
    if ([registry registerProvider:[FlightSpaceProvider new] identifier:@"corepunch.space"
                           interface:@protocol(FlightSpaceV1) version:PluginInterfaceV1])
        [registry addPackage:@"space"];
    else NSLog(@"Could not register the corepunch.space renderer");
}
