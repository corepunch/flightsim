#import "LCBuilding.h"
#include <math.h>

static LCTextureRole LCRoleNamed(NSString *name) {
    if ([name isEqualToString:@"shop"]) return LCTextureRoleShop;
    if ([name isEqualToString:@"service"]) return LCTextureRoleService;
    if ([name isEqualToString:@"shutter"]) return LCTextureRoleShutter;
    if ([name isEqualToString:@"upper"]) return LCTextureRoleUpper;
    if ([name isEqualToString:@"strip"]) return LCTextureRoleStrip;
    if ([name isEqualToString:@"office"]) return LCTextureRoleOffice;
    if ([name isEqualToString:@"industrial"]) return LCTextureRoleIndustrial;
    if ([name isEqualToString:@"ind-side"]) return LCTextureRoleIndustrialSide;
    if ([name isEqualToString:@"wall"]) return LCTextureRoleWall;
    if ([name isEqualToString:@"church"]) return LCTextureRoleChurch;
    if ([name isEqualToString:@"pub"]) return LCTextureRolePub;
    if ([name isEqualToString:@"civic"]) return LCTextureRoleCivic;
    if ([name isEqualToString:@"ad"]) return LCTextureRoleAd;
    return LCTextureRoleCount;
}

static int LCKindNamed(NSString *name) {
    if ([name isEqualToString:@"balcony"]) return LCFeatureBalcony;
    if ([name isEqualToString:@"door"]) return LCFeatureDoor;
    if ([name isEqualToString:@"marquee"]) return LCFeatureMarquee;
    if ([name isEqualToString:@"garage"]) return LCFeatureGarage;
    return LCFeatureWindow;
}

static NSData *LCFeaturesFromJSON(NSArray *items) {
    NSMutableData *data = [NSMutableData data];
    for (NSDictionary *item in items) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        LCFeatureMark mark = {0};
        mark.u0 = [item[@"u0"] floatValue];
        mark.v0 = [item[@"v0"] floatValue];
        mark.u1 = [item[@"u1"] floatValue];
        mark.v1 = [item[@"v1"] floatValue];
        mark.depth = [item[@"depth"] floatValue];
        mark.kind = LCKindNamed(item[@"kind"]);
        if (mark.kind == LCFeatureMarquee) {
            NSString *finish = item[@"finish"];
            if ([finish isEqual:@"ribbed"]) mark.finish = LCMarqueeRibbed;
            else if ([finish isEqual:@"weathered"]) mark.finish = LCMarqueeWeathered;
            else if ([finish isEqual:@"smooth"]) mark.finish = LCMarqueeSmooth;
            else [NSException raise:NSInvalidArgumentException format:@"Unknown marquee finish %@", finish];
            if (!item[@"edgeRGB"]) [NSException raise:NSInvalidArgumentException format:@"Missing marquee paint"];
            mark.edgeRGB = [item[@"edgeRGB"] unsignedIntValue];
        }
        if (mark.u1 <= mark.u0 || mark.v1 <= mark.v0 || mark.depth < 0.02f) continue;
        [data appendBytes:&mark length:sizeof(mark)];
    }
    return data;
}

@implementation LCPhotoRecord {
    NSData *_featureData;
}

- (instancetype)initWithPath:(NSString *)path
                        role:(LCTextureRole)role
                  tileMeters:(float)tileMeters
                        rows:(int)rows
                    features:(NSData *)features {
    self = [super init];
    if (self) {
        _path = [path copy];
        _name = [[path lastPathComponent] stringByDeletingPathExtension];
        _role = role;
        _tileMeters = tileMeters;
        _rows = rows < 1 ? 1 : rows;
        _featureData = features ?: [NSData data];
        _floorStrips = @[];
    }
    return self;
}

- (instancetype)initWithEntry:(NSDictionary *)entry directory:(NSString *)directory {
    NSString *file = entry[@"file"] ?: [entry[@"name"] stringByAppendingPathExtension:@"jpg"];
    LCTextureRole role = LCRoleNamed(entry[@"role"] ?: entry[@"kind"]);
    self = [self initWithPath:[directory stringByAppendingPathComponent:file] role:role
                   tileMeters:[entry[@"tileMeters"] floatValue] rows:[entry[@"rows"] intValue]
                     features:LCFeaturesFromJSON(entry[@"features"])];
    if (self && entry[@"size"]) {
        NSArray *size = entry[@"size"];
        if (![size isKindOfClass:NSArray.class] || size.count!=2)
            [NSException raise:NSInternalInconsistencyException format:@"Invalid photo raster dimensions %@",self.name];
        _rasterSize = LC2([size[0] floatValue], [size[1] floatValue]);
        NSArray *calibration=entry[@"calibrationSize"];
        if (calibration) {
            if (![calibration isKindOfClass:NSArray.class] || calibration.count!=2)
                [NSException raise:NSInternalInconsistencyException format:@"Invalid calibrated photo size %@",self.name];
            _pixelSize=LC2([calibration[0] floatValue],[calibration[1] floatValue]);
            if (!isfinite(_pixelSize.x+_pixelSize.y+_rasterSize.x+_rasterSize.y) ||
                fminf(_rasterSize.x,_rasterSize.y)<1 || fmaxf(_rasterSize.x,_rasterSize.y)>512 ||
                _pixelSize.x<_rasterSize.x || _pixelSize.y<_rasterSize.y ||
                fabsf((_pixelSize.x/_pixelSize.y)/(_rasterSize.x/_rasterSize.y)-1)>.01f)
                [NSException raise:NSInternalInconsistencyException format:@"Derived photo raster differs from calibrated source %@",self.name];
            // The authored bay grid never changes with raster density. Only
            // inward, source-safe masonry sample pixels are rescaled.
            for (NSDictionary *strip in entry[@"floorStrips"] ?: @[]) {
                NSArray *original=strip[@"masonryPx"],*raster=strip[@"masonryRasterPx"];
                if (original.count!=4 || raster.count!=4)
                    [NSException raise:NSInternalInconsistencyException format:@"Missing calibrated masonry crop %@",self.name];
                double W=_pixelSize.x,H=_pixelSize.y,w=_rasterSize.x,h=_rasterSize.y;
                double x0=ceil([original[0] doubleValue]*w/W),y0=ceil([original[1] doubleValue]*h/H);
                double x1=floor([original[2] doubleValue]*w/W),y1=floor([original[3] doubleValue]*h/H);
                if (!(x0>=0 && y0>=0 && x1<=w && y1<=h && x1-x0>=2 && y1-y0>=2) ||
                    [raster[0] doubleValue]!=x0 || [raster[1] doubleValue]!=y0 || [raster[2] doubleValue]!=x1 || [raster[3] doubleValue]!=y1)
                    [NSException raise:NSInternalInconsistencyException format:@"Invalid derived masonry crop %@",self.name];
            }
        } else _pixelSize=_rasterSize;
    }
    if (self) _floorStrips = [entry[@"floorStrips"] copy] ?: @[];
    return self;
}

- (instancetype)initWithRecord:(LCPhotoRecord *)record {
    self = [self initWithPath:record.path role:record.role tileMeters:record.tileMeters
                         rows:record.rows features:record->_featureData];
    if (self) { _pixelSize = record.pixelSize; _rasterSize = record.rasterSize; _floorStrips = record.floorStrips; }
    return self;
}

+ (NSArray<LCPhotoRecord *> *)recordsInDirectory:(NSString *)path {
    NSMutableArray *records = [NSMutableArray array];
    NSDictionary *catalog = LCArchitectureCatalog();
    for (NSString *group in @[@"facades", @"textures", @"bays", @"panels"]) {
        for (NSDictionary *entry in catalog[group]) {
            if (entry[@"columns"]) continue;
            LCPhotoRecord *record = [[self alloc] initWithEntry:entry directory:path];
            if (record.role != LCTextureRoleCount && [[NSFileManager defaultManager] fileExistsAtPath:record.path])
                [records addObject:record];
        }
    }
    return records;
}

- (int)featureCount {
    return (int)(_featureData.length / sizeof(LCFeatureMark));
}

- (LCFeatureMark)featureAtIndex:(int)index {
    LCFeatureMark mark = {0};
    if (index < 0 || index >= self.featureCount) {
        return mark;
    }
    const LCFeatureMark *marks = (const LCFeatureMark *)_featureData.bytes;
    return marks[index];
}

- (BOOL)hasFeatureKind:(LCFeatureKind)kind {
    int n = self.featureCount;
    const LCFeatureMark *marks = (const LCFeatureMark *)_featureData.bytes;
    for (int i = 0; i < n; i++) {
        if (marks[i].kind == kind) return YES;
    }
    return NO;
}

@end
