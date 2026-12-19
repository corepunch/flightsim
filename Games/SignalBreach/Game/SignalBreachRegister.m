#import "Shared.h"
#import "BreachStudyPath.h"

void SignalBreachRegister(EngineRegistry *registry) {
    BOOL study = NO;
#if TARGET_OS_OSX
    study = BreachMacStudyRoot() != nil;
#elif TARGET_OS_IOS && TARGET_OS_SIMULATOR
    study = [NSProcessInfo.processInfo.environment[@"SIGNAL_BREACH_ANDROMEDA_WIP"] isEqualToString:@"1"];
#elif TARGET_OS_IOS && defined(COLD_RETURN_DEVICE_DEVELOPMENT)
    study = YES;
#endif
    BOOL tactics = study && ![NSProcessInfo.processInfo.arguments containsObject:@"--breach-realtime"];
    [registry addLocalGame:@"SignalBreach" modeClass:NSClassFromString(tactics ? @"BreachTacticsMode" : @"BreachMode")];
}
