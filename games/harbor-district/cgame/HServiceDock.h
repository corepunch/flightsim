#pragma once
#import "Harbor.h"
// One physically fitted municipal stop. The original loop remains authoritative
// for every signal, legal speed and yield. No actors or poses are created here.
NS_ASSUME_NONNULL_BEGIN
@interface HServiceDock:NSObject
@property(nonatomic,readonly) simd_float2 destination;
@property(nonatomic,readonly) BOOL stopped,departed;
@property(nonatomic,readonly) HPatrol *original;
+ (nullable HPatrol *)branch:(HPatrol *)original bay:(NSDictionary *)bay;
- (NSInteger)sourceSegment:(NSInteger)segment;
- (float)speedLimit:(HPatrol *)path car:(HCar *)car dt:(float)dt;
- (BOOL)acceptReportBeforeStopping;
- (BOOL)rejoined:(HPatrol *)path car:(HCar *)car;
@end
NS_ASSUME_NONNULL_END
