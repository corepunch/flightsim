#import "Harbor.h"

NSInteger HVehiclePanelLevel(HVehiclePanel panel, uint32_t damage) {
    if (panel == HVehiclePanelHood) return HDamageHood(damage);
    return HDamageAt(damage, (int)(15+3*panel));
}

@implementation HPanelDebris
- (void)launchPanel:(HVehiclePanel)panel node:(SCNNode *)node car:(HCar *)car chassis:(SCNNode *)chassis parent:(SCNNode *)parent {
    BOOL hood = panel == HVehiclePanelHood;
    float side = (panel == HVehiclePanelFrontLeft || panel == HVehiclePanelRearLeft) ? -1 : 1;
    float up = hood ? 4.6 : 2.8;
    float drift = HDamageAt(car.damage, HDamageLeftFront) > HDamageAt(car.damage, HDamageRightFront) ? -2.4 : 2.4;
    simd_float3 velocity = {hood ? drift : side*3.4f,up,-car.speed*.65f+(hood ? 3 : 0)};
    simd_float3 axis = hood ? (simd_float3){1,0,0} : (simd_float3){0,0,1};
    [self launchNode:node chassis:chassis parent:parent velocity:velocity
               spinAxis:axis spinAngle:hood ? 2*M_PI : side*M_PI/2];
}
@end

static VehicleDamageImpact Hits(uint32_t damage, BOOL rear) {
    int base = rear ? 9 : 0;
    return (VehicleDamageImpact){HDamageAt(damage,base),HDamageAt(damage,base+3),HDamageAt(damage,base+6)};
}

@implementation HVehicleDent {
    uint32_t _damage;
    HCarModel *_model;
    VehicleImpactStamps *_stamps;
    CGColorRef _tint;
    SCNMaterialProperty *_detail;
    id _glass;
    NSMutableDictionary *_strips;
}
- (instancetype)initWithDamage:(uint32_t)damage model:(HCarModel *)model crown:(float)crown stamps:(VehicleImpactStamps *)stamps tint:(CGColorRef)tint {
    VehicleDentProfile profile = {
        .front = Hits(damage, NO), .rear = Hits(damage, YES),
        .frontLeftDoor = HDamageAt(damage, HDamageFrontLeftDoor),
        .frontRightDoor = HDamageAt(damage, HDamageFrontRightDoor),
        .rearLeftDoor = HDamageAt(damage, HDamageRearLeftDoor),
        .rearRightDoor = HDamageAt(damage, HDamageRearRightDoor),
        .roof = HDamageRoof(damage),
        .halfWidth = model.halfSize.x, .halfLength = model.halfSize.y,
        .lift = model.lift, .hinge = model.hinge.y, .pillar = HDamagePillar(model), .crown = crown,
    };
    if (!(self = [super initWithProfile:profile])) return nil;
    _damage = damage;
    _model = model;
    _stamps = stamps;
    _tint = CGColorRetain(tint);
    _strips = [NSMutableDictionary dictionary];
    return self;
}
- (void)dealloc { CGColorRelease(_tint); }

- (id)screens {
    CGContextRef canvas = VehicleDamageCanvas(256,256);
    CGContextSetFillColorWithColor(canvas,_tint);
    CGContextFillRect(canvas,CGRectMake(0,0,256,256));
    for (int rear = 0; rear < 2; rear++) {
        VehicleDamageImpact hit = Hits(_damage,rear);
        for (int right = 0; right < 2; right++) {
            int stress = MAX(MAX(hit.middle,right ? hit.right : hit.left),2*HDamageRoof(_damage));
            VehicleDamageStamp(_stamps.crack,canvas,CGRectMake(0,128*rear,256,128),
                  fmin(1,(stress-2)/3.0),CGRectMake(128*right,128*rear,128,128),NO);
        }
    }
    id image = CFBridgingRelease(CGBitmapContextCreateImage(canvas));
    CGContextRelease(canvas);
    return image;
}
- (void)end:(CGContextRef)canvas rear:(BOOL)rear chart:(CGRect)chart {
    VehicleDamageImpact hit = Hits(_damage,rear);
    int levels[] = {hit.middle,hit.left,hit.right};
    CGFloat centers[] = {.5,rear ? .13 : .87,rear ? .87 : .13};
    for (int i = 0; i < 3; i++) {
        CGFloat width = i == 0 ? 1.18 : .78;
        CGRect rect = CGRectMake(chart.origin.x+(centers[i]-width/2)*chart.size.width,
                                 chart.origin.y+chart.size.height*.12,chart.size.width*width,chart.size.height);
        VehicleDamageStamp(_stamps.scrape,canvas,rect,levels[i]/7.0,chart,NO);
    }
}
- (SCNMaterialProperty *)panels:(CGImageRef)factory {
    CGContextRef canvas = VehicleDamageCanvas(256,512);
    for (int y = 0; y < 512; y += 256) CGContextDrawImage(canvas,CGRectMake(0,y,256,256),factory);
    for (int right = 0; right < 2; right++) {
        CGRect side = CGRectMake(0,right*256,256,96), top = CGRectMake(0,right*256+96,256,64);
        void (^mark)(int,CGRect,CGFloat,CGFloat,CGFloat,CGFloat) = ^(int level, CGRect chart, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
            VehicleDamageStamp(self->_stamps.scrape,canvas,CGRectMake(x-w/2,chart.origin.y+y-h/2,w,h),level/7.0,chart,right);
        };
        for (int rear = 0; rear < 2; rear++) {
            VehicleDamageImpact hit = Hits(_damage,rear);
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
            VehicleDamageImpact hit = Hits(_damage,YES);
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
                CGContextRef canvas = VehicleDamageCanvas(width,height);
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
