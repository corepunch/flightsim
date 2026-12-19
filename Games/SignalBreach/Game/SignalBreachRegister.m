#import "Shared.h"

void SignalBreachRegister(EngineRegistry *registry) {
    BOOL realTime = [NSProcessInfo.processInfo.arguments containsObject:@"--breach-realtime"];
    NSString *mode = realTime ? @"BreachMode" : @"BreachTacticsMode";
    [registry addLocalGame:@"SignalBreach" modeClass:NSClassFromString(mode)];
}
