#import "Shared.h"

static NSString *game;

// Keep the directory spelling used by the source tree. Registrations and
// saves use the stable ID that tools/packages.py derives from the folder.
static NSDictionary<NSString *, NSString *> *GameDirectories(void) {
    static NSDictionary *directories;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *root = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"games" isDirectory:YES];
        NSMutableDictionary *found = [NSMutableDictionary dictionary];
        NSFileManager *files = NSFileManager.defaultManager;
        for (NSURL *url in [files contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil
                                                  options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]) {
            BOOL directory = NO;
            if (![files fileExistsAtPath:url.path isDirectory:&directory] || !directory) continue;
            NSString *folder = url.lastPathComponent;
            NSMutableString *identifier = [NSMutableString string];
            for (NSString *word in [folder componentsSeparatedByString:@"-"])
                [identifier appendString:word.capitalizedString];
            found[identifier] = [@"games" stringByAppendingPathComponent:folder];
        }
        directories = found.copy;
    });
    return directories;
}

NSArray<NSString *> *FSGames(void) {
    return [GameDirectories().allKeys sortedArrayUsingSelector:@selector(compare:)];
}

NSString *FSGameDirectory(NSString *identifier) {
    return GameDirectories()[identifier];
}

NSArray<NSURL *> *FSGameResourceDirectories(NSString *folder, NSString *subdirectory) {
    NSString *path = [NSString pathWithComponents:@[@"games", folder, subdirectory]];
    NSURL *bundle = NSBundle.mainBundle.resourceURL;
    NSURL *checkout = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath isDirectory:YES];
    NSURL *source = [checkout URLByAppendingPathComponent:path isDirectory:YES];
    if (!bundle || [bundle isEqual:checkout]) return @[source];
    return @[[bundle URLByAppendingPathComponent:path isDirectory:YES], source];
}

NSString *FSGameIdentifier(NSString *name) {
    if (FSGameDirectory(name)) return name;
    for (NSString *identifier in FSGames()) {
        if ([FSGameDirectory(identifier).lastPathComponent isEqualToString:name]) return identifier;
    }
    return nil;
}

void FSSetGame(NSString *name) {
    @synchronized (NSBundle.mainBundle) { game = name.length ? [name copy] : nil; }
}

NSString *FSGame(void) {
    @synchronized (NSBundle.mainBundle) {
        if (!game) {
            NSString *preferred = [NSBundle.mainBundle objectForInfoDictionaryKey:@"FSDefaultGame"];
            NSArray<NSString *> *games = FSGames();
            game = [games containsObject:preferred] ? preferred : games.firstObject ?: @"";
        }
        return game;
    }
}

NSDictionary *FSGameManifest(NSString *name) {
    if (!name.length || !FSGameDirectory(name)) return @{};
    NSURL *url = [NSBundle.mainBundle URLForResource:@"game" withExtension:@"json"
                                        subdirectory:FSGameDirectory(name)];
    id json = FSJSON(url);
    return [json isKindOfClass:NSDictionary.class] ? json : @{};
}

NSArray<NSString *> *FSGameChain(void) {
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    for (NSString *name = FSGame(); name.length && ![chain containsObject:name] && chain.count < 8;
         name = FSGameManifest(name)[@"base"]) {
        [chain addObject:name];
    }
    return chain;
}

NSString *FSGameProviderIdentifier(NSString *role) {
    for (NSString *game in FSGameChain()) {
        NSString *identifier = JSONString(JSONObject(FSGameManifest(game), @"providers"), role);
        if (identifier.length) return identifier;
    }
    return nil;
}

static NSArray<NSString *> *SearchPath(NSString *subdirectory) {
    NSString *relative = subdirectory.length ? subdirectory : @"";
    NSMutableArray<NSString *> *path = [NSMutableArray array];
    for (NSString *name in FSGameChain()) {
        NSString *directory = FSGameDirectory(name);
        if (directory) [path addObject:[directory stringByAppendingPathComponent:relative]];
    }
    [path addObject:relative];
    return path;
}

NSURL *FSURL(NSString *subdirectory, NSString *name, NSString *extension) {
    return FSURLWithFallbackExtension(subdirectory, name, extension, nil);
}

NSURL *FSURLWithFallbackExtension(NSString *subdirectory, NSString *name, NSString *extension, NSString *fallbackExtension) {
    if (!name.length) return nil;
    for (NSString *directory in SearchPath(subdirectory)) {
        NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:extension subdirectory:directory];
        if (!url && fallbackExtension)
            url = [NSBundle.mainBundle URLForResource:name withExtension:fallbackExtension subdirectory:directory];
        if (url) return url;
    }
    return nil;
}

NSArray<NSURL *> *FSURLs(NSString *subdirectory, NSString *extension) {
    NSMutableDictionary<NSString *, NSURL *> *found = [NSMutableDictionary dictionary];
    for (NSString *directory in SearchPath(subdirectory)) {
        for (NSURL *url in [NSBundle.mainBundle URLsForResourcesWithExtension:extension subdirectory:directory]) {
            NSString *key = url.lastPathComponent;
            if (!found[key]) found[key] = url;
        }
    }
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (NSString *name in [found.allKeys sortedArrayUsingSelector:@selector(compare:)]) [urls addObject:found[name]];
    return urls;
}

NSArray<NSURL *> *FSURLsLayered(NSString *subdirectory, NSString *extension) {
    NSMutableArray<NSURL *> *found = [NSMutableArray array];
    for (NSString *directory in SearchPath(subdirectory).reverseObjectEnumerator) {
        NSArray *urls = [NSBundle.mainBundle URLsForResourcesWithExtension:extension subdirectory:directory];
        [found addObjectsFromArray:[urls sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            return [a.lastPathComponent compare:b.lastPathComponent];
        }]];
    }
    return found;
}

id FSJSON(NSURL *url) {
    NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
    if (!data) return nil;
    NSError *error = nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (!json) NSLog(@"FileSystem: cannot read %@: %@", url.lastPathComponent, error.localizedDescription);
    return json;
}
