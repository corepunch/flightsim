// The native review can skip visual producers before their first allocation.
// Read once per process. Each measurement starts a fresh executable.
#pragma once
enum {
    HReviewCity = 1 << 0,
    HReviewActors = 1 << 1,
    HReviewHUD = 1 << 2,
};

#if defined(HARBOR_EMPTY_MODELS)
#import <dispatch/dispatch.h>
#import <stdlib.h>
#import <string.h>
static inline BOOL HReviewSkip(unsigned producer) {
    static unsigned mask;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *value=getenv("HARBOR_EMPTY_MODELS");
        if (!value) return;
        if (!strcmp(value,"1")) {
            mask=HReviewCity | HReviewActors;
            if (!getenv("HARBOR_EMPTY_KEEP_HUD")) mask|=HReviewHUD;
        } else if (!strcmp(value,"city")) mask=HReviewCity;
        else if (!strcmp(value,"actors")) mask=HReviewActors;
    });
    return (mask & producer)!=0;
}
#else
static inline BOOL HReviewSkip(unsigned producer) { (void)producer;return NO; }
#endif
