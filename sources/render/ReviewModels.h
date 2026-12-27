// Cost controls for the native review. A mask is immutable during a launch.
// Production builds have no environment lookup or enabled exclusions.
#pragma once
enum {
    HReviewCity     = 1u << 0,
    HReviewActors   = 1u << 1,
    HReviewHUD      = 1u << 2,
    HReviewHouses   = 1u << 3,
    HReviewRoads    = 1u << 4,
    HReviewGround   = 1u << 5,
    HReviewTrees    = 1u << 6,
    HReviewProps    = 1u << 7,
    HReviewSky      = 1u << 8,
    HReviewRail     = 1u << 9,
    HReviewCars     = 1u << 10,
    HReviewPeople   = 1u << 11,
    HReviewMotions  = 1u << 12,
    HReviewTextures = 1u << 13,
};

#if defined(HARBOR_EMPTY_MODELS)
#import <dispatch/dispatch.h>
#import <stdlib.h>
#import <string.h>
#import <stdio.h>
#import <CoreGraphics/CoreGraphics.h>
static inline BOOL HReviewExperiment(const char *name) {
    const char *value=getenv(name);
    return value && !strcmp(value,"1");
}
static inline id HReviewWhitePixel(void) {
    static id image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
        CGContextRef context=CGBitmapContextCreate(NULL,1,1,8,4,rgb,kCGImageAlphaPremultipliedLast);
        CGContextSetRGBFillColor(context,1,1,1,1);
        CGContextFillRect(context,CGRectMake(0,0,1,1));
        image=CFBridgingRelease(CGBitmapContextCreateImage(context));
        CGContextRelease(context);CGColorSpaceRelease(rgb);
    });
    return image;
}
static inline unsigned HReviewMask(void) {
    static unsigned mask;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *legacy=getenv("HARBOR_EMPTY_MODELS");
        if (legacy && !strcmp(legacy,"1")) {
            mask=HReviewCity | HReviewActors;
            if (!getenv("HARBOR_EMPTY_KEEP_HUD")) mask|=HReviewHUD;
        } else if (legacy && !strcmp(legacy,"city")) mask=HReviewCity;
        else if (legacy && !strcmp(legacy,"actors")) mask=HReviewActors;
        static const struct { const char *name;unsigned bit; } groups[]={
            {"city",HReviewCity},{"actors",HReviewActors},{"hud",HReviewHUD},
            {"houses",HReviewHouses},{"roads",HReviewRoads},{"ground",HReviewGround},
            {"trees",HReviewTrees},{"props",HReviewProps},{"sky",HReviewSky},{"rail",HReviewRail},
            {"cars",HReviewCars},{"people",HReviewPeople},{"motions",HReviewMotions},
            {"textures",HReviewTextures},
        };
        const char *p=getenv("HARBOR_OMIT");
        while (p && *p) {
            size_t n=strcspn(p,",");
            unsigned found=0;
            for (size_t i=0;i<sizeof(groups)/sizeof(*groups);++i)
                if (strlen(groups[i].name)==n && !strncmp(p,groups[i].name,n)) found=groups[i].bit;
            if (!found) { fprintf(stderr,"Unknown HARBOR_OMIT producer: %.*s\n",(int)n,p);abort(); }
            mask|=found;
            p+=n;
            if (*p) ++p;
        }
        if (mask & HReviewActors) mask|=HReviewCars | HReviewPeople;
    });
    return mask;
}
static inline BOOL HReviewSkip(unsigned producer) { return (HReviewMask() & producer)!=0; }
#else
static inline BOOL HReviewExperiment(const char *name) { (void)name;return NO; }
static inline id HReviewWhitePixel(void) { return nil; }
static inline BOOL HReviewSkip(unsigned producer) { (void)producer;return NO; }
#endif
