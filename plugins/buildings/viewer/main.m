#import "AppDelegate.h"

// Liberty Row. Build with `make`, then open build/Buildings.app.
// Enter (or Row > New Row) rolls a new block of five buildings.

static void LCUsage(void) {
    fprintf(stderr,
            "usage: Buildings [--seed N] [--textures DIR] [--snapshot FILE] [--plugin] [--exit]\n"
            "       Buildings --district [--seed N] [--width M] [--floors N] [--height M]\n"
            "                 [--style modern] [--use hotel] [--side] [--snapshot FILE] [--exit]\n"
            "  --district builds one surveyed wall. Defaults: 39 m, 9 floors, modern hotel.\n"
            "  --side is the return wall. The row demo stays the default.\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--help") == 0) {
                LCUsage();
                return 0;
            } else if (strcmp(argv[i], "--seed") == 0 && i + 1 < argc) {
                delegate.launchSeed = (uint32_t)strtoul(argv[++i], NULL, 10);
            } else if (strcmp(argv[i], "--textures") == 0 && i + 1 < argc) {
                delegate.texturesPath = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--snapshot") == 0 && i + 1 < argc) {
                delegate.snapshotPath = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--plugin") == 0) {
                delegate.pluginDemo = YES;
            } else if (strcmp(argv[i], "--district") == 0) {
                delegate.districtDemo = YES;
            } else if (strcmp(argv[i], "--width") == 0 && i + 1 < argc) {
                delegate.districtWidth = strtof(argv[++i], NULL);
            } else if (strcmp(argv[i], "--floors") == 0 && i + 1 < argc) {
                delegate.districtFloors = atoi(argv[++i]);
            } else if (strcmp(argv[i], "--height") == 0 && i + 1 < argc) {
                delegate.districtHeight = strtof(argv[++i], NULL);
            } else if (strcmp(argv[i], "--style") == 0 && i + 1 < argc) {
                delegate.districtStyle = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--use") == 0 && i + 1 < argc) {
                delegate.districtUse = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--side") == 0) {
                delegate.districtSide = YES;
            } else if (strcmp(argv[i], "--exit") == 0) {
                delegate.exitAfterSnapshot = YES;
            } else {
                LCUsage();
                return 1;
            }
        }
        if (delegate.pluginDemo && delegate.districtDemo) {
            LCUsage();
            return 1;
        }
        [NSApp setDelegate:delegate];
        [NSApp run];
    }
    return 0;
}
