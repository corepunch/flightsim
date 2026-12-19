#import <ImageIO/ImageIO.h>
#import "LCTextureCatalog.h"
#import "LCRandom.h"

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

@interface LCTexture ()
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) LCTextureRole role;
@property (nonatomic, readwrite) float tileMeters;
@property (nonatomic, readwrite) float aspect;
@property (nonatomic, readwrite) int rows;
@property (nonatomic, readwrite, copy) LCColor *averageColor;
@property (nonatomic, readwrite, strong) SCNMaterial *material;
@end

@implementation LCTexture {
    NSString *_path;
    BOOL _loaded;
    NSData *_featureData;
    float _imageAspect;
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
        _imageAspect = 1.f;
        _aspect = 1.f;
        _averageColor = [LCColor colorWithRed:0.55 green:0.52 blue:0.48 alpha:1];
        _featureData = features ?: [NSData data];
    }
    return self;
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

- (SCNMaterial *)flatColor:(LCColor *)color {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelLambert;
    m.locksAmbientWithDiffuse = YES;
    m.doubleSided = NO;
    m.diffuse.contents = color;
    return m;
}

- (SCNMaterial *)textured:(LCImage *)image {
    SCNMaterial *m = [self flatColor:[LCColor whiteColor]];
    m.diffuse.contents = image;
    // Side photos repeat. Fronts stay clamped so a window does not tile across the street.
    BOOL tile = (_role == LCTextureRoleWall || _role == LCTextureRoleIndustrialSide);
    m.diffuse.wrapS = tile ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.wrapT = tile ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.mipFilter = SCNFilterModeLinear;
    m.diffuse.minificationFilter = SCNFilterModeLinear;
    m.diffuse.magnificationFilter = SCNFilterModeLinear;
    // Photos are stored upright. Custom wall quads compensate for LCImage
    // sampling (v=0 at the top); SCNBox faces do not, so this material is not flipped here.
    // Pull the photos into one overcast grade so the row sits together.
    m.multiply.contents = [LCColor colorWithRed:0.94 green:0.92 blue:0.87 alpha:1];
    return m;
}

- (LCColor *)averageOf:(CGImageRef)cg {
    const int n = 16;
    unsigned char px[16 * 16 * 4];
    memset(px, 0, sizeof(px));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast;
    CGContextRef ctx = CGBitmapContextCreate(px, n, n, 8, n * 4, space, info);
    CGColorSpaceRelease(space);
    if (!ctx) {
        return _averageColor;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, n, n), cg);
    CGContextRelease(ctx);
    unsigned long r = 0, g = 0, b = 0;
    int count = n * n;
    for (int i = 0; i < count; i++) {
        r += px[i * 4];
        g += px[i * 4 + 1];
        b += px[i * 4 + 2];
    }
    float d = (float)count * 255.f;
    return [LCColor colorWithRed:r / d green:g / d blue:b / d alpha:1];
}

/// A few plates (the gothic arch) are cut out on black. Paint that backdrop
/// with the stone color so the corners are wall, not holes.
static CGImageRef LCFillBlackBackdrop(CGImageRef source) {
    size_t w = CGImageGetWidth(source);
    size_t h = CGImageGetHeight(source);
    if (w < 8 || h < 8) {
        return CGImageRetain(source);
    }
    size_t stride = w * 4;
    unsigned char *px = calloc(h * stride, 1);
    if (!px) {
        return CGImageRetain(source);
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, w, h, 8, stride, space,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) {
        free(px);
        return CGImageRetain(source);
    }
    // Quartz's context origin is the bottom. Flip so row 0 of the buffer stays
    // the top of the photo. Drawing without this turn the facade upside down
    // (the church door landed in the gable).
    CGContextTranslateCTM(ctx, 0, (CGFloat)h);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), source);
    size_t corners[4][2] = {{0, 0}, {w - 1, 0}, {0, h - 1}, {w - 1, h - 1}};
    BOOL backdrop = YES;
    for (int i = 0; i < 4; i++) {
        unsigned char *p = px + corners[i][1] * stride + corners[i][0] * 4;
        if (p[0] > 18 || p[1] > 18 || p[2] > 18) {
            backdrop = NO;
        }
    }
    if (!backdrop) {
        CGContextRelease(ctx);
        free(px);
        return CGImageRetain(source);
    }
    if (backdrop) {
        unsigned long r = 0, g = 0, b = 0, n = 0;
        size_t count = w * h;
        for (size_t i = 0; i < count; i++) {
            unsigned char *p = px + i * 4;
            // Skip the black backdrop and the dark glass so the fill matches the stone.
            if (p[0] < 18 && p[1] < 18 && p[2] < 18) continue;
            if ((int)p[0] + (int)p[1] + (int)p[2] < 340) continue;
            r += p[0];
            g += p[1];
            b += p[2];
            n++;
        }
        if (n > 64) {
            unsigned char R = (unsigned char)(r / n);
            unsigned char G = (unsigned char)(g / n);
            unsigned char B = (unsigned char)(b / n);
            for (size_t i = 0; i < count; i++) {
                unsigned char *p = px + i * 4;
                if (p[0] < 18 && p[1] < 18 && p[2] < 18) {
                    p[0] = R;
                    p[1] = G;
                    p[2] = B;
                    p[3] = 255;
                }
            }
        }
    }
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    free(px);
    return image ? image : CGImageRetain(source);
}

- (void)ensureLoaded {
    if (_loaded) {
        return;
    }
    _loaded = YES;
    _material = [self flatColor:_averageColor];
    NSURL *url = [NSURL fileURLWithPath:_path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) {
        return;
    }
    NSDictionary *opts = @{
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @1024,
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform : @YES,
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cg) {
        return;
    }
    CGImageRef filled = LCFillBlackBackdrop(cg);
    CGImageRelease(cg);
    cg = filled;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w > 0 && h > 0) {
        _imageAspect = (float)w / (float)h;
    }
    _averageColor = [self averageOf:cg];
    LCImage *image = LCWrapImage(cg);
    CGImageRelease(cg);
    _material = [self textured:image];
}

- (float)aspect {
    [self ensureLoaded];
    float a = _imageAspect < 0.05f ? 1.f : _imageAspect;
    if (_rows > 1) {
        a *= (float)_rows;
    }
    return a;
}

- (LCColor *)averageColor {
    [self ensureLoaded];
    return _averageColor;
}

- (SCNMaterial *)material {
    [self ensureLoaded];
    return _material;
}

@end

@implementation LCTextureCatalog {
    NSMutableArray<NSMutableArray<LCTexture *> *> *_roles;
    NSUInteger _count;
}

+ (instancetype)catalogFromDirectory:(NSString *)path {
    return [[self alloc] initWithDirectory:path];
}

- (instancetype)initWithDirectory:(NSString *)path {
    self = [super init];
    if (self) {
        _roles = [NSMutableArray array];
        for (NSInteger i = 0; i < LCTextureRoleCount; i++) {
            [_roles addObject:[NSMutableArray array]];
        }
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
            LCTexture *tex = [[LCTexture alloc] initWithPath:full role:role tileMeters:tile rows:rows features:features];
            [_roles[role] addObject:tex];
            _count++;
        }
    }
    return self;
}

- (NSUInteger)count {
    return _count;
}

- (BOOL)hasRole:(LCTextureRole)role {
    if (role < 0 || role >= LCTextureRoleCount) {
        return NO;
    }
    return _roles[role].count > 0;
}

- (LCTexture *)textureWithRole:(LCTextureRole)role random:(LCRandom *)rng {
    if (![self hasRole:role]) {
        return nil;
    }
    NSArray<LCTexture *> *list = _roles[role];
    return list[[rng iBetween:0 and:(int)list.count - 1]];
}

- (LCTexture *)textureNamed:(NSString *)name {
    if (name.length == 0) {
        return nil;
    }
    NSString *stem = [name stringByDeletingPathExtension];
    for (NSInteger role = 0; role < LCTextureRoleCount; role++) {
        for (LCTexture *tex in _roles[role]) {
            if ([tex.name isEqualToString:stem]) {
                return tex;
            }
        }
    }
    return nil;
}

- (NSString *)summary {
    NSArray<NSString *> *names = @[
        @"shop", @"shutter", @"upper", @"strip", @"office", @"industrial",
        @"ind-side", @"wall", @"church", @"pub", @"civic", @"ad"
    ];
    NSMutableString *s = [NSMutableString stringWithFormat:@"%lu facades", (unsigned long)_count];
    for (NSInteger i = 0; i < LCTextureRoleCount; i++) {
        [s appendFormat:@"  %@ %lu", names[i], (unsigned long)_roles[i].count];
    }
    return s;
}

@end
