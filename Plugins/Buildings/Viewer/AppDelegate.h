#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic, assign) uint32_t launchSeed;
@property (nonatomic, copy, nullable) NSString *snapshotPath;
@property (nonatomic, assign) BOOL exitAfterSnapshot;
@property (nonatomic, assign) BOOL pluginDemo;
@property (nonatomic, copy, nullable) NSString *texturesPath;
- (IBAction)regenerate:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
