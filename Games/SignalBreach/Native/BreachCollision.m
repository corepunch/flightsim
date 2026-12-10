#import "BreachCollision.h"
#import <math.h>

// Contact with the depot is evaluated on the fixed gameplay plane, above trim
// on the floor and below the top of the shortest solid cover.
static const float ContactHeight=.18f;

static float BreachSweep(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind) {
    BSPQuake3Collision *collision=(__bridge BSPQuake3Collision *)context;
    uint32_t mask=kind==BreachTraceMotion ? BSPContentsSolid|BSPContentsPlayerClip : BSPContentsSolid;
    simd_float3 extents={radius,0,radius};
    BSPCollisionTrace trace=[collision traceFrom:(simd_float3){from.x,ContactHeight,from.z}
                                               to:(simd_float3){to.x,ContactHeight,to.z}
                                             mins:-extents maxs:extents contents:mask];
    return trace.hit ? trace.fraction : INFINITY;
}

@implementation BreachCollision {
    BSPQuake3Collision *_collision;
}
- (instancetype)initWithBSPFile:(NSData *)file {
    if (!(self=[super init]) || !file) return nil;
    _collision=[[BSPQuake3Collision alloc] initWithFile:file scale:32];
    return _collision ? self : nil;
}
- (BreachWorld)world {
    return (BreachWorld){.context=(__bridge void *)_collision,.sweep=BreachSweep};
}
- (BSPCollisionTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius {
    const simd_float3 extent = {radius, radius, radius};
    return [_collision traceFrom:from to:to mins:-extent maxs:extent contents:BSPContentsSolid];
}
@end
