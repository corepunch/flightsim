#import <Cocoa/Cocoa.h>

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
