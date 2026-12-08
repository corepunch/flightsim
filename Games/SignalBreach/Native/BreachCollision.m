#import "BreachCollision.h"
#import "../../../Sources/World/BSPCollision.h"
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
- (instancetype)initWithBSPURL:(NSURL *)url {
    if (!(self=[super init]) || !url) return nil;
    NSData *file=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    _collision=[[BSPQuake3Collision alloc] initWithFile:file scale:32];
    return _collision ? self : nil;
}
- (BreachWorld)world {
    return (BreachWorld){.context=(__bridge void *)_collision,.sweep=BreachSweep};
}
@end
