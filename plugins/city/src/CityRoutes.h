#pragma once
#import "../native/CityNative.h"
#import "CityData.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - Signals

typedef struct { NSInteger stages; float offset, clearance; } LCSignalCycle;
typedef NS_ENUM(NSInteger, LCSignalAspect) { LCSignalRed, LCSignalAmber, LCSignalGreen, LCSignalWalk };
LCSignalAspect LCSignalAspectAt(LCSignalCycle cycle, NSInteger stage, float time);
float LCSignalPeriod(LCSignalCycle cycle);
float LCSignalLimit(LCSignalCycle cycle, NSInteger stage, float stop, float front, float speed, float time);

// MARK: - Routes

@interface LCCityNavigation : NSObject <HNavigation>
- (nullable instancetype)initWithJSON:(id)json limit:(simd_float2)limit error:(NSError **)error;
@end

@interface LCCityRoutes : NSObject
@property(nonatomic, readonly) NSArray<NSArray<NSValue *> *> *flows, *walks;
@property(nonatomic,readonly,nullable) id<HNavigation> navigation;
@property(nonatomic, readonly, nullable) NSDictionary *pedestrianNetwork;
@property(nonatomic, readonly) NSInteger throughCount;
@property(nonatomic, readonly, nullable) NSDictionary *vehicleTrips;
// Pre-fit optional curb geometry on existing directed ground flows; never a spawn.
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *serviceBays;
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *busServices;
@property(nonatomic, readonly, nullable) NSDictionary *yardService;
@property(nonatomic, readonly) NSArray<NSDictionary *> *signals;
@property(nonatomic, readonly) NSArray<NSValue *> *parked;
@property(nonatomic, readonly, nullable) NSArray<NSString *> *parkedModels;
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *fittedParking;
- (nullable instancetype)initWithDirectory:(NSURL *)directory limit:(simd_float2)limit error:(NSError **)error;
- (float)speed:(NSInteger)flow;
- (float)spacing:(NSInteger)flow;
- (nullable NSArray<NSNumber *> *)spawns:(NSInteger)flow;
@property(nonatomic, readonly) BOOL hasGradeTraffic;
- (nullable NSData *)heights:(NSInteger)flow;
- (nullable NSData *)speedProfile:(NSInteger)flow;
- (nullable NSIndexSet *)yieldSegments:(NSInteger)flow;
- (nullable NSData *)yieldScopes:(NSInteger)flow; // packed LCYieldScope array
- (nullable id<HSignal>)crossing:(NSInteger)walk;
- (LCSignalCycle)cycle:(NSInteger)signal;
- (float)forecastTravelForFlow:(NSInteger)flow fromStation:(float)at distance:(float)distance frontLead:(float)lead cruise:(float)cruise time:(float)time;
- (nullable NSNumber *)limitForFlow:(NSInteger)flow segment:(NSInteger)segment frontOffset:(float)offset speed:(float)speed time:(float)time;
@end

// MARK: - Traffic rules

typedef struct {
    simd_float2 center, tangent;
    float halfWidth;
    int8_t direction;
    uint8_t limit, lanes;
    BOOL restricted;
    uint16_t nameIndex;
    float level; // NAN in legacy TRF2 samples
} LCTrafficSample;
static inline BOOL LCTrafficWrongWay(LCTrafficSample sample, simd_float2 velocity) {
    return sample.direction*simd_dot(velocity,sample.tangent)<-1;
}
@interface LCTrafficRules : NSObject
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (BOOL)roadAt:(simd_float2)point heading:(simd_float2)heading sample:(LCTrafficSample *)sample;
- (BOOL)roadAt:(simd_float2)point heading:(simd_float2)heading level:(float)level sample:(LCTrafficSample *)sample;
- (NSString *)nameForSample:(LCTrafficSample)sample;
@end

NS_ASSUME_NONNULL_END
