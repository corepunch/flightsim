#import "Harbor.h"

static float Clamp(float x) { return fminf(1, fmaxf(0, x)); }
static simd_float3 V(SCNVector3 v) { return (simd_float3){v.x,v.y,v.z}; }
static SCNVector3 S(simd_float3 v) { return SCNVector3Make(v.x,v.y,v.z); }

NSInteger HVehiclePanelLevel(HVehiclePanel panel, uint32_t damage) {
    if (panel == HVehiclePanelHood) return HDamageHood(damage);
    return HDamageAt(damage, (int)(15+3*panel));
}

SCNGeometrySource *HVehicleGlassCoordinates(const SCNVector3 *positions, const SCNVector3 *normals, NSUInteger count) {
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

CGContextRef HVehicleCanvas(size_t width, size_t height) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL,width,height,8,4*width,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    return context;
}

@implementation HImpactStamps
- (instancetype)initWithMask:(CGImageRef)mask {
    if (!(self = [super init])) return nil;
    size_t w = CGImageGetWidth(mask), h = CGImageGetHeight(mask);
    CGContextRef paint = HVehicleCanvas(w,h), glass = HVehicleCanvas(w,h);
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

@interface HPanelPiece : NSObject
@property SCNNode *node;
@property simd_float3 origin, velocity;
@property simd_quatf road;
@property BOOL hood;
@property float side, flight, age;
- (BOOL)advance:(float)dt;
@end

@implementation HPanelPiece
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
    float angle = t/_flight*(_hood ? 2*M_PI : _side*M_PI/2);
    simd_float3 axis = _hood ? (simd_float3){1,0,0} : (simd_float3){0,0,1};
    _node.simdOrientation = simd_mul(_road,simd_quaternion(angle,axis));
    _node.opacity = fminf(1,(4-_age)*2);
    return YES;
}
@end

@implementation HPanelDebris {
    NSMutableArray<HPanelPiece *> *_pieces;
}
- (instancetype)init {
    if ((self = [super init])) _pieces = [NSMutableArray array];
    return self;
}
- (void)launchPanel:(HVehiclePanel)panel node:(SCNNode *)node car:(HCar *)car chassis:(SCNNode *)chassis parent:(SCNNode *)parent {
    HPanelPiece *piece = [HPanelPiece new];
    piece.node = node;
    piece.hood = panel == HVehiclePanelHood;
    piece.side = (panel == HVehiclePanelFrontLeft || panel == HVehiclePanelRearLeft) ? -1 : 1;
    piece.origin = [chassis simdConvertPosition:node.simdPosition toNode:parent];
    piece.road = chassis.simdOrientation;
    float height = fmaxf(0,simd_act(simd_inverse(piece.road),piece.origin-chassis.simdPosition).y-.12);
    float up = piece.hood ? 4.6 : 2.8;
    piece.flight = (up+sqrtf(up*up+19.62f*height))/9.81f;
    float drift = HDamageAt(car.damage,3) > HDamageAt(car.damage,6) ? -2.4 : 2.4;
    piece.velocity = (simd_float3){piece.hood ? drift : piece.side*3.4f,up,-car.speed*.65f+(piece.hood ? 3 : 0)};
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

static void Stamp(CGImageRef image, CGContextRef canvas, CGRect rect, CGFloat opacity, CGRect clip, BOOL reverse) {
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

typedef struct { int middle, left, right; } HImpactHits;
static HImpactHits Hits(uint32_t damage, BOOL rear) {
    int base = rear ? 9 : 0;
    return (HImpactHits){HDamageAt(damage,base),HDamageAt(damage,base+3),HDamageAt(damage,base+6)};
}

@implementation HVehicleDent {
    uint32_t _damage;
    HCarModel *_model;
    float _crown;
    HImpactStamps *_stamps;
    CGColorRef _tint;
    SCNMaterialProperty *_detail;
    id _glass;
    NSMutableDictionary *_strips;
}
- (instancetype)initWithDamage:(uint32_t)damage model:(HCarModel *)model crown:(float)crown stamps:(HImpactStamps *)stamps tint:(CGColorRef)tint {
    if (!(self = [super init])) return nil;
    _damage = damage;
    _model = model;
    _crown = crown;
    _stamps = stamps;
    _tint = CGColorRetain(tint);
    _strips = [NSMutableDictionary dictionary];
    return self;
}
- (void)dealloc { CGColorRelease(_tint); }

static float DoorDent(float z, float center, int level) {
    float distance = (z-center)/.98f;
    return level*fmaxf(0,1-distance*distance)/7;
}
- (simd_float3)point:(simd_float3)p {
    BOOL front = p.z < 0, left = p.x < 0;
    float width = _model.halfSize.x;
    float side = fminf(1,fabsf(p.x)/width);
    HImpactHits hit = Hits(_damage,!front);
    float across = Clamp(.5f+.5f*p.x/width);
    float wing = hit.left*(1-across)+hit.right*across;
    float crush = fmaxf(hit.middle*(1-.25f*side),wing)/7;
    float depth = _model.halfSize.y-fabsf(p.z);
    float t = Clamp(1-depth/1.35f), deck = Clamp((p.y-_model.lift-.43f)*2.5f);
    float fold = fmaxf(0,1-fabsf(depth-.56f)/.55f);
    float lift = crush*(.29f*fold*deck-.13f*t);
    float shorten = crush*t*t*(front ? .46f : -.39f);
    float pillar = HDamagePillar(_model);
    int door = HDamageAt(_damage,left ? 18 : 21), rear = HDamageAt(_damage,left ? 24 : 27);
    float belt = fmaxf(0,1-fabsf(p.y-_model.lift-.76f)*1.15f);
    float push = fmaxf(DoorDent(p.z,(_model.hinge.y+pillar)*.5f,door),DoorDent(p.z,pillar+.54f,rear));
    float inset = side*side*belt*(.32f*push+.18f*t*(left ? hit.left : hit.right)/7);
    float header = Clamp(1-(_crown-p.y)/.42f);
    float collapse = .075f*HDamageRoof(_damage)*header*(1-.44f*side);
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
- (id)screens {
    CGContextRef canvas = HVehicleCanvas(256,256);
    CGContextSetFillColorWithColor(canvas,_tint);
    CGContextFillRect(canvas,CGRectMake(0,0,256,256));
    for (int rear = 0; rear < 2; rear++) {
        HImpactHits hit = Hits(_damage,rear);
        for (int right = 0; right < 2; right++) {
            int stress = MAX(MAX(hit.middle,right ? hit.right : hit.left),2*HDamageRoof(_damage));
            Stamp(_stamps.crack,canvas,CGRectMake(0,128*rear,256,128),
                  fmin(1,(stress-2)/3.0),CGRectMake(128*right,128*rear,128,128),NO);
        }
    }
    id image = CFBridgingRelease(CGBitmapContextCreateImage(canvas));
    CGContextRelease(canvas);
    return image;
}
- (void)end:(CGContextRef)canvas rear:(BOOL)rear chart:(CGRect)chart {
    HImpactHits hit = Hits(_damage,rear);
    int levels[] = {hit.middle,hit.left,hit.right};
    CGFloat centers[] = {.5,rear ? .13 : .87,rear ? .87 : .13};
    for (int i = 0; i < 3; i++) {
        CGFloat width = i == 0 ? 1.18 : .78;
        CGRect rect = CGRectMake(chart.origin.x+(centers[i]-width/2)*chart.size.width,
                                 chart.origin.y+chart.size.height*.12,chart.size.width*width,chart.size.height);
        Stamp(_stamps.scrape,canvas,rect,levels[i]/7.0,chart,NO);
    }
}
- (SCNMaterialProperty *)panels:(CGImageRef)factory {
    CGContextRef canvas = HVehicleCanvas(256,512);
    for (int y = 0; y < 512; y += 256) CGContextDrawImage(canvas,CGRectMake(0,y,256,256),factory);
    for (int right = 0; right < 2; right++) {
        CGRect side = CGRectMake(0,right*256,256,96), top = CGRectMake(0,right*256+96,256,64);
        void (^mark)(int,CGRect,CGFloat,CGFloat,CGFloat,CGFloat) = ^(int level, CGRect chart, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
            Stamp(self->_stamps.scrape,canvas,CGRectMake(x-w/2,chart.origin.y+y-h/2,w,h),level/7.0,chart,right);
        };
        for (int rear = 0; rear < 2; rear++) {
            HImpactHits hit = Hits(_damage,rear);
            int corner = right ? hit.right : hit.left;
            mark(MAX(corner,hit.middle/2),side,rear ? 240 : 16,65,68,46);
            mark(hit.middle,top,rear ? 231 : 25,2,76,122);
            mark(corner,top,rear ? 236 : 20,52,68,76);
            int door = HDamageAt(_damage,18+6*rear+3*right);
            float z = HDamagePillar(_model)+(rear ? .54f : -.54f);
            mark(door,side,128+126*z/_model.halfSize.y,61,82,52);
        }
        mark(2*HDamageRoof(_damage),top,128,2,118,132);
    }
    [self end:canvas rear:NO chart:CGRectMake(0,160,128,96)];
    [self end:canvas rear:YES chart:CGRectMake(128,160,128,96)];
    SCNMaterialProperty *map = [SCNMaterialProperty materialPropertyWithContents:CFBridgingRelease(CGBitmapContextCreateImage(canvas))];
    map.mipFilter = SCNFilterModeLinear;
    CGContextRelease(canvas);
    return map;
}
- (NSArray<SCNMaterial *> *)materialsFor:(SCNGeometry *)source {
    NSMutableArray *materials = [NSMutableArray array];
    for (SCNMaterial *base in source.materials) {
        SCNMaterial *material = base;
        if ([source.name isEqual:@"Vehicle:body"]) {
            if (!_detail) {
                SCNMaterialProperty *factory = [base valueForKey:@"panelDetail"];
                _detail = [self panels:(__bridge CGImageRef)factory.contents];
            }
            material = [base copy];
            [material setValue:_detail forKey:@"panelDetail"];
        } else if ([source.name isEqual:@"Vehicle:window"]) {
            HImpactHits hit = Hits(_damage,YES);
            int stress = MAX(MAX(HDamageHood(_damage),2*HDamageRoof(_damage)),MAX(hit.middle,MAX(hit.left,hit.right)));
            if (stress > 2) {
                if (!_glass) _glass = [self screens];
                material = [base copy];
                material.diffuse.contents = _glass;
                material.diffuse.mipFilter = SCNFilterModeLinear;
            }
        } else if ([source.name isEqual:@"Vehicle:fascia"] || [source.name isEqual:@"Vehicle:tail"]) {
            if (!_strips[source.name]) {
                CGImageRef original = (__bridge CGImageRef)base.diffuse.contents;
                size_t width = CGImageGetWidth(original), height = CGImageGetHeight(original);
                CGContextRef canvas = HVehicleCanvas(width,height);
                CGRect chart = CGRectMake(0,0,width,height);
                CGContextDrawImage(canvas,chart,original);
                [self end:canvas rear:[source.name isEqual:@"Vehicle:tail"] chart:chart];
                _strips[source.name] = CFBridgingRelease(CGBitmapContextCreateImage(canvas));
                CGContextRelease(canvas);
            }
            material = [base copy];
            material.diffuse.contents = _strips[source.name];
        }
        [materials addObject:material];
    }
    return materials;
}
@end
