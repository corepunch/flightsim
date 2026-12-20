#import "Shared.h"

void SignalBreachRegister(EngineRegistry *registry) {
    [registry addLocalGame:@"SignalBreach" modeClass:NSClassFromString(@"BreachTacticsMode")];
}
