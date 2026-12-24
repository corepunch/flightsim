#import "Shared.h"

static NSString *PluginInterfaceKey(Protocol *interface, NSUInteger version) {
    return [NSString stringWithFormat:@"%@/%lu", NSStringFromProtocol(interface), (unsigned long)version];
}

@implementation EngineRegistry {
    NSMutableArray<NSString *> *_packages;
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, id> *> *_providers;
    NSMutableDictionary<NSString *, NSValue *> *_games;
    NSMutableDictionary<NSString *, Class> *_localGames;
}

+ (EngineRegistry *)shared {
    static EngineRegistry *registry;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ registry = [EngineRegistry new]; });
    return registry;
}

- (instancetype)init {
    if ((self = [super init])) {
        _packages = [NSMutableArray array];
        _providers = [NSMutableDictionary dictionary];
        _games = [NSMutableDictionary dictionary];
        _localGames = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSArray<NSString *> *)packages { return [_packages copy]; }

- (void)addPackage:(NSString *)name {
    if (![_packages containsObject:name]) [_packages addObject:name];
}

- (BOOL)registerProvider:(id)provider identifier:(NSString *)identifier
              interface:(Protocol *)interface version:(NSUInteger)version {
    if (!identifier.length || !interface || !version || ![provider conformsToProtocol:interface]) return NO;
    NSString *key = PluginInterfaceKey(interface, version);
    NSMutableDictionary *interfaces = _providers[identifier];
    if (interfaces[key]) return NO;
    if (!interfaces) _providers[identifier] = interfaces = [NSMutableDictionary dictionary];
    interfaces[key] = provider;
    return YES;
}

- (id)providerWithIdentifier:(NSString *)identifier interface:(Protocol *)interface
                     version:(NSUInteger)version error:(NSError **)error {
    NSDictionary *interfaces = identifier.length ? _providers[identifier] : nil;
    id provider = interface && version ? interfaces[PluginInterfaceKey(interface, version)] : nil;
    if (!provider && error) {
        NSString *message;
        if (!identifier.length) message = @"No plugin provider is configured";
        else if (!interfaces) message = [NSString stringWithFormat:@"Plugin '%@' is not registered", identifier];
        else message = [NSString stringWithFormat:@"Plugin '%@' does not provide %@ version %lu",
                        identifier, NSStringFromProtocol(interface), (unsigned long)version];
        *error = [NSError errorWithDomain:@"FlightSim.Plugin" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    }
    return provider;
}

- (void)addGame:(NSString *)name api:(GetGameAPIFunc)api {
    _games[name] = [NSValue valueWithPointer:(const void *)api];
}

- (GetGameAPIFunc)gameAPI:(NSString *)name {
    return (GetGameAPIFunc)_games[name].pointerValue;
}

- (void)addLocalGame:(NSString *)name modeClass:(Class)modeClass { if (modeClass) _localGames[name] = modeClass; }
- (Class)localGameMode:(NSString *)name { return _localGames[name]; }

@end
