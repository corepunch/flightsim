#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct CarInput CarInput;

// MARK: - RaceControls
// Reads both the system touch controller and paired extended gamepads.
@interface RaceControls : NSObject
@property(nonatomic, readonly, copy) NSString *instruction;
@property(nonatomic, readonly) BOOL menuPressed, hasGamepad;
@property(nonatomic, readonly) CarInput input;
- (void)setActive:(BOOL)active;
@end

NS_ASSUME_NONNULL_END
