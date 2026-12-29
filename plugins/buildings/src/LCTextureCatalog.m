#import "LCBuilding.h"
#import "../../../sources/render/ReviewModels.h"
#import <ImageIO/ImageIO.h>

@interface LCTexture ()
@property (nonatomic, readwrite, strong) SCNMaterial *material;
@end

@implementation LCTexture {
    LCColor *_averageColor;
    BOOL _loaded;
    float _imageAspect;
}

static SCNMaterial *LCFlatPhotoMaterial(LCColor *color) {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelLambert;
    m.locksAmbientWithDiffuse = YES;
    m.doubleSided = NO;
    m.diffuse.contents = color;
    return m;
}

static BOOL LCSeparatePhotoCalibration(LCPhotoRecord *record) {
    vector_float2 calibrated=record.pixelSize, raster=record.rasterSize;
    return raster.x>0 && raster.y>0 && calibrated.x>0 && calibrated.y>0 &&
        (raster.x!=calibrated.x || raster.y!=calibrated.y);
}

static BOOL LCPhotoRasterMatchesCalibration(LCPhotoRecord *record, CGImageRef image) {
    if (!LCSeparatePhotoCalibration(record)) return YES;
    vector_float2 raster=record.rasterSize;
    return image && CGImageGetWidth(image)==(size_t)raster.x && CGImageGetHeight(image)==(size_t)raster.y;
}

static void LCRequirePhotoRaster(LCPhotoRecord *record, CGImageRef image) {
    if (LCPhotoRasterMatchesCalibration(record,image)) return;
    if (image) CGImageRelease(image);
    [NSException raise:NSInternalInconsistencyException format:@"Missing or wrong derived runtime facade raster %@",record.name];
}

static SCNMaterial *LCTexturedPhotoMaterial(LCPhotoRecord *record, CGImageRef image) {
    SCNMaterial *m = LCFlatPhotoMaterial([LCColor whiteColor]);
    // Bind the processed pixel raster, not an AppKit/UIKit point-sized image.
    // The material owns this reference; display scale must not upsample a texture.
    m.diffuse.contents = (__bridge id)image;
    // Side photos repeat. Fronts stay clamped so a window does not tile across the street.
    BOOL tile = (record.role == LCTextureRoleWall || record.role == LCTextureRoleIndustrialSide);
    m.diffuse.wrapS = tile ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.wrapT = tile ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.mipFilter = SCNFilterModeLinear;
    m.diffuse.minificationFilter = SCNFilterModeLinear;
    m.diffuse.magnificationFilter = SCNFilterModeLinear;
    // Photos are stored upright. Custom wall quads compensate for image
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

// Preserve the legacy threshold and Quartz draw transform while probing only
// one destination pixel at a time. A non-black corner rules out replacement;
// an all-dark image or failed probe takes the unchanged full backdrop path.
static BOOL LCHasLightCorner(CGImageRef source, size_t w, size_t h) {
    unsigned char px[4]={0};
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    if (!space) return NO;
    CGContextRef ctx=CGBitmapContextCreate(px, 1, 1, 8, 4, space,
                                         (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return NO;
    const size_t corners[4][2]={{0,0},{w-1,0},{0,h-1},{w-1,h-1}};
    BOOL light=NO;
    for (int i=0;i<4 && !light;++i) {
        memset(px,0,sizeof(px));
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx,-(CGFloat)corners[i][0],1+(CGFloat)corners[i][1]);
        CGContextScaleCTM(ctx,1,-1);
        CGContextDrawImage(ctx,CGRectMake(0,0,(CGFloat)w,(CGFloat)h),source);
        CGContextRestoreGState(ctx);
        light=px[0]>18 || px[1]>18 || px[2]>18;
    }
    CGContextRelease(ctx);
    return light;
}

static CGImageRef LCOriginalMaterialPhoto(CGImageSourceRef src) {
    CFStringRef type=CGImageSourceGetType(src);
    if (!type || !CFEqual(type,CFSTR("public.jpeg"))) return NULL;
    NSDictionary *props=CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src,0,NULL));
    if (!props) return NULL;
    NSNumber *orientation=props[(__bridge NSString*)kCGImagePropertyOrientation];
    NSUInteger w=[props[(__bridge NSString*)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger h=[props[(__bridge NSString*)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    if ((orientation && orientation.unsignedIntegerValue!=1) || !w || !h || w>1024 || h>1024 ||
        [props[(__bridge NSString*)kCGImagePropertyDepth] integerValue]!=8 ||
        ![props[(__bridge NSString*)kCGImagePropertyColorModel] isEqual:(__bridge NSString*)kCGImagePropertyColorModelRGB]) return NULL;
    CGImageRef image=CGImageSourceCreateImageAtIndex(src,0,NULL);
    if (!image) return NULL;
    CGColorSpaceRef space=CGImageGetColorSpace(image);
    CGImageAlphaInfo alpha=CGImageGetAlphaInfo(image);
    CFStringRef color=space?CGColorSpaceGetName(space):NULL;
    if (CGImageGetWidth(image)!=w || CGImageGetHeight(image)!=h ||
        CGImageGetBitsPerComponent(image)!=8 || !space || CGColorSpaceGetModel(space)!=kCGColorSpaceModelRGB ||
        !color || !CFEqual(color,kCGColorSpaceSRGB) ||
        (alpha!=kCGImageAlphaNone && alpha!=kCGImageAlphaNoneSkipFirst && alpha!=kCGImageAlphaNoneSkipLast)) {
        CGImageRelease(image);return NULL;
    }
    return image;
}

/// A few plates (the gothic arch) are cut out on black. Paint that backdrop
/// with the stone color so the corners are wall, not holes.
static CGImageRef LCFillBlackBackdrop(CGImageRef source, BOOL materialOnly) {
    size_t w = CGImageGetWidth(source);
    size_t h = CGImageGetHeight(source);
    if (w < 8 || h < 8) {
        return CGImageRetain(source);
    }
    if (materialOnly && LCHasLightCorner(source,w,h)) return CGImageRetain(source);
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

// Keep the legacy processed thumbnail for LCTexture's averageColor and aspect
// contracts. Renderer-only callers need neither that 16x16 tint downsample nor
// a new full-size thumbnail when the JPEG is already correctly sized/upright.
// A direct source can have a different Quartz average downsample even though
// its full-resolution sRGB pixels are identical; do not use it for that API.
static CGImageRef LCLoadPhoto(NSString *path, BOOL materialOnly, BOOL *original) {
    if (original) *original = NO;
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) return NULL;
    CGImageRef cg = materialOnly ? LCOriginalMaterialPhoto(src) : NULL;
    BOOL direct = cg != NULL;
    if (!cg) {
        NSDictionary *opts = @{
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @1024,
            (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform : @YES,
        };
        cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    }
    CFRelease(src);
    if (!cg) return NULL;
    CGImageRef filled = LCFillBlackBackdrop(cg,materialOnly);
    // Repaired backgrounds produce a new raster, even at the original size.
    if (original) *original = direct && filled == cg;
    CGImageRelease(cg);
    return filled;
}

static LCColor *LCFallbackPhotoColor(void) {
    return [LCColor colorWithRed:0.55 green:0.52 blue:0.48 alpha:1];
}

+ (SCNMaterial *)materialForRecord:(LCPhotoRecord *)record {
    return [self materialForRecord:record usesOriginal:NULL];
}

+ (SCNMaterial *)materialForRecord:(LCPhotoRecord *)record usesOriginal:(BOOL *)original {
    if (HReviewSkip(HReviewTextures)) {
        if (original) *original = NO;
        return LCTexturedPhotoMaterial(record,(__bridge CGImageRef)HReviewWhitePixel());
    }
    CGImageRef image = LCLoadPhoto(record.path, YES, original);
    LCRequirePhotoRaster(record,image);
    if (!image) return LCFlatPhotoMaterial(LCFallbackPhotoColor());
    SCNMaterial *material = LCTexturedPhotoMaterial(record,image);
    // A renderer or a review may substitute another binding. A masonry
    // crop may reuse only the exact original image, with its source extent.
    if (original && material.diffuse.contents != (__bridge id)image) *original = NO;
    CGImageRelease(image);
    return material;
}

- (void)ensureLoaded {
    if (_loaded) {
        return;
    }
    _loaded = YES;
    _imageAspect = 1.f;
    _averageColor = LCFallbackPhotoColor();
    _material = LCFlatPhotoMaterial(_averageColor);
    if (HReviewSkip(HReviewTextures)) {
        // Geometry uses the authored/calibrated ratio even when the photo
        // raster is omitted from a measurement.
        _material=LCTexturedPhotoMaterial(self,(__bridge CGImageRef)HReviewWhitePixel());
        if (self.pixelSize.x > 0 && self.pixelSize.y > 0)
            _imageAspect = self.pixelSize.x / self.pixelSize.y;
        return;
    }
    CGImageRef cg = LCLoadPhoto(self.path, NO, NULL);
    LCRequirePhotoRaster(self,cg);
    if (!cg) return;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w > 0 && h > 0) {
        _imageAspect = (float)w / (float)h;
    }
    _averageColor = [self averageOf:cg];
    _material = LCTexturedPhotoMaterial(self,cg);
    CGImageRelease(cg);
}

- (float)aspect {
    [self ensureLoaded];
    float a = _imageAspect < 0.05f ? 1.f : _imageAspect;
    // Odd source widths can round by half a pixel during offline reduction.
    // Preserve the actual authored wall aspect, not that raster rounding.
    if (LCSeparatePhotoCalibration(self)) a=self.pixelSize.x/self.pixelSize.y;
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

// MARK: - Facade materials

static CGImageRef LCMasonryOwnedCrop(CGImageRef source,CGRect box) {
    CGImageRef crop=source?CGImageCreateWithImageInRect(source,box):NULL;
    if(!crop)return NULL;
    CGColorSpaceRef sourceSpace=CGImageGetColorSpace(crop);
    CFStringRef spaceName=sourceSpace?CGColorSpaceCopyName(sourceSpace):NULL;
    CGImageAlphaInfo alpha=CGImageGetAlphaInfo(crop);
    BOOL opaque=alpha==kCGImageAlphaNone || alpha==kCGImageAlphaNoneSkipFirst || alpha==kCGImageAlphaNoneSkipLast;
    BOOL exactSRGB=spaceName && CFEqual(spaceName,kCGColorSpaceSRGB) &&
        CGImageGetBitsPerComponent(crop)==8 &&
        (CGImageGetBitsPerPixel(crop)==24 || CGImageGetBitsPerPixel(crop)==32) && opaque &&
        CGRectEqualToRect(box,CGRectIntegral(box));
    if(spaceName)CFRelease(spaceName);
    // Keep the legacy Core Graphics subimage for formats whose exact color
    // path is not established. On opaque 8-bit sRGB inputs, detach only the
    // already cropped image so the retained raster cannot own its full atlas.
    if(!exactSRGB)return crop;
    size_t width=CGImageGetWidth(crop),height=CGImageGetHeight(crop);
    if(!width || !height || width>SIZE_MAX/4 || height>SIZE_MAX/(width*4))return crop;
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if(!space)return crop;
    CGContextRef context=CGBitmapContextCreate(NULL,width,height,8,width*4,space,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if(!context)return crop;
    CGContextSetBlendMode(context,kCGBlendModeCopy);
    CGContextSetInterpolationQuality(context,kCGInterpolationNone);
    CGContextDrawImage(context,CGRectMake(0,0,width,height),crop);
    CGImageRef detached=CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if(!detached)return crop;
    CGImageRelease(crop);
    return detached;
}

static SCNMaterial *LCMasonryMaterial(CGImageRef CF_CONSUMED crop,NSString *name) {
    if(!crop)[NSException raise:NSInternalInconsistencyException format:@"Cannot crop masonry for %@",name];
    SCNMaterial *m=[SCNMaterial new];m.name=[name stringByAppendingString:@".masonry"];
    m.lightingModelName=SCNLightingModelLambert;m.locksAmbientWithDiffuse=YES;
    // The same source crop and sampler; avoid a point-sized display image.
    m.diffuse.contents=(__bridge id)crop;CGImageRelease(crop);
    m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;
    m.diffuse.minificationFilter=m.diffuse.magnificationFilter=m.diffuse.mipFilter=SCNFilterModeLinear;
    m.multiply.contents=[LCColor colorWithRed:.94 green:.92 blue:.87 alpha:1];
    return m;
}

SCNMaterial *LCMasonrySwatch(NSString *path,NSString *name,CGRect box) {
    CGImageSourceRef src=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],NULL);
    CGImageRef image=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL;
    CGImageRef crop=LCMasonryOwnedCrop(image,box);
    if(image)CGImageRelease(image);
    if(src)CFRelease(src);
    return LCMasonryMaterial(crop,name);
}

@implementation LCPhotoSource (Materials)
- (SCNMaterial *)makeElevationMaterial {
    return [self makeElevationMaterialUsingOriginal:NULL];
}
- (SCNMaterial *)makeElevationMaterialUsingOriginal:(BOOL *)usesOriginal {
    BOOL original=NO;
    SCNMaterial *wall=[LCTexture materialForRecord:self.record usesOriginal:&original];
    if (usesOriginal) *usesOriginal=original;
    // The catalog outlives streamed cells. Never pin the full photo here.
    @synchronized(self) {
        _originalRaster=original ? wall.diffuse.contents : nil;
    }
    return wall;
}
- (SCNMaterial *)masonryMaterial {
    @synchronized(self) {
        SCNMaterial *live=_masonryMaterial;
        if(live) return live;
        // One cached mipmapped crop of the very same photograph; no new
        // image in the bundle, repeated scene geometry or night-window mask.
        NSDictionary *strip=self.record.floorStrips.firstObject;
        // Metre pitch and whole-bay layout continue using the original
        // calibrated masonryPx. The image sampler alone uses the exact
        // derived source-safe interior pixel crop for reduced raster art.
        NSArray *r=strip[@"masonryRasterPx"] ?: strip[@"masonryPx"];
        CGRect box=CGRectMake([r[0] doubleValue],[r[1] doubleValue],
                              [r[2] doubleValue]-[r[0] doubleValue],[r[3] doubleValue]-[r[1] doubleValue]);
        id image=_originalRaster;
        SCNMaterial *m=image ? LCMasonryMaterial(LCMasonryOwnedCrop((__bridge CGImageRef)image,box),self.record.name)
                             : LCMasonrySwatch(self.record.path,self.record.name,box);
        _masonryMaterial=m;return m;
    }
}
@end

SCNMaterial *LCGroundSectionMaterial(NSInteger slot) {
    NSDictionary *swatch=LCGroundSwatch(slot);
    NSDictionary *fit=LCFittedFacades()[[swatch[@"grid"] integerValue]];
    NSString *name=fit[@"name"];NSArray *r=swatch[@"rect"];
    CGRect box=CGRectMake([r[0] floatValue],[r[1] floatValue],
        [r[2] floatValue]-[r[0] floatValue],[r[3] floatValue]-[r[1] floatValue]);
    SCNMaterial *m=LCMasonrySwatch(LCBuildingTextureFile([name stringByAppendingPathExtension:@"jpg"]).path,name,box);
    // Metric UVs on band/returns. Retain the photographed ground
    // course grain at a nominal four-metre storey, not one tile/metre.
    float pixelsPerMetre=[fit[@"size"][1] floatValue]/(4.f*[fit[@"rows"] floatValue]);
    m.diffuse.contentsTransform=SCNMatrix4MakeScale(pixelsPerMetre/box.size.width,pixelsPerMetre/box.size.height,1);
    return m;
}

NSArray<SCNMaterial *> *LCGroundSectionMaterials(void) {
    NSMutableArray *rows=[NSMutableArray array];
    for (NSInteger slot=LCGroundMaterialStart();slot<LCMeshLandmarkAshlar();slot++)
        [rows addObject:LCGroundSectionMaterial(slot)];
    return rows.copy;
}
