#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LCRandom : NSObject
@property (nonatomic, readonly) uint32_t seed;
- (instancetype)initWithSeed:(uint32_t)seed;
- (float)unit;
- (float)fBetween:(float)a and:(float)b;
- (int)iBetween:(int)a and:(int)b;
- (BOOL)chance:(float)probability;
@end

NS_ASSUME_NONNULL_END
