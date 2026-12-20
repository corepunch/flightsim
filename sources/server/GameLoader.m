#import "Server.h"
#import "Common.h"
#import "Shared.h"

NSString *GameLoaderSelectGame(void) {
    NSString *name = [Cvar get:@"fs_game" defaultValue:FSGame() flags:CVAR_NOSET
                          help:@"Game ID or folder in the app’s games/"].string;
    NSString *identifier = FSGameIdentifier(name);
    if (!identifier) {
        NSLog(@"GameLoader: no game named %@; running %@", name, FSGame());
        identifier = FSGame();
        [Cvar setInitializing:YES];   // a correction, not a console change
        [Cvar set:@"fs_game" value:identifier];
        [Cvar setInitializing:NO];
    }
    FSSetGame(identifier);
    NSURL *defaultsURL = FSURL(nil, @"default", @"cfg");
    NSString *defaults = defaultsURL ? [NSString stringWithContentsOfURL:defaultsURL encoding:NSUTF8StringEncoding error:nil] : nil;
    if (defaults.length) {
        [Cvar setInitializing:YES];
        [Cmd execute:defaults];
        [Cvar setInitializing:NO];
        [Cmd executeEarlyCommands];   // explicit launch arguments take precedence over game defaults
    }
    return identifier;
}

GetGameAPIFunc GameLoaderOpen(void) {
    // The game's own module, else its base's (FileSystem, Shared.h).
    for (NSString *game in FSGameChain()) {
        GetGameAPIFunc api = [EngineRegistry.shared gameAPI:game];
        if (api) return api;
    }
    NSLog(@"GameLoader: no game module for %@", FSGame());
    return NULL;
}
