#pragma once
#import "City.h"

NS_ASSUME_NONNULL_BEGIN
@class LCRailWalkway;

// Collision geometry is owned by a survey, not by each Objective-C solid.
// A view is borrowed for the duration of a query. Its pointers may move while
// the survey is being built; after seal they remain stable for the store's life.
typedef struct {
    const simd_float2 *points;
    const uint32_t * _Nullable loopEnds; // nil for a single loop, whose end is pointCount
    uint32_t pointCount, loopCount;
} LCSolidPolygonView;
typedef struct { uint32_t firstPoint, pointCount, firstEnd, loopCount; } LCSolidSlice;
static inline uint32_t LCSolidLoopEnd(LCSolidPolygonView polygon, uint32_t loop) {
    return polygon.loopEnds ? polygon.loopEnds[loop] : polygon.pointCount;
}

@interface LCSolidPointStore : NSObject
@property(nonatomic, readonly) uint32_t pointCount, loopEndCount;
@property(nonatomic, readonly) NSUInteger logicalBytes, allocatedBytes;
@property(nonatomic, readonly, getter=isSealed) BOOL sealed;
/// Prevent further appends before publishing the immutable survey. Fails if
/// an allocation/size bound failed during construction; shrinking is optional.
- (BOOL)seal;
- (LCSolidPolygonView)view:(LCSolidSlice)slice;
@end
BOOL LCSolidRecordBlocks(LCSolidPointStore *store,LCSolidSlice slice,simd_float2 low,simd_float2 high,
                         simd_float2 point,float radius);

@interface LCCitySolid (PackedGeometry)
@property(nonatomic, readonly) LCSolidPointStore *pointStore;
@property(nonatomic, readonly) LCSolidPolygonView polygon;
@property(nonatomic, nullable) LCRailWalkway *walkway;
/// Caller-owned input arrays, copied once into the survey's typed buffers.
/// Range ends are relative to this polygon, not the global point table.
- (nullable instancetype)initWithStore:(LCSolidPointStore *)store points:(const simd_float2 *)points
                                count:(NSUInteger)count ends:(const NSUInteger *)ends loopCount:(NSUInteger)loops
                               bottom:(float)bottom top:(float)top;
/// A compatibility object view over already-owned immutable packed geometry.
- (nullable instancetype)initWithStore:(LCSolidPointStore *)store slice:(LCSolidSlice)slice
                                   low:(simd_float2)low high:(simd_float2)high
                                 bottom:(float)bottom top:(float)top walkway:(nullable LCRailWalkway *)walkway;
@property(nonatomic, readonly) LCSolidSlice slice;
@end

@interface LCCityMap (PackedSolids)
/// Shared immutable geometry owner, also retained by any escaped solid.
@property(nonatomic, readonly) LCSolidPointStore *solidPointStore;
@end
NS_ASSUME_NONNULL_END
