#import "Shared.h"

void DriftlineRegister(EngineRegistry *registry) {
    [registry addLocalGame:@"Driftline" modeClass:NSClassFromString(@"DMode")];
}
