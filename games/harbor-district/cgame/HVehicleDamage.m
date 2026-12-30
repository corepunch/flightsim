#import "Harbor.h"

NSInteger HVehiclePanelLevel(HVehiclePanel panel, uint32_t damage) {
    if (panel == HVehiclePanelHood) return HDamageHood(damage);
    return HDamageAt(damage, (int)(15+3*panel));
}

typedef struct { simd_float3 velocity, axis; double angle; } HPanelLaunch;

static HPanelLaunch PanelLaunch(HVehiclePanel panel, HCar *car) {
    BOOL hood = panel == HVehiclePanelHood;
    float side = (panel == HVehiclePanelFrontLeft || panel == HVehiclePanelRearLeft) ? -1 : 1;
    float up = hood ? 4.6 : 2.8;
    float drift = HDamageAt(car.damage, HDamageLeftFront) > HDamageAt(car.damage, HDamageRightFront) ? -2.4 : 2.4;
    return (HPanelLaunch){
        {hood ? drift : side*3.4f,up,-car.speed*.65f+(hood ? 3 : 0)},
        hood ? (simd_float3){1,0,0} : (simd_float3){0,0,1},
        hood ? 2*M_PI : side*M_PI/2
    };
}

@interface HMetalPanelDebris : NSObject
@property HVehicleMetalState *state;
@property HVehiclePanel panel;
@end
@implementation HMetalPanelDebris
@end

@implementation HPanelDebris
- (void)launchPanel:(HVehiclePanel)panel node:(SCNNode *)node car:(HCar *)car chassis:(SCNNode *)chassis parent:(SCNNode *)parent {
    HPanelLaunch launch = PanelLaunch(panel,car);
    [self launchNode:node chassis:chassis parent:parent velocity:launch.velocity spinAxis:launch.axis spinAngle:launch.angle];
}
- (void)launchMetalPanel:(HVehiclePanel)panel state:(HVehicleMetalState *)state car:(HCar *)car chassis:(simd_float4x4)chassis {
    HPanelLaunch launch = PanelLaunch(panel,car);
    HMetalPanelDebris *piece = [HMetalPanelDebris new];
    piece.state = [state snapshotForDebris];
    piece.panel = panel;
    [self launchPayload:piece pivot:[state detachedPivot:panel] chassis:chassis
               velocity:launch.velocity spinAxis:launch.axis spinAngle:launch.angle];
}
- (void)enumerateMetal:(void (^)(HVehicleMetalState *,HVehiclePanel,simd_float4x4,float))block {
    [self enumeratePayloads:^(HMetalPanelDebris *piece, simd_float4x4 transform, float opacity) {
        block(piece.state,piece.panel,transform,opacity);
    }];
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
    id _glass, _panels;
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
- (id)panels:(CGImageRef)factory {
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
    id map=CFBridgingRelease(CGBitmapContextCreateImage(canvas));
    CGContextRelease(canvas);
    return map;
}

- (id)metalDamageImageForSurface:(HVehicleMetalSurface)surface baseDetail:(id)detail {
    if (surface==HVehicleMetalWindow) {
        VehicleDamageImpact hit=Hits(_damage,YES);
        int stress=MAX(MAX(HDamageHood(_damage),2*HDamageRoof(_damage)),MAX(hit.middle,MAX(hit.left,hit.right)));
        if (stress<=2) return nil;
        if (!_glass) _glass=[self screens];
        return _glass;
    }
    if (!detail) return nil;
    CGImageRef image=(__bridge CGImageRef)detail;
    if (surface==HVehicleMetalBody) {
        if (!_panels) _panels=[self panels:image];
        return _panels;
    }
    if (surface!=HVehicleMetalFascia && surface!=HVehicleMetalTail) return nil;
    BOOL rear=surface==HVehicleMetalTail;
    NSString *key=rear?@"Vehicle:tail":@"Vehicle:fascia";
    if (!_strips[key]) {
        size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
        CGContextRef canvas=VehicleDamageCanvas(width,height);
        CGRect chart=CGRectMake(0,0,width,height);
        CGContextDrawImage(canvas,chart,image);
        [self end:canvas rear:rear chart:chart];
        _strips[key]=CFBridgingRelease(CGBitmapContextCreateImage(canvas));
        CGContextRelease(canvas);
    }
    return _strips[key];
}
- (NSArray<SCNMaterial *> *)materialsFor:(SCNGeometry *)source {
    NSMutableArray *materials = [NSMutableArray array];
    for (SCNMaterial *base in source.materials) {
        SCNMaterial *material = base;
        if ([source.name isEqual:@"Vehicle:body"]) {
            if (!_detail) {
                SCNMaterialProperty *factory = [base valueForKey:@"panelDetail"];
                _detail=[SCNMaterialProperty materialPropertyWithContents:[self metalDamageImageForSurface:HVehicleMetalBody baseDetail:factory.contents]];
                _detail.mipFilter=SCNFilterModeLinear;
            }
            material = [base copy];
            [material setValue:_detail forKey:@"panelDetail"];
        } else if ([source.name isEqual:@"Vehicle:window"]) {
            if ([self metalDamageImageForSurface:HVehicleMetalWindow baseDetail:nil]) {
                material = [base copy];
                material.diffuse.contents = _glass;
                material.diffuse.mipFilter = SCNFilterModeLinear;
            }
        } else if ([source.name isEqual:@"Vehicle:fascia"] || [source.name isEqual:@"Vehicle:tail"]) {
            [self metalDamageImageForSurface:[source.name isEqual:@"Vehicle:tail"]?HVehicleMetalTail:HVehicleMetalFascia baseDetail:base.diffuse.contents];
            material = [base copy];
            material.diffuse.contents = _strips[source.name];
        }
        [materials addObject:material];
    }
    return materials;
}
@end
