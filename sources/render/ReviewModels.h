// The native review can skip visual producers before their first allocation.
// Read once per process. Each measurement starts a fresh executable.
#pragma once
#if defined(HARBOR_EMPTY_MODELS)
#import <dispatch/dispatch.h>
#import <stdlib.h>
#import <string.h>
static inline BOOL HReviewEmptyModels(void) {
    static BOOL enabled;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *value=getenv("HARBOR_EMPTY_MODELS");
        enabled=value && !strcmp(value,"1");
    });
    return enabled;
}
static inline BOOL HReviewOmitHUD(void) {
    return HReviewEmptyModels() && !getenv("HARBOR_EMPTY_KEEP_HUD");
}
#else
static inline BOOL HReviewEmptyModels(void) { return NO; }
static inline BOOL HReviewOmitHUD(void) { return NO; }
#endif
