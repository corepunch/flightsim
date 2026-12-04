#import "UI.h"

enum { ShopArtColumns = 6, ShopArtRows = 4 };

static UIImage *ShopArtworkAtCell(NSUInteger cell) {
    if (cell >= ShopArtColumns * ShopArtRows) return nil;
    static NSArray *cutouts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle pathForResource:@"shop-atlas"
                                                       ofType:@"png"
                                                  inDirectory:@"UI"];
        UIImage *atlas = path ? [UIImage imageWithContentsOfFile:path] : nil;
        CGImageRef source = atlas.CGImage;
        if (!source) return;
        size_t width = CGImageGetWidth(source) / ShopArtColumns;
        size_t height = CGImageGetHeight(source) / ShopArtRows;
        if (!width || !height) return;
        NSMutableArray *images = [NSMutableArray array];
        for (NSUInteger i = 0; i < ShopArtColumns * ShopArtRows; i++) {
            CGRect frame = CGRectMake(i % ShopArtColumns * width, i / ShopArtColumns * height,
                                      width, height);
            CGImageRef cutout = CGImageCreateWithImageInRect(source, frame);
            [images addObject:cutout ? [UIImage imageWithCGImage:cutout] : NSNull.null];
            if (cutout) CGImageRelease(cutout);
        }
        cutouts = [images copy];
    });
    id image = cutouts[cell];
    return image == NSNull.null ? nil : image;
}

UIImage *ShopPartArtwork(CarPart part) {
    // Identify artwork by the same stable identifiers as saved builds.
    NSArray<NSString *> *parts = @[
        @"sprint", @"vector", @"atlas", @"needle", @"plow", @"fork",
        @"cutTail", @"flightDeck", @"twinTail", @"pulse", @"twinJet", @"reactor",
        @"slick", @"aero", @"wideTrack", @"blade", @"divePlanes", @"bridge", @"doubleDeck"
    ];
    return ShopArtworkAtCell([parts indexOfObject:CarPartString(part)]);
}

UIImage *ShopUpgradeArtwork(UpgradeKind kind) {
    switch (kind) {
        case UpgradeKindDrive: return ShopArtworkAtCell(19);
        case UpgradeKindCore: return ShopArtworkAtCell(20);
        case UpgradeKindGrip: return ShopArtworkAtCell(21);
        case UpgradeKindPlating: return ShopArtworkAtCell(22);
    }
    return nil;
}
