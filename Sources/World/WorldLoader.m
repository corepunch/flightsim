#import "World.h"

@implementation WorldLoaderRegistry {
    NSMutableDictionary<NSString *, NSMutableDictionary<NSNumber *, id<WorldLoaderV1>> *> *_loaders;
}

+ (WorldLoaderRegistry *)shared {
    static WorldLoaderRegistry *registry;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ registry = [WorldLoaderRegistry new]; });
    return registry;
}

- (instancetype)init {
    if ((self = [super init])) _loaders = [NSMutableDictionary dictionary];
    return self;
}

- (BOOL)registerLoader:(id<WorldLoaderV1>)loader identifier:(NSString *)identifier version:(NSUInteger)version {
    if (!loader || !identifier.length || !version) return NO;
    NSMutableDictionary *versions = _loaders[identifier];
    if (versions[@(version)]) return NO;
    if (!versions) _loaders[identifier] = versions = [NSMutableDictionary dictionary];
    versions[@(version)] = loader;
    return YES;
}

- (id<WorldLoaderV1>)loaderWithIdentifier:(NSString *)identifier version:(NSUInteger)version error:(NSError **)error {
    NSDictionary *versions = identifier.length ? _loaders[identifier] : nil;
    id<WorldLoaderV1> loader = versions[@(version)];
    if (!loader && error) {
        NSString *message;
        if (!identifier.length) message = @"No world loader is configured";
        else if (!versions) message = [NSString stringWithFormat:@"World loader '%@' is not registered", identifier];
        else message = [NSString stringWithFormat:@"World loader '%@' does not provide interface version %lu",
                                                   identifier, (unsigned long)version];
        *error = [NSError errorWithDomain:@"FlightSim.WorldLoader" code:1
                               userInfo:@{NSLocalizedDescriptionKey:message}];
    }
    return loader;
}
@end
