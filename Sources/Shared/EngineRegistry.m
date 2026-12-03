#import "Shared.h"

@implementation EngineRegistry {
    NSMutableArray<NSString *> *_packages;
    NSMutableDictionary<NSString *, NSValue *> *_games;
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
        _games = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSArray<NSString *> *)packages { return [_packages copy]; }

- (void)addPackage:(NSString *)name {
    if (![_packages containsObject:name]) [_packages addObject:name];
}

- (void)addGame:(NSString *)name api:(GetGameAPIFunc)api {
    _games[name] = [NSValue valueWithPointer:(const void *)api];
}

- (GetGameAPIFunc)gameAPI:(NSString *)name {
    return (GetGameAPIFunc)_games[name].pointerValue;
}

@end
