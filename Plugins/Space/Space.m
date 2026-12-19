#import "Space.h"
#import "Render/SpaceRender.h"

void SpaceRegister(EngineRegistry *registry) {
    FlightRegisterSpaceRenderers(SpaceSky.class, CapitalView.class);
    [registry addPackage:@"space"];
}
