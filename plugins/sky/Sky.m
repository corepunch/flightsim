#import "Sky.h"
#import "render/SkyRender.h"

@interface NeutralSkyProvider : NSObject <OrbitalSkyV1>
@end
@implementation NeutralSkyProvider
- (id<FlightSkyRenderer>)makeSkyWithDevice:(id<MTLDevice>)device seed:(uint32_t)seed hdr:(BOOL)hdr {
    return [[SpaceSky alloc] initWithDevice:device seed:seed hdr:hdr];
}
@end

void SkyRegister(EngineRegistry *registry) {
    if ([registry registerProvider:[NeutralSkyProvider new] identifier:@"corepunch.sky"
                           interface:@protocol(OrbitalSkyV1) version:PluginInterfaceV1])
        [registry addPackage:@"sky"];
    else NSLog(@"Could not register the corepunch.sky renderer");
}
