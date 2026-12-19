#import "BreachCollision.h"
#import <math.h>

// Contact with the depot is evaluated on the fixed gameplay plane, above trim
// on the floor and below the top of the shortest solid cover.
static const float ContactHeight=.18f;

static float BreachSweep(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind) {
    id<WorldCollisionV1> collision=(__bridge id<WorldCollisionV1>)context;
    WorldTracePurpose purpose=kind==BreachTraceMotion ? WorldTraceMovement : WorldTraceSolid;
    simd_float3 extents={radius,0,radius};
    WorldTrace trace=[collision traceFrom:(simd_float3){from.x,ContactHeight,from.z}
                                               to:(simd_float3){to.x,ContactHeight,to.z}
                                             mins:-extents maxs:extents purpose:purpose];
    return trace.hit ? trace.fraction : INFINITY;
}

@implementation BreachCollision {
    id<WorldCollisionV1> _collision;
}
- (instancetype)initWithCollision:(id<WorldCollisionV1>)collision {
    if (!(self=[super init]) || !collision) return nil;
    _collision=collision;
    return self;
}
- (BreachWorld)world {
    return (BreachWorld){.context=(__bridge void *)_collision,.sweep=BreachSweep};
}
- (WorldTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius {
    const simd_float3 extent = {radius, radius, radius};
    return [_collision traceFrom:from to:to mins:-extent maxs:extent purpose:WorldTraceSolid];
}
@end
