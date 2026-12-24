#import "VehicleDamage.h"

static float Clamp(float x) { return fminf(1, fmaxf(0, x)); }
static simd_float3 V(SCNVector3 v) { return (simd_float3){v.x,v.y,v.z}; }
static SCNVector3 S(simd_float3 v) { return SCNVector3Make(v.x,v.y,v.z); }

// MARK: - Marks

SCNGeometrySource *VehicleDamageGlassCoordinates(const SCNVector3 *positions, const SCNVector3 *normals, NSUInteger count) {
    NSMutableData *data = [NSMutableData dataWithLength:count*sizeof(CGPoint)];
    CGPoint *uv = data.mutableBytes;
    for (int rear = 0; rear < 2; rear++) {
        simd_float3 low = {INFINITY,INFINITY,INFINITY}, high = -low;
        for (NSUInteger i = 0; i < count; i++) {
            if (fabs(normals[i].x) >= .6 || (normals[i].z > 0) != rear) continue;
            low = simd_min(low,V(positions[i]));
            high = simd_max(high,V(positions[i]));
        }
        simd_float3 size = simd_max(high-low,(simd_float3){.001,.001,.001});
        for (NSUInteger i = 0; i < count; i++) {
            if (fabs(normals[i].x) >= .6 || (normals[i].z > 0) != rear) continue;
            simd_float3 t = (V(positions[i])-low)/size;
            uv[i] = CGPointMake(t.x,(1-t.y+rear)*.5);
        }
    }
    return [SCNGeometrySource geometrySourceWithTextureCoordinates:uv count:count];
}

CGContextRef VehicleDamageCanvas(size_t width, size_t height) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL,width,height,8,4*width,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    return context;
}

@implementation VehicleImpactStamps
- (instancetype)initWithMask:(CGImageRef)mask {
    if (!(self = [super init])) return nil;
    size_t w = CGImageGetWidth(mask), h = CGImageGetHeight(mask);
    CGContextRef paint = VehicleDamageCanvas(w,h), glass = VehicleDamageCanvas(w,h);
    CGContextDrawImage(paint,CGRectMake(0,0,w,h),mask);
    uint8_t *p = CGBitmapContextGetData(paint), *g = CGBitmapContextGetData(glass);
    for (size_t i = 0; i < w*h; i++) {
        size_t k = 4*i;
        int fissure = p[k];
        float x = 2.f*(i%w)/w-1, y = 2.f*(i/w)/h-1;
        int rub = p[k+1]*.91f*Clamp((1-x*x-y*y)*2);
        int primer = 16+p[k+2]*149/255;
        for (int channel = 0; channel < 3; channel++) {
            p[k+channel] = primer*rub/255;
            g[k+channel] = 225*fissure/255;
        }
        p[k+3] = rub;
        g[k+3] = fissure;
    }
    _scrape = CGBitmapContextCreateImage(paint);
    _crack = CGBitmapContextCreateImage(glass);
    CGContextRelease(paint);
    CGContextRelease(glass);
    return self;
}
- (void)dealloc {
    CGImageRelease(_scrape);
    CGImageRelease(_crack);
}
@end

void VehicleDamageStamp(CGImageRef image, CGContextRef canvas, CGRect rect, CGFloat opacity, CGRect clip, BOOL reverse) {
    if (opacity <= 0) return;
    CGFloat height = CGBitmapContextGetHeight(canvas);
    clip.origin.y = height-CGRectGetMaxY(clip);
    rect.origin.y = height-CGRectGetMaxY(rect);
    CGContextSaveGState(canvas);
    CGContextClipToRect(canvas,clip);
    CGContextSetAlpha(canvas,opacity);
    CGContextSetInterpolationQuality(canvas,kCGInterpolationNone);
    if (reverse) {
        CGContextTranslateCTM(canvas,0,2*CGRectGetMidY(rect));
        CGContextScaleCTM(canvas,1,-1);
    }
    CGContextDrawImage(canvas,rect,image);
    CGContextRestoreGState(canvas);
}

// MARK: - Debris

@interface VehiclePanelPiece : NSObject
@property SCNNode *node;
@property simd_float3 origin, velocity;
@property simd_quatf road;
@property simd_float3 spinAxis;
@property double spinAngle;
@property float flight, age;
- (BOOL)advance:(float)dt;
@end

@implementation VehiclePanelPiece
- (BOOL)advance:(float)dt {
    _age += dt;
    if (_age >= 4) {
        [_node removeFromParentNode];
        return NO;
    }
    float t = fminf(_age,_flight), slide = fminf(.5,_age-t);
    simd_float3 shift = _velocity*(t+slide*(1-slide));
    shift.y = _velocity.y*t-4.905f*t*t;
    _node.simdPosition = _origin+simd_act(_road,shift);
    float angle = _flight > 0 ? t/_flight*_spinAngle : 0;
    _node.simdOrientation = simd_mul(_road,simd_quaternion(angle,_spinAxis));
    _node.opacity = fminf(1,(4-_age)*2);
    return YES;
}
@end

@implementation VehiclePanelDebris {
    NSMutableArray<VehiclePanelPiece *> *_pieces;
}
- (instancetype)init {
    if ((self = [super init])) _pieces = [NSMutableArray array];
    return self;
}
- (void)launchNode:(SCNNode *)node chassis:(SCNNode *)chassis parent:(SCNNode *)parent
          velocity:(simd_float3)velocity spinAxis:(simd_float3)axis spinAngle:(double)angle {
    VehiclePanelPiece *piece = [VehiclePanelPiece new];
    piece.node = node;
    piece.spinAxis = axis;
    piece.spinAngle = angle;
    piece.origin = [chassis simdConvertPosition:node.simdPosition toNode:parent];
    piece.road = chassis.simdOrientation;
    float height = fmaxf(0,simd_act(simd_inverse(piece.road),piece.origin-chassis.simdPosition).y-.12);
    float up = velocity.y;
    piece.flight = (up+sqrtf(up*up+19.62f*height))/9.81f;
    piece.velocity = velocity;
    [parent addChildNode:node];
    [piece advance:0];
    [_pieces addObject:piece];
}
- (void)update:(float)dt {
    for (NSUInteger i = _pieces.count; i > 0; i--) {
        if (![_pieces[i-1] advance:dt]) [_pieces removeObjectAtIndex:i-1];
    }
}
@end

// MARK: - Deformation

@implementation VehicleDent {
    VehicleDentProfile _profile;
}
- (instancetype)initWithProfile:(VehicleDentProfile)profile {
    if ((self = [super init])) _profile = profile;
    return self;
}
static float DoorDent(float z, float center, int level) {
    float distance = (z-center)/.98f;
    return level*fmaxf(0,1-distance*distance)/7;
}
- (simd_float3)point:(simd_float3)p {
    BOOL front = p.z < 0, left = p.x < 0;
    float width = _profile.halfWidth;
    float side = fminf(1,fabsf(p.x)/width);
    VehicleDamageImpact hit = front ? _profile.front : _profile.rear;
    float across = Clamp(.5f+.5f*p.x/width);
    float wing = hit.left*(1-across)+hit.right*across;
    float crush = fmaxf(hit.middle*(1-.25f*side),wing)/7;
    float depth = _profile.halfLength-fabsf(p.z);
    float t = Clamp(1-depth/1.35f), deck = Clamp((p.y-_profile.lift-.43f)*2.5f);
    float fold = fmaxf(0,1-fabsf(depth-.56f)/.55f);
    float lift = crush*(.29f*fold*deck-.13f*t);
    float shorten = crush*t*t*(front ? .46f : -.39f);
    float pillar = _profile.pillar;
    int door = left ? _profile.frontLeftDoor : _profile.frontRightDoor;
    int rear = left ? _profile.rearLeftDoor : _profile.rearRightDoor;
    float belt = fmaxf(0,1-fabsf(p.y-_profile.lift-.76f)*1.15f);
    float push = fmaxf(DoorDent(p.z,(_profile.hinge+pillar)*.5f,door),DoorDent(p.z,pillar+.54f,rear));
    float inset = side*side*belt*(.32f*push+.18f*t*(left ? hit.left : hit.right)/7);
    float header = Clamp(1-(_profile.crown-p.y)/.42f);
    float collapse = .075f*_profile.roof*header*(1-.44f*side);
    return p+(simd_float3){left ? inset : -inset,lift-collapse,shorten};
}
- (SCNGeometry *)bend:(SCNGeometry *)source positions:(NSArray<NSNumber *> *)positions normals:(NSArray<NSNumber *> *)normals {
    NSUInteger count = positions.count/3;
    NSMutableData *vertices = [NSMutableData dataWithLength:count*sizeof(SCNVector3)];
    NSMutableData *directions = [NSMutableData dataWithLength:vertices.length];
    SCNVector3 *v = vertices.mutableBytes, *d = directions.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger j = 3*i;
        simd_float3 p = {positions[j].floatValue,positions[j+1].floatValue,positions[j+2].floatValue};
        simd_float3 n = {normals[j].floatValue,normals[j+1].floatValue,normals[j+2].floatValue};
        simd_float3 q = [self point:p];
        simd_float3 x = [self point:p+(simd_float3){.005,0,0}]-q;
        simd_float3 y = [self point:p+(simd_float3){0,.005,0}]-q;
        simd_float3 z = [self point:p+(simd_float3){0,0,.005}]-q;
        simd_float3 normal = simd_cross(y,z)*n.x+simd_cross(z,x)*n.y+simd_cross(x,y)*n.z;
        v[i] = S(q);
        d[i] = S(simd_length_squared(normal)>1e-16f ? simd_normalize(normal) : n);
    }
    NSMutableArray *sources = [NSMutableArray array];
    for (SCNGeometrySource *s in source.geometrySources) {
        if (![s.semantic isEqual:SCNGeometrySourceSemanticVertex] && ![s.semantic isEqual:SCNGeometrySourceSemanticNormal]) [sources addObject:s];
    }
    [sources addObject:[SCNGeometrySource geometrySourceWithVertices:v count:count]];
    [sources addObject:[SCNGeometrySource geometrySourceWithNormals:d count:count]];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:source.geometryElements];
    geometry.name = source.name;
    return geometry;
}
@end
