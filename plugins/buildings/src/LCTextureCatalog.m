#import "LCBuilding.h"
#import <ImageIO/ImageIO.h>

@interface LCTexture ()
@property (nonatomic, readwrite, strong) SCNMaterial *material;
@end

@implementation LCTexture {
    LCColor *_averageColor;
    BOOL _loaded;
    float _imageAspect;
    NSUInteger _maxPixelSize;
}

- (instancetype)initWithRecord:(LCPhotoRecord *)record maxPixelSize:(NSUInteger)maxPixelSize {
    self = [super initWithRecord:record];
    if (self) _maxPixelSize = MAX(1, maxPixelSize);
    return self;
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
    BOOL tile = (self.role == LCTextureRoleWall || self.role == LCTextureRoleIndustrialSide);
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
    _imageAspect = 1.f;
    _averageColor = [LCColor colorWithRed:0.55 green:0.52 blue:0.48 alpha:1];
    _material = [self flatColor:_averageColor];
    NSURL *url = [NSURL fileURLWithPath:self.path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) {
        return;
    }
    NSDictionary *opts = @{
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @(_maxPixelSize ?: 1024),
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
    if (self.rows > 1) {
        a *= (float)self.rows;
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
        for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:path]) {
            LCTexture *texture = [[LCTexture alloc] initWithRecord:record];
            [_roles[record.role] addObject:texture];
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
        @"ind-side", @"wall", @"church", @"pub", @"civic", @"ad", @"service"
    ];
    NSMutableString *s = [NSMutableString stringWithFormat:@"%lu facades", (unsigned long)_count];
    for (NSInteger i = 0; i < LCTextureRoleCount; i++) {
        [s appendFormat:@"  %@ %lu", names[i], (unsigned long)_roles[i].count];
    }
    return s;
}

@end
