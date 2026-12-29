#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import "App.h"
#import "DesktopFinalSurface.h"
#import "Render.h"
#import "Shared.h"
#import "Common.h"
#import "Server.h"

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
    NSRect frame = NSMakeRect(0,0,1600,900);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = L10n(@"game.title");
    self.window.contentMinSize = NSMakeSize(640, 360);
    self.window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    [self.window center];

    self.input = [Input new];
    NSView *responder=nil;
    BOOL startedLocalMode=NO;
    if ([EngineHostClass() isSubclassOfClass:LocalHost.class] && [LocalHost canUseFinalColorHUD]) {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        NSURL *url=[NSBundle.mainBundle URLForResource:([LocalHost usesPolygonHUD]?@"TriangleHUD":@"FinalHUD") withExtension:@"metallib" subdirectory:@"shaders"];
        NSError *error=nil;
        id<MTLLibrary> library=url ? [device newLibraryWithURL:url error:&error] : nil;
        DesktopFinalSurface *surface=library ? [[DesktopFinalSurface alloc] initWithFrame:frame device:device hudLibrary:library] : nil;
        if (surface) {
            DesktopControlsView *controls=[[DesktopControlsView alloc] initWithFrame:surface.bounds];
            controls.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
            [surface addSubview:controls];
            startedLocalMode=YES;
            self.host=[(LocalHost *)[EngineHostClass() alloc] initWithSurface:surface controls:controls input:self.input];
            if (self.host) {
                self.window.contentView=surface;
                responder=controls;
                surface.paused=NO;
            }
        }
        if ([LocalHost usesPolygonHUD] && !surface.drawsTriangles) {
            NSLog(@"Cannot initialize the packaged triangle HUD: %@",error);
            [NSApp terminate:nil];
            return;
        }
        if (!surface) NSLog(@"Using standard SceneKit HUD presenter: %@",error.localizedDescription ?: @"unsupported Metal device or library");
    }
    if (startedLocalMode && !self.host) {
        // A game-mode initialization failure is not a GPU capability failure. Do not
        // instantiate a second copy of the game or run a second startup side effect.
        NSLog(@"Cannot initialize the selected local game mode.");
        [NSApp terminate:nil];
        return;
    }
    if (!self.host) {
        GameView *view=[[GameView alloc] initWithFrame:frame options:@{SCNPreferredRenderingAPIKey:@(SCNRenderingAPIMetal)}];
        view.antialiasingMode=SCNAntialiasingModeNone;
        view.input=self.input;
        self.window.contentView=view;
        responder=view;
        self.host=[[EngineHostClass() alloc] initWithView:view input:self.input];
    }
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:responder];
    [NSApp activateIgnoringOtherApps:YES];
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
        if (argc >= 6 && !strcmp(argv[1], "--render-play"))
            return [EngineHostClass() renderPlay:CGSizeMake(atoi(argv[2]), atoi(argv[3])) firstFrame:atoi(argv[4]) count:atoi(argv[5])];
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
            return [EngineHostClass() runDedicated:argc >= 3 && argv[2][0] != '+' ? atoi(argv[2]) - 1 : 0];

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
            delegate = [EngineHostClass() previewDelegate:argc arguments:argv];
            if (!delegate) return EXIT_FAILURE;
        }
        app.delegate = delegate;
        [app run];
    }
    return 0;
}

#endif
