#import "Harbor.h"

NS_ASSUME_NONNULL_BEGIN

// One optional service owns an existing eligible through-flow driver. It
// never constructs or positions a car, or adds a new traffic/spawn budget.
@interface HDeliveryService : NSObject
@property(nonatomic,readonly,nullable) HCar *owner;
@property(nonatomic,readonly) BOOL readyToResume;
@property(nonatomic,readonly) NSInteger sourceFlow,sourceBegin,sourceRejoin,flow;
- (nullable instancetype)initWithRecord:(NSDictionary *)record city:(id<HCity>)city model:(HCarModel *)model error:(NSError * _Nullable * _Nullable)error;
- (BOOL)consider:(HCar *)car city:(id<HCity>)city path:(HPatrol *)path time:(float)time;
- (float)speedCapIn:(id<HCity>)city cars:(NSArray<HCar *> *)cars people:(NSArray<HPerson *> *)people player:(HPerson *)player playerLevel:(float)playerLevel dt:(float)dt;
- (BOOL)resumeIfReady:(HPatrol *)original time:(float)time;
@end

NS_ASSUME_NONNULL_END
