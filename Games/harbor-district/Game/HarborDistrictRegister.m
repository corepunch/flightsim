#import "Shared.h"

void HarborDistrictRegister(EngineRegistry *registry) {
    [registry addLocalGame:@"HarborDistrict" modeClass:NSClassFromString(@"HarborMode")];
}
