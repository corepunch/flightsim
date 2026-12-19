#pragma once
#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_OSX
// The pack is staged outside the app. Registration and the depot must
// agree on the same explicit opt-in before opening any files.
static inline NSURL *BreachMacStudyRoot(void) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUInteger index = [args indexOfObject:@"--breach-study"];
    if (index == NSNotFound || index + 1 >= args.count) return nil;
    NSString *path = args[index + 1];
    if (!path.length || [path hasPrefix:@"-"] || [path hasPrefix:@"+"]) return nil;
    return [NSURL fileURLWithPath:path isDirectory:YES];
}
#endif
