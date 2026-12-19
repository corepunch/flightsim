#import "LCPhotoRecord.h"

static LCTextureRole LCRoleNamed(NSString *name) {
    if ([name isEqualToString:@"shop"]) return LCTextureRoleShop;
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
        LCFeatureMark mark;
        mark.u0 = [item[@"u0"] floatValue];
        mark.v0 = [item[@"v0"] floatValue];
        mark.u1 = [item[@"u1"] floatValue];
        mark.v1 = [item[@"v1"] floatValue];
        mark.depth = [item[@"depth"] floatValue];
        mark.kind = LCKindNamed(item[@"kind"]);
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
    }
    return self;
}

- (instancetype)initWithRecord:(LCPhotoRecord *)record {
    return [self initWithPath:record.path role:record.role tileMeters:record.tileMeters
                         rows:record.rows features:record->_featureData];
}

+ (NSArray<LCPhotoRecord *> *)recordsInDirectory:(NSString *)path {
    NSMutableArray *records = [NSMutableArray array];
    NSString *manifestPath = [path stringByAppendingPathComponent:@"manifest.json"];
    NSData *raw = [NSData dataWithContentsOfFile:manifestPath];
    NSDictionary *manifest = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL] : nil;
    NSArray *entries = [manifest isKindOfClass:[NSDictionary class]] ? manifest[@"textures"] : nil;
    for (NSDictionary *entry in entries) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSString *file = entry[@"file"];
        LCTextureRole role = LCRoleNamed(entry[@"role"]);
        if (file.length == 0 || role == LCTextureRoleCount) continue;
        NSString *full = [path stringByAppendingPathComponent:file];
        if (![[NSFileManager defaultManager] fileExistsAtPath:full]) continue;
        int rows = [entry[@"rows"] intValue];
        float tile = [entry[@"tileMeters"] floatValue];
        NSData *features = LCFeaturesFromJSON(entry[@"features"]);
        LCPhotoRecord *record = [[self alloc] initWithPath:full role:role tileMeters:tile rows:rows features:features];
        [records addObject:record];
    }
    return records;
}

- (int)featureCount {
    return (int)(_featureData.length / sizeof(LCFeatureMark));
}

- (LCFeatureMark)featureAtIndex:(int)index {
    LCFeatureMark mark = {0, 0, 0, 0, 0, 0};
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
