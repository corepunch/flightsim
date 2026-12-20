#import "Viewer.h"

@interface SAApp : NSObject <NSApplicationDelegate>
@end

@implementation SAApp {
    NSWindow *_window;
    SAViewer *_viewer;
}

- (NSArray<NSURL *> *)installMenus {
    NSMenu *main = [NSMenu new];
    NSMenu *appMenu = [NSMenu new];
    [main addItemWithTitle:@"" action:NULL keyEquivalent:@""].submenu = appMenu;
    [appMenu addItemWithTitle:@"Quit San Andreas Viewer" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [main addItemWithTitle:@"File" action:NULL keyEquivalent:@""].submenu = fileMenu;
    NSURL *build = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    NSMutableArray *worlds = [NSMutableArray array];
    for (NSArray *entry in @[@[@"San Andreas", @"SanAndreasWorld", @"1"],
                             @[@"Liberty City", @"GTAIIIWorld", @"2"]]) {
        NSURL *url = [build URLByAppendingPathComponent:entry[1] isDirectory:YES];
        if (![NSFileManager.defaultManager fileExistsAtPath:[url URLByAppendingPathComponent:@"world.plist"].path]) continue;
        NSMenuItem *item = [fileMenu addItemWithTitle:entry[0] action:@selector(switchCity:) keyEquivalent:entry[2]];
        item.representedObject = url;
        [worlds addObject:url];
    }
    [fileMenu addItemWithTitle:@"Save Screenshot…" action:@selector(saveScreenshot:) keyEquivalent:@"s"];
    NSApp.mainMenu = main;
    return worlds;
}

- (BOOL)openDirectory:(NSURL *)directory {
    NSError *error = nil;
    SAWorld *world = [[SAWorld alloc] initWithDirectory:directory error:&error];
    if (!world) {
        [[NSAlert alertWithError:error] runModal];
        return NO;
    }
    SAViewer *next = [[SAViewer alloc] initWithWorld:world];
    if (_window) {
        next.frame = _viewer.frame;
    } else {
        _window = [[NSWindow alloc] initWithContentRect:next.frame
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
            backing:NSBackingStoreBuffered defer:NO];
        _window.releasedWhenClosed = NO;
        _window.contentMinSize = NSMakeSize(800, 540);
        [_window center];
    }
    _viewer = next;
    _window.title = world.city;
    _window.contentView = next;
    [_window makeFirstResponder:next];
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSArray *args = NSProcessInfo.processInfo.arguments;
    NSArray *worlds = [self installMenus];
    NSURL *directory = args.count > 1 ? [NSURL fileURLWithPath:args[1] isDirectory:YES] : worlds.firstObject;
    if (!directory) {
        NSOpenPanel *panel = NSOpenPanel.openPanel;
        panel.message = @"Select a prepared viewer folder";
        panel.canChooseDirectories = YES;
        panel.canChooseFiles = NO;
        if ([panel runModal] == NSModalResponseOK) directory = panel.URL;
    }
    if (!directory || ![self openDirectory:directory]) {
        [NSApp terminate:nil];
        return;
    }
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    if (args.count < 4 || ![args[2] isEqualToString:@"--capture"]) return;

    if (args.count == 6) {
        double x, y;
        NSScanner *sx = [NSScanner scannerWithString:args[4]], *sy = [NSScanner scannerWithString:args[5]];
        if ([sx scanDouble:&x] && sx.isAtEnd && [sy scanDouble:&y] && sy.isAtEnd) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [self->_viewer inspectAtPoint:NSMakePoint(x, y)];
            });
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSError *error = nil;
        NSData *png = [self->_viewer capture];
        if (![png writeToFile:args[3] options:0 error:&error]) NSLog(@"Capture failed for %@ (%@)", args[3], error);
        [NSApp terminate:nil];
    });
}

- (void)switchCity:(NSMenuItem *)item {
    NSURL *url = item.representedObject;
    if (url && ![url.URLByStandardizingPath isEqual:_viewer.world.directory.URLByStandardizingPath]) [self openDirectory:url];
}

- (void)saveScreenshot:(id)sender { [_viewer screenshot]; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) SAApp *delegate = [SAApp new];
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app run];
        app.delegate = nil;
    }
    return 0;
}
