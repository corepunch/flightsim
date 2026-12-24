#pragma once
#import <Cocoa/Cocoa.h>
#import "../scene-kit/LCScene.h"

// MARK: - AppDelegate

NS_ASSUME_NONNULL_BEGIN

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic, assign) uint32_t launchSeed;
@property (nonatomic, copy, nullable) NSString *snapshotPath;
@property (nonatomic, assign) BOOL exitAfterSnapshot;
@property (nonatomic, assign) BOOL pluginDemo;
@property (nonatomic, assign) BOOL districtDemo;
@property (nonatomic, assign) float districtWidth;
@property (nonatomic, assign) int districtFloors;
@property (nonatomic, assign) float districtHeight;
@property (nonatomic, copy, nullable) NSString *districtStyle;
@property (nonatomic, copy, nullable) NSString *districtUse;
@property (nonatomic, assign) BOOL districtSide;
@property (nonatomic, assign) BOOL rowDemo;
@property (nonatomic, copy, nullable) NSString *modelPath;
@property (nonatomic, copy, nullable) NSString *texturesPath;
- (IBAction)regenerate:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END

// MARK: - LCStreetRow

@class LCTextureCatalog;
@class LCPalette;

NS_ASSUME_NONNULL_BEGIN

@interface LCStreetRow : NSObject
@property (nonatomic, readonly) SCNNode *root;
@property (nonatomic, readonly) uint32_t seed;
@property (nonatomic, readonly, copy) NSString *summary;
@property (nonatomic, readonly) SCNVector3 lookTarget;

+ (instancetype)rowWithSeed:(uint32_t)seed
                    catalog:(LCTextureCatalog *)catalog
                    palette:(LCPalette *)palette;
- (void)placeCamera:(SCNNode *)camera aspect:(CGFloat)aspect;
@end

NS_ASSUME_NONNULL_END

// MARK: - LCStudioPanel

NS_ASSUME_NONNULL_BEGIN

@class LCStudioPanel;

/// The inspector reports a user edit. Framing is for a new identity (a committed
/// seed), not for a drag of width, floors or storey.
@protocol LCStudioPanelDelegate <NSObject>
- (void)studioPanel:(LCStudioPanel *)panel changedWithFraming:(BOOL)frame;
@end

/// Knobs for one surveyed wall. Style and use names match LCDistrictPlan.
@interface LCStudioPanel : NSVisualEffectView
@property (nonatomic, weak, nullable) id<LCStudioPanelDelegate> delegate;
@property (nonatomic, readonly, copy) NSString *styleName;
@property (nonatomic, readonly, copy) NSString *useName;
@property (nonatomic, readonly) BOOL returnWall;
@property (nonatomic, readonly) float widthMeters;
@property (nonatomic, readonly) int floorCount;
@property (nonatomic, readonly) float storeyHeight;
@property (nonatomic, readonly) uint32_t seedValue;
@property (nonatomic, readonly) BOOL presentsRow;
@property (nonatomic, readonly) int rowCount;
@property (nonatomic, readonly) float gapMeters;

+ (NSArray<NSString *> *)styleNames;
+ (NSArray<NSString *> *)useNames;
+ (NSString *)displayNameForKey:(NSString *)name;

- (void)applyStyle:(NSString *)style
               use:(NSString *)use
        returnWall:(BOOL)returnWall
             width:(float)width
            floors:(int)floors
            storey:(float)storey
              seed:(uint32_t)seed
       presentsRow:(BOOL)presentsRow
          rowCount:(int)rowCount
               gap:(float)gap;

- (void)setSeedValue:(uint32_t)seed;
- (void)setPresentsRow:(BOOL)presentsRow;
- (void)setPlateCaption:(nullable NSString *)caption failed:(BOOL)failed;
@end

NS_ASSUME_NONNULL_END
