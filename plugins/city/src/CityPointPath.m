#import "../native/CityNative.h"

@implementation HRoutePointPath {
    NSData *_pointStorage;
    NSRange _pointRange;
}
- (instancetype)initWithPointData:(NSData *)data {
    return [self initWithPointStorage:data range:NSMakeRange(0,data.length/sizeof(HRoutePoint))];
}
- (instancetype)initWithPointStorage:(NSData *)storage range:(NSRange)range {
    if (!storage || storage.length%sizeof(HRoutePoint)) return nil;
    NSUInteger count=storage.length/sizeof(HRoutePoint);
    if (range.location>count || range.length>count-range.location) return nil;
    if ((self=[super init])) { _pointStorage=[storage copy];_pointRange=range; }
    return self;
}
- (NSData *)pointStorage { return _pointStorage; }
- (NSRange)pointRange { return _pointRange; }
- (NSUInteger)count { return _pointRange.length; }
- (simd_float2)pointAtIndex:(NSUInteger)index {
    if (index>=self.count) [NSException raise:NSRangeException format:@"Route point %lu beyond %lu",(unsigned long)index,(unsigned long)self.count];
    HRoutePoint p;memcpy(&p,(const uint8_t *)_pointStorage.bytes+(_pointRange.location+index)*sizeof(p),sizeof(p));
    return (simd_float2){p.x,p.y};
}
// NSArray's immutable primitive methods. This bridge allocates only when a
// compatibility caller requests an actual NSValue, never during typed reads.
- (NSValue *)objectAtIndex:(NSUInteger)index { return HBox([self pointAtIndex:index]); }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSArray<NSValue *> *)boxedPoints {
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:self.count];
    for (NSUInteger i=0;i<self.count;++i) [result addObject:HBox([self pointAtIndex:i])];
    return [result copy];
}
@end
