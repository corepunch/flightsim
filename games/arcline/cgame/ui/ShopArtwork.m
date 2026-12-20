#import "Shared.h"
#import "UI.h"

enum { RaceShopArtColumns = 6, RaceShopArtRows = 4 };

static UIImage *ShopArtworkAtCell(NSUInteger cell) {
    if (cell >= RaceShopArtColumns * RaceShopArtRows) return nil;
    static NSArray *cutouts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = FSURL(@"ui", @"shop-atlas", @"jpg").path;
        UIImage *atlas = path ? [UIImage imageWithContentsOfFile:path] : nil;
        CGImageRef source = atlas.CGImage;
        if (!source) return;
        size_t width = CGImageGetWidth(source) / RaceShopArtColumns;
        size_t height = CGImageGetHeight(source) / RaceShopArtRows;
        if (!width || !height) return;
        NSMutableArray *images = [NSMutableArray array];
        for (NSUInteger i = 0; i < RaceShopArtColumns * RaceShopArtRows; i++) {
            CGRect frame = CGRectMake(i % RaceShopArtColumns * width, i / RaceShopArtColumns * height,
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
