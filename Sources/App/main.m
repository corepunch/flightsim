#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import "App.h"
#import "Story.h"
#import "UI.h"
#import "App.h"
#import "Render.h"
#import "Server.h"
#import "Net.h"
#import "Net.h"
#import "Shared.h"
#import "Common.h"
#import "Common.h"
#import "Server.h"
#import "Common.h"
#import <QuartzCore/QuartzCore.h>

// Headless server: KestrelFrontier --dedicated [mission]. Flies the campaign from
// that mission on, moving to the next one ten seconds after each debrief.
// +map <n> on the command line (or from a cfg) changes the mission.
static int RunDedicated(int mission) {
    Server *server = [[Server alloc] initWithName:L10nFormat(@"net.dedicated_name", NSHost.currentHost.localizedName ?: L10n(@"net.default_server"))];
    int port = [Cvar get:@"net_port" defaultValue:[NSString stringWithFormat:@"%d", PORT_SERVER] flags:CVAR_NOSET
                    help:@"UDP port the server listens on"].integer;
    UDPTransport *udp = [[UDPTransport alloc] initWithPort:port > 0 ? port : PORT_SERVER attempts:4];
    if (!server || !udp) return 1;
    [server addTransport:udp];
    server.publicHosting = YES;
    __attribute__((objc_precise_lifetime)) LANAdvertisement *advertisement = [[LANAdvertisement alloc] initWithName:server.name port:udp.port];
    (void)advertisement;
    // Rotate through the campaign's levels, or every level in the game
    // folder when the game has no campaign.
    NSMutableArray<NSString *> *rotation = [NSMutableArray array];
    for (CampaignMission *entry in CampaignMissions()) [rotation addObject:entry.levelName];
    if (!rotation.count) [rotation addObjectsFromArray:LevelNames()];
    if (!rotation.count) { NSLog(@"Dedicated: game %@ has no levels", FSGame()); return 1; }
    NSUInteger count = rotation.count;
    __block NSUInteger index = (NSUInteger)MAX(0, MIN(mission, (int)count - 1));
    __block double endedAt = 0;
    [Cmd add:@"map" help:@"map <number or level name>: runs that level" handler:^(NSArray<NSString *> *a) {
        NSString *arg = a.count > 1 ? a[1] : @"";
        NSUInteger found = [rotation indexOfObject:arg];
        if (found == NSNotFound && arg.intValue >= 1 && (NSUInteger)arg.intValue <= count) found = (NSUInteger)arg.intValue - 1;
        if (found == NSNotFound) { NSLog(@"usage: map <1..%lu | level name>", (unsigned long)count); return; }
        index = found;
        endedAt = 0;
        NSLog(@"Dedicated: level %@", rotation[index]);
        [server spawnLevel:rotation[index]];
    }];
    [Cmd add:@"quit" help:@"Exits" handler:^(NSArray<NSString *> *a) { exit(0); }];
    NSLog(@"Dedicated: level %@, UDP port %d", rotation[index], udp.port);
    [server spawnLevel:rotation[index]];
    [Cmd executeLateCommands];
    double last = CACurrentMediaTime();
    for (;;) {
        @autoreleasepool {
            double now = CACurrentMediaTime();
            [Cmd executeBuffer];
            [server frame:now - last];
            last = now;
            if (server.missionEnded && !endedAt) endedAt = now;
            if (endedAt && now - endedAt > 10) {
                endedAt = 0;
                index = (index + 1) % count;
                NSLog(@"Dedicated: next level %@", rotation[index]);
                [server spawnLevel:rotation[index]];
            }
            usleep(2000);
            [NSRunLoop.currentRunLoop runUntilDate:NSDate.date];
        }
    }
}

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) Host *host;
@property (nonatomic, strong) Input *input;
@end

@implementation AppDelegate

- (void)buildMenu {
    NSMenu *bar = [NSMenu new];
    NSMenuItem *appItem = [NSMenuItem new];
    [bar addItem:appItem];
    NSMenu *appMenu = [NSMenu new];
    [appMenu addItemWithTitle:L10n(@"app.full_screen") action:@selector(toggleFullScreen:) keyEquivalent:@"f"];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:L10nFormat(@"app.quit", L10n(@"game.title")) action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    NSApp.mainMenu = bar;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [self buildMenu];
    NSRect frame = NSMakeRect(0, 0, 1600, 900);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = L10n(@"game.title");
    self.window.contentMinSize = NSMakeSize(640, 360);
    self.window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    [self.window center];

    self.input = [Input new];
    GameView *view = [[GameView alloc] initWithFrame:frame options:@{ SCNPreferredRenderingAPIKey : @(SCNRenderingAPIMetal) }];
    view.antialiasingMode = SCNAntialiasingModeNone;
    view.input = self.input;
    self.window.contentView = view;
    self.host = [[Host alloc] initWithView:view input:self.input];

    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }

@end

// Runs the production views on sample data in a resizable SpriteKit window,
// without a game session: KestrelFrontier --preview-ui [debrief|failed|end|match|pause|online|menu|browser|lobby|setup|missions|briefing|hangar]
@interface UIPreviewScene : SKScene <UIScreenDelegate>
@property (nonatomic, copy) NSString *sample;
@end

@implementation UIPreviewScene {
    UIScreenView *_screen;
}

// Sample data only: the views are the ones the screens use.
static ReportModel *PreviewReport(NSString *sample) {
    if ([sample isEqualToString:@"end"]) return CampaignEndReport(31, 36, 2480);
    if ([sample isEqualToString:@"match"]) {
        LANMatchResult result = { .pilots = @[@"Wren", @"Halcyon", @"Tobin", @"A pilot with a very long callsign"],
                                  .scores = { {12, 3}, {9, 5}, {9, 5}, {2, 11} }, .localIndex = 1 };
        return MatchReport(result, 1240, LANMatchPilotPoints(result));
    }
    BOOL success = ![sample isEqualToString:@"failed"];
    return DebriefReport((DebriefFacts){
        .success = success, .stars = 2, .total = 1240, .earned = 100,
        .summary = success ? @"Both freighters reached Halden Gate. The bombers broke off before the corridor closed."
                           : @"The convoy was lost before it reached Halden Gate.",
        .results = MissionResultReadouts(@[
            @"+ Keep Mira and Tobin intact",
            @"- Escort both freighters to Halden Gate and stay within scanner range until the convoy clears the corridor.",
            @"x Destroy the Talon bombers (optional)",
        ]),
    });
}

- (void)didMoveToView:(SKView *)view {
    self.backgroundColor = UIColorWithOpacity(UIBackground, 1);
    [self layoutControls];
}

- (void)didChangeSize:(CGSize)oldSize { [self layoutControls]; }

// The report samples are shown by the trees the game shows them with.
- (void)layoutControls {
    if (!self.view) return;
    [_screen removeFromParent];
    ReportModel *report = PreviewReport(_sample);
    NSString *tree = @"debrief";
    NSDictionary<NSString *, id> *values = @{
        @"report": report, @"title": @"Convoy to Halden Gate", @"kicker": L10nFormat(@"briefing.kicker", 3ul),
        @"confirm": [L10n([_sample isEqualToString:@"failed"] ? @"debrief.retry" : @"debrief.next_mission")
                     stringByReplacingOccurrencesOfString:@"↵  " withString:@""],
        @"confirmIcon": [_sample isEqualToString:@"failed"] ? @"replay" : @"next",
    };
    if ([_sample isEqualToString:@"end"]) tree = @"campaign-end";
    if ([_sample isEqualToString:@"match"]) {
        tree = @"match-results";
        values = @{ @"scores": report, @"arena": L10n(@"browser.kicker"), @"confirm": L10n(@"browser.lobby") };
    }
    ScreenInsets none = { 0, 0, 0, 0 };
    _screen = [UIScreenView screenNamed:tree size:self.size insets:none values:values delegate:self];
    if (_screen) [self addChild:_screen];
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {}
@end

// The standalone SpriteKit preview has no game host to deliver pointer events.
@interface UIPreviewView : SKView
@end

@implementation UIPreviewView
- (void)deliver:(PointerEventKind)kind event:(NSEvent *)event delta:(CGFloat)delta {
    CGPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    CGPoint fraction = PointFractionInRect(point, self.bounds);
    if (self.isFlipped) fraction.y = 1 - fraction.y;
    ScreenInputDeliver(self.scene, (PointerEvent){kind, fraction, delta});
}
- (void)mouseDown:(NSEvent *)event {
    [self deliver:PointerEventDown event:event delta:0];
    [self deliver:PointerEventClick event:event delta:0];
}
- (void)mouseUp:(NSEvent *)event { [self deliver:PointerEventUp event:event delta:0]; }
- (void)mouseMoved:(NSEvent *)event { [self deliver:PointerEventHover event:event delta:0]; }
- (void)mouseDragged:(NSEvent *)event { [self deliver:PointerEventDrag event:event delta:0]; }
- (void)scrollWheel:(NSEvent *)event {
    [self deliver:PointerEventScroll event:event delta:-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12)];
}
@end

@interface UIPreviewDelegate : NSObject <NSApplicationDelegate, SKSceneDelegate>
@property (nonatomic, copy) NSString *sample;
@property (nonatomic) CGSize size;
// A PNG to save the screen to instead of showing its window.
@property (nonatomic, copy) NSString *snapshotPath;
@end

@implementation UIPreviewDelegate {
    NSWindow *_window;
    HangarScene *_hangar;
    Briefing *_hangarCampaign;
}

- (void)showHangarPreview {
    [_hangar showWithContinuation:[_hangarCampaign debriefContinuation]];
    [(SKView *)_window.contentView presentScene:_hangar];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    BOOL previewHangar = [_sample isEqualToString:@"hangar"];
    // 16:9, as the game runs; `--preview-ui <sample> <width> <height> [file.png]` tries another size.
    CGRect rect = CGRectMake(0, 0, _size.width > 0 ? _size.width : 960, _size.height > 0 ? _size.height : 540);
    _window = [[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"Kestrel Frontier UI Preview";
    _window.contentMinSize = CGSizeMake(280, 300);
    _window.acceptsMouseMovedEvents = previewHangar;
    SKView *view = previewHangar ? [[UIPreviewView alloc] initWithFrame:rect] : [[SKView alloc] initWithFrame:rect];
    SKScene *scene;
    if (previewHangar) {
        _hangarCampaign = [[Briefing alloc] initWithSize:rect.size];
        _hangarCampaign.delegate = self;
        [_hangarCampaign showDebrief:0 success:YES results:@[] stars:2 points:200 credits:750 campaignFinale:NO hangar:YES];
        _hangar = [[HangarScene alloc] initWithSize:rect.size];
        scene = _hangar;
    } else if ([@[@"pause", @"online"] containsObject:_sample ?: @""]) {
        PauseMenu *pause = [[PauseMenu alloc] initWithSize:rect.size];
        pause.backgroundColor = UIColorWithOpacity(UIBackground, 1);
        [pause showRemote:[_sample isEqualToString:@"online"]];
        scene = pause;
    } else if ([_sample isEqualToString:@"menu"]) {
        MainMenu *menu = [[MainMenu alloc] initWithSize:rect.size];
        [menu showFacts:(MainMenuFacts){ .mission = 2, .missionTitle = @"Convoy to Halden Gate", .started = YES, .score = 1240,
                                        .gameCenterMultiplayer = [FSGame() isEqualToString:@"KestrelFrontier"] }];
        scene = menu;
    } else if ([_sample isEqualToString:@"browser"]) {
        ServerBrowser *browser = [[ServerBrowser alloc] initWithSize:rect.size];
        NSMutableArray<LANServer *> *servers = [NSMutableArray array];
        for (NSString *name in @[@"Wren's game", @"Halcyon", @"Tobin"]) {
            LANServer *server = [LANServer new];
            server.name = name;
            server.players = (int)servers.count + 1;
            server.maxPlayers = 8;
            server.settings = LANMatchSettingsCurrent();
            if (servers.count) server.pilots = @[name];
            [servers addObject:server];
        }
        [browser showServers:servers];
        scene = browser;
    } else if ([@[@"missions", @"briefing"] containsObject:_sample ?: @""]) {
        // The campaign screens read the selected game's missions and the saved progress.
        Briefing *campaign = [[Briefing alloc] initWithSize:rect.size];
        campaign.backgroundColor = UIColorWithOpacity(UIBackground, 1);
        [campaign showFriends:@[@[@"Wren"], @[], @[@"Tobin", @"Halcyon", @"Marisol Okonkwo-Lindqvist", @"Ash", @"Pike"]]];
        if ([_sample isEqualToString:@"briefing"]) [campaign showBriefing:0 page:1];
        else [campaign showListSelecting:0];
        scene = campaign;
    } else if ([@[@"lobby", @"setup"] containsObject:_sample ?: @""]) {
        LANGame *game = [[LANGame alloc] initWithSize:rect.size];
        if ([_sample isEqualToString:@"lobby"]) [game showPilots:@[@"Wren (host)"]];
        scene = game;
    } else {
        UIPreviewScene *report = [[UIPreviewScene alloc] initWithSize:rect.size];
        report.sample = _sample;
        scene = report;
    }
    scene.scaleMode = SKSceneScaleModeResizeFill;
    scene.delegate = self;
    _window.contentView = view;
    if (previewHangar) [self showHangarPreview];
    else [view presentScene:scene];
    if (_snapshotPath) {
        // Long enough for the screen to lay out and its art to load.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self saveSnapshotOf:view];
            [NSApp terminate:nil];
        });
        return;
    }
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)saveSnapshotOf:(SKView *)view {
    SKScene *scene = view.scene;
    if ([scene respondsToSelector:@selector(handle:)]) [(PauseMenu *)scene handle:0];
    CGImageRef image = [view textureFromNode:scene crop:RectWithSize(scene.size)].CGImage;
    CGImageRef corrected = NULL;
    if (image && scene == _hangar) {
        // SpriteKit's offscreen rendering of an SK3DNode inverts the entire texture.
        size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        if (context) {
            CGContextTranslateCTM(context, 0, height);
            CGContextScaleCTM(context, 1, -1);
            CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
            corrected = CGBitmapContextCreateImage(context);
            CGContextRelease(context);
        }
        if (!corrected) {
            NSLog(@"preview: cannot correct hangar snapshot orientation");
            return;
        }
        image = corrected;
    }
    NSURL *url = [NSURL fileURLWithPath:_snapshotPath.stringByExpandingTildeInPath];
    CGImageDestinationRef file = image ? CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL) : NULL;
    if (file) CGImageDestinationAddImage(file, image, NULL);
    if (!file || !CGImageDestinationFinalize(file)) NSLog(@"preview: cannot write %@", _snapshotPath);
    if (file) CFRelease(file);
    if (corrected) CGImageRelease(corrected);
}
// Screens lay out again when their size changes, as they do under the host.
- (void)update:(NSTimeInterval)time forScene:(SKScene *)scene {
    if (scene == _hangar) {
        InputAction command = [_hangar handle:0];
        if (command == InputActionConfirm) [_hangarCampaign finishDebrief];
        if (command) [(SKView *)_window.contentView presentScene:_hangarCampaign];
    } else if (scene == _hangarCampaign) {
        [_hangarCampaign tick:time];
        if ([_hangarCampaign handle:0] == BriefingCommandFinishDebrief) [self showHangarPreview];
    } else if ([scene respondsToSelector:@selector(handle:)]) [(PauseMenu *)scene handle:0];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // Console: KestrelFrontier +set <cvar> <value> ... +map 3 / +connect host / +exec file.cfg.
        // Sets apply now, before any module registers its cvars; the rest
        // once the game has booted.
        [Cmd setArguments:NSProcessInfo.processInfo.arguments];
        [Cmd executeEarlyCommands];
        EngineRegisterPackages(EngineRegistry.shared);
        GameLoaderSelectGame();
        if (argc >= 4 && !strcmp(argv[1], "--render-scene"))
            return [SceneCapture renderFile:@(argv[2]) toFile:@(argv[3])
                                      size:argc >= 6 ? CGSizeMake(atoi(argv[4]), atoi(argv[5])) : CGSizeMake(2622, 1206)];
        if (argc == 7 && !strcmp(argv[1], "--render-frames"))
            return [SceneCapture streamFile:@(argv[2]) size:CGSizeMake(atoi(argv[3]), atoi(argv[4]))
                                  firstFrame:atoi(argv[5]) count:atoi(argv[6])];
        // Offline effect preview: KestrelFrontier --record-fx <effect> <out.mp4> [seconds]
        if (argc >= 4 && !strcmp(argv[1], "--record-fx"))
            return [FXRecorder recordEffect:@(argv[2]) toFile:@(argv[3]) seconds:argc >= 5 ? atof(argv[4]) : 3.0];
        if (argc >= 2 && !strcmp(argv[1], "--dedicated"))
            return RunDedicated(argc >= 3 && argv[2][0] != '+' ? atoi(argv[2]) - 1 : 0);

        // AppKit can abort during startup if the launcher cannot reach WindowServer.
        CFDictionaryRef session = CGSessionCopyCurrentDictionary();
        if (!session) {
            fprintf(stderr, "%s\n", L10nFormat(@"app.needs_desktop", L10n(@"game.title")).UTF8String);
            return EXIT_FAILURE;
        }
        CFRelease(session);
        // One ship in a window: KestrelFrontier --preview-ship <ship> [game]
        if (argc >= 3 && !strcmp(argv[1], "--preview-ship"))
            return [ShipPreview runWithShip:@(argv[2]) game:argc >= 4 && argv[3][0] != '+' ? @(argv[3]) : nil];

        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        id<NSApplicationDelegate> delegate = [AppDelegate new];
        if (argc >= 2 && !strcmp(argv[1], "--preview-ui")) {
            UIPreviewDelegate *preview = [UIPreviewDelegate new];
            if (argc >= 3 && argv[2][0] != '+') preview.sample = @(argv[2]);
            if (argc >= 5 && atoi(argv[3]) > 0 && atoi(argv[4]) > 0) preview.size = CGSizeMake(atoi(argv[3]), atoi(argv[4]));
            // A trailing .png saves the screen there and quits, without a window.
            for (int i = 3; i < argc; i++) if ([@(argv[i]).pathExtension isEqualToString:@"png"]) preview.snapshotPath = @(argv[i]);
            if (preview.snapshotPath) app.activationPolicy = NSApplicationActivationPolicyAccessory;
            delegate = preview;
        }
        app.delegate = delegate;
        [app run];
    }
    return 0;
}

#endif
