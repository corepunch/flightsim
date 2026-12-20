#import <Cocoa/Cocoa.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>

static int ShowLaunchError(NSString *message) {
    fprintf(stderr, "%s\n", message.UTF8String);
    if (isatty(STDERR_FILENO)) return EXIT_FAILURE;

    [NSApplication sharedApplication];
    [NSRunningApplication.currentApplication activateWithOptions:0];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleCritical;
    alert.messageText = @"Harbor District could not start";
    alert.informativeText = message;
    [alert runModal];
    return EXIT_FAILURE;
}

static NSString *BuildGame(NSURL *checkout) {
    // A Finder launch omits Homebrew's bin directories from PATH.
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    NSString *path = environment[@"PATH"] ?: @"/usr/bin:/bin:/usr/sbin:/sbin";
    environment[@"PATH"] = [path stringByAppendingString:@":/opt/homebrew/bin:/usr/local/bin"];

    NSTask *build = [NSTask new];
    build.executableURL = [NSURL fileURLWithPath:@"/usr/bin/make"];
    build.arguments = @[@"macos", @"GAME=harbor-district"];
    build.currentDirectoryURL = checkout;
    build.environment = environment;
    if (isatty(STDERR_FILENO)) {
        NSError *error;
        if (![build launchAndReturnError:&error]) return error.localizedDescription;
        [build waitUntilExit];
        return build.terminationStatus ? @"The build failed. See the output above." : nil;
    }

    NSPipe *output = [NSPipe pipe];
    build.standardOutput = output;
    build.standardError = output;
    NSError *error;
    if (![build launchAndReturnError:&error]) return error.localizedDescription;

    // Drain both streams as the build runs and keep the latest diagnostics for the alert.
    const NSUInteger limit = 4096;
    NSMutableData *tail = [NSMutableData data];
    NSFileHandle *reader = output.fileHandleForReading;
    for (NSData *chunk = reader.availableData; chunk.length; chunk = reader.availableData) {
        [tail appendData:chunk];
        if (tail.length > limit) [tail replaceBytesInRange:NSMakeRange(0, tail.length - limit) withBytes:NULL length:0];
    }
    [build waitUntilExit];
    if (!build.terminationStatus) return nil;
    NSString *details = [[NSString alloc] initWithData:tail encoding:NSUTF8StringEncoding];
    return details.length ? details : @"The build failed. Run make macos GAME=harbor-district from the checkout for details.";
}

int main(int argc __unused, char *argv[]) {
    @autoreleasepool {
        NSURL *bundle = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
        NSURL *checkout = bundle.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
        NSURL *manifest = [checkout URLByAppendingPathComponent:@"games/harbor-district/game.json"];
        if (![NSFileManager.defaultManager isReadableFileAtPath:manifest.path]) {
            return ShowLaunchError(@"Keep this development app in the checkout’s build directory and launch it through a shortcut.");
        }

        NSString *error = BuildGame(checkout);
        if (error) return ShowLaunchError(error);

        // The build may have replaced the bundle while this launcher was running.
        NSURL *game = [bundle URLByAppendingPathComponent:@"Contents/MacOS/KestrelFrontier"];
        argv[0] = (char *)game.fileSystemRepresentation;
        execv(argv[0], argv);
        return ShowLaunchError(@(strerror(errno)));
    }
}
