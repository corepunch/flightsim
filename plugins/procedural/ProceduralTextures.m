#import "Procedural.h"
#import <CoreGraphics/CoreGraphics.h>
#import <SceneKit/SceneKit.h>

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#else
#import <UIKit/UIKit.h>
#endif

static simd_float3 V3(float x, float y, float z) {
    return simd_make_float3(x, y, z);
}

static ProceduralImage *TextureImageWithCGImage(CGImageRef image) {
#if TARGET_OS_OSX
    return [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
#else
    return [UIImage imageWithCGImage:image];
#endif
}

Texel TexelMake(void) {
    return (Texel){
        .albedo = V3(.5f, .5f, .5f), .metal = 1, .rough = .4f, .emission = V3(0, 0, 0), .height = 0};
}
void TexelPaint(Texel *t, simd_float3 c, float a) {
    t->albedo = simd_mix(t->albedo, c, V3(a, a, a));
    t->metal = mix(t->metal, 0, a);
    t->rough = mix(t->rough, .62f, a);
    t->height += a * .04f;
}
void TexelGlow(Texel *t, simd_float3 c, float mask) {
    t->albedo = simd_mix(t->albedo, c * .25f, V3(mask, mask, mask));
    t->metal = mix(t->metal, 0, mask);
    t->rough = mix(t->rough, .3f, mask);
    t->emission += c * mask;
}
static void PixelStore(simd_float3 c, uint8_t *p) {
    c = simd_clamp(c, V3(0, 0, 0), V3(1, 1, 1)) * 255;
    p[0] = (uint8_t)c.x;
    p[1] = (uint8_t)c.y;
    p[2] = (uint8_t)c.z;
    p[3] = 255;
}
static ProceduralImage *MakeImage(const uint8_t *p, NSInteger w, NSInteger h, BOOL linear) {
    NSData *d = [NSData dataWithBytes:p length:(NSUInteger)w * h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(linear ? kCGColorSpaceLinearSRGB : kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
    CGImageRef image =
        CGImageCreate(w, h, 8, 32, (size_t)w * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider,
                      NULL, true, kCGRenderingIntentDefault);
    ProceduralImage *result = TextureImageWithCGImage(image);
    CGImageRelease(image);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    return result;
}
static float Px(const uint8_t *p, NSInteger w, NSInteger x, NSInteger y) {
    return (float)p[(NSUInteger)y * w + x] / 255.0f;
}
@implementation TextureSet
- (instancetype)initWithAlbedo:(ProceduralImage *)a surface:(ProceduralImage *)s emission:(ProceduralImage *)e normal:(ProceduralImage *)n {
    if ((self = [super init])) {
        _albedo = a;
        _surface = s;
        _emission = e;
        _normal = n;
    }
    return self;
}
- (SCNMaterial *)materialName:(NSString *)name tile:(simd_float2)tile glow:(CGFloat)glow {
    SCNMaterial *m = [SCNMaterial material];
    m.name = name;
    m.lightingModelName = SCNLightingModelPhysicallyBased;
    m.diffuse.contents = _albedo;
    m.metalness.contents = _surface;
    m.metalness.textureComponents = SCNColorMaskRed;
    m.roughness.contents = _surface;
    m.roughness.textureComponents = SCNColorMaskGreen;
    m.emission.contents = _emission;
    m.emission.intensity = glow;
    m.normal.contents = _normal;
    SCNMatrix4 tr = SCNMatrix4MakeScale(1 / tile.x, 1 / tile.y, 1);
    for (SCNMaterialProperty *p in @[ m.diffuse, m.metalness, m.roughness, m.emission, m.normal ]) {
        p.wrapS = SCNWrapModeRepeat;
        p.wrapT = SCNWrapModeRepeat;
        p.mipFilter = SCNFilterModeLinear;
        p.maxAnisotropy = 8;
        p.contentsTransform = tr;
    }
    return m;
}
- (void)overlayOn:(SCNMaterial *)m tile:(simd_float2)tile {
    m.multiply.contents = _albedo;
    m.roughness.contents = _surface;
    m.roughness.textureComponents = SCNColorMaskGreen;
    m.normal.contents = _normal;
    SCNMatrix4 tr = SCNMatrix4MakeScale(1 / tile.x, 1 / tile.y, 1);
    for (SCNMaterialProperty *p in @[ m.diffuse, m.multiply, m.roughness, m.normal ]) {
        p.wrapS = SCNWrapModeRepeat;
        p.wrapT = SCNWrapModeRepeat;
        p.mipFilter = SCNFilterModeLinear;
        p.maxAnisotropy = 8;
        p.contentsTransform = tr;
    }
}
@end
@implementation TextMask {
    NSData *_pixels;
}
- (instancetype)initWithText:(NSString *)text height:(NSInteger)height tracking:(CGFloat)tracking {
    if (!(self = [super init])) return nil;
    CGFloat size = (CGFloat)height * 1.08;
#if TARGET_OS_OSX
    NSFont *font = [NSFont fontWithName:@"DINCondensed-Bold" size:size]
                       ?: [NSFont monospacedSystemFontOfSize:size * .8 weight:NSFontWeightHeavy];
    NSColor *white = NSColor.whiteColor;
#else
    UIFont *font = [UIFont fontWithName:@"DINCondensed-Bold" size:size]
                       ?: [UIFont monospacedSystemFontOfSize:size * .8 weight:UIFontWeightHeavy];
    UIColor *white = UIColor.whiteColor;
#endif
    NSAttributedString *string =
        [[NSAttributedString alloc] initWithString:text
                                        attributes:@{
                                            NSFontAttributeName : font,
                                            NSForegroundColorAttributeName : white,
                                            NSKernAttributeName : @(size * tracking)
                                        }];
    CGFloat stretch = 1.5;
    NSInteger w = MAX(4, (NSInteger)ceil(string.size.width * stretch) + 4);
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)w * height];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(data.mutableBytes, w, height, 8, (size_t)w, gray,
                                             (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (ctx) {
        CGContextTranslateCTM(ctx, 0, height);
        CGContextScaleCTM(ctx, stretch, -1);
#if TARGET_OS_OSX
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
#else
        UIGraphicsPushContext(ctx);
#endif
        CGFloat y = ((CGFloat)height - font.capHeight) / 2 - (font.ascender - font.capHeight);
        [string drawAtPoint:CGPointMake(2 / stretch, y)];
#if TARGET_OS_OSX
        [NSGraphicsContext restoreGraphicsState];
#else
        UIGraphicsPopContext();
#endif
        CGContextRelease(ctx);
    }
    NSInteger cut = (NSInteger)((float)height * .43f);
    for (NSInteger y = cut; y < cut + MAX(2, height / 22); y++)
        memset((uint8_t *)data.mutableBytes + (NSUInteger)y * w, 0, (size_t)w);
    _width = w;
    _height = height;
    _pixels = [data copy];
    return self;
}
- (float)aspect {
    return (float)_width / (float)_height;
}
- (float)sample:(float)s t:(float)t {
    if (!(s > 0 && s < 1 && t > 0 && t < 1)) return 0;
    float x = s * _width - .5f, y = (1 - t) * _height - .5f;
    NSInteger x0 = MAX(0, (NSInteger)floorf(x)), y0 = MAX(0, (NSInteger)floorf(y)),
              x1 = MIN(_width - 1, x0 + 1), y1 = MIN(_height - 1, y0 + 1);
    float fx = TextureClamp(x - x0, 0, 1), fy = TextureClamp(y - y0, 0, 1);
    const uint8_t *p = _pixels.bytes;
    return mix(mix(Px(p, _width, x0, y0), Px(p, _width, x1, y0), fx),
               mix(Px(p, _width, x0, y1), Px(p, _width, x1, y1), fx), fy);
}
- (float)coverage:(simd_float2)p center:(simd_float2)c size:(float)s {
    return [self sample:(p.x - c.x) / (s * self.aspect) + .5f t:(p.y - c.y) / s + .5f];
}
@end

static ProceduralImage *RenderImage(NSInteger w, NSInteger h, simd_float3 (^shade)(float, float)) {
    uint8_t *pixels = malloc((size_t)w * h * 4);
    dispatch_apply((size_t)h, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t yy) {
        float v = ((float)yy + .5f) / (float)h;
        for (NSInteger x = 0; x < w; x++) {
            simd_float3 c = shade(((float)x + .5f) / (float)w, v);
            PixelStore(c, pixels + ((NSUInteger)yy * w + x) * 4);
        }
    });
    ProceduralImage *im = MakeImage(pixels, w, h, NO);
    free(pixels);
    return im;
}
static TextureSet *Bake(NSInteger w, NSInteger h, float bump, Texel (^shade)(float, float)) {
    NSUInteger count = (NSUInteger)w * h;
    uint8_t *a = malloc(count * 4), *s = malloc(count * 4), *e = malloc(count * 4);
    uint8_t *n = bump != 0 ? malloc(count * 4) : NULL;
    float *rel = n ? malloc(count * sizeof(float)) : NULL;
    dispatch_apply((size_t)h, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t yy) {
        float v = ((float)yy + .5f) / (float)h;
        for (NSInteger x = 0; x < w; x++) {
            Texel t = shade(((float)x + .5f) / (float)w, v);
            NSUInteger i = yy * (NSUInteger)w + (NSUInteger)x;
            PixelStore(t.albedo, a + i * 4);
            PixelStore(V3(t.metal, t.rough, 0), s + i * 4);
            PixelStore(t.emission, e + i * 4);
            if (rel) rel[i] = t.height;
        }
    });
    if (n) {
        dispatch_apply((size_t)h, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t yy) {
            NSInteger up = ((NSInteger)yy - 1 + h) % h * w, down = ((NSInteger)yy + 1) % h * w;
            for (NSInteger x = 0; x < w; x++) {
                float dx = rel[yy * (NSUInteger)w + (x + 1) % w] - rel[yy * (NSUInteger)w + (x - 1 + w) % w],
                      dy = rel[down + x] - rel[up + x];
                simd_float3 normal = simd_normalize(V3(-dx * bump, -dy * bump, 1));
                PixelStore(normal * .5f + .5f, n + (yy * (NSUInteger)w + x) * 4);
            }
        });
    }
    TextureSet *result = [[TextureSet alloc] initWithAlbedo:MakeImage(a, w, h, NO)
                                                    surface:MakeImage(s, w, h, YES)
                                                   emission:MakeImage(e, w, h, NO)
                                                     normal:n ? MakeImage(n, w, h, NO) : nil];
    free(a);
    free(s);
    free(e);
    free(n);
    free(rel);
    return result;
}

TextureMetalSample TextureSampleMetal(Noise2D *n, float u, float v, NSInteger cells) {
    float c = (float)cells, br = [n noise:u * c * 48 y:v * c * 2 period:cells * 2],
          bl = [n fbm:u * c y:v * c octaves:3 period:cells gain:.5f],
          st = [n noise:u * c * 24 y:v * c period:cells],
          gr = [n noise:u * c * 40 y:v * c * 40 period:cells * 40];
    return (TextureMetalSample){1 + br * .06f + bl * .07f + st * .03f,
                         smoothstep(.35f, .8f, bl * .5f + .5f + st * .25f), gr};
}
static NSCache *LetteringCache(void) {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; });
    return c;
}
static ProceduralTexturesLettering *MakeLettering(NSString *text, simd_float3 color,
                                                  const simd_float3 *plate) {
    NSString *key =
        plate ? [NSString stringWithFormat:@"%@-%.4f,%.4f,%.4f-%.4f,%.4f,%.4f", text, color.x, color.y,
                                           color.z, plate->x, plate->y, plate->z]
              : [NSString stringWithFormat:@"%@-%.4f,%.4f,%.4f-none", text, color.x, color.y, color.z];
    ProceduralTexturesLettering *cached = [LetteringCache() objectForKey:key];
    if (cached) return cached;
    TextMask *mask = [[TextMask alloc] initWithText:text height:96 tracking:.12f];
    NSInteger pad = plate ? mask.height / 3 : 0, w = mask.width + 2 * pad, h = mask.height + 2 * pad;
    float radius = (float)h * .24f;
    NSUInteger count = (NSUInteger)w * h;
    NSMutableData *data = [NSMutableData dataWithLength:count * 4];
    uint8_t *pixels = data.mutableBytes;
    simd_float3 plateColor = plate ? *plate : V3(0, 0, 0);
    for (NSInteger y = 0; y < h; y++)
        for (NSInteger x = 0; x < w; x++) {
            float ink = [mask sample:((float)(x - pad) + .5f) / (float)mask.width
                                   t:1 - ((float)(y - pad) + .5f) / (float)mask.height],
                  alpha = ink;
            simd_float3 rgb = color;
            if (plate) {
                float qx = fabsf((float)x + .5f - (float)w / 2) - ((float)w / 2 - radius),
                      qy = fabsf((float)y + .5f - (float)h / 2) - ((float)h / 2 - radius),
                      edge = sqrtf(fmaxf(qx, 0) * fmaxf(qx, 0) + fmaxf(qy, 0) * fmaxf(qy, 0)) +
                             fminf(fmaxf(qx, qy), 0) - radius;
                alpha = 1 - smoothstep(-1, 1, edge);
                rgb = simd_mix(plateColor, color, V3(ink, ink, ink));
            }
            simd_float3 c = simd_clamp(rgb * alpha, V3(0, 0, 0), V3(1, 1, 1)) * 255;
            NSUInteger i = ((NSUInteger)y * w + (NSUInteger)x) * 4;
            pixels[i] = c.x;
            pixels[i + 1] = c.y;
            pixels[i + 2] = c.z;
            pixels[i + 3] = TextureClamp(alpha, 0, 1) * 255;
        }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGImageRef cg =
        CGImageCreate(w, h, 8, 32, (size_t)w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
                      provider, NULL, true, kCGRenderingIntentDefault);
    ProceduralImage *image = TextureImageWithCGImage(cg);
    ProceduralTexturesLettering *made =
        [[ProceduralTexturesLettering alloc] initWithImage:image aspect:(float)w / (float)h];
    [LetteringCache() setObject:made forKey:key];
    CGImageRelease(cg);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    return made;
}

@implementation ProceduralTexturesLettering
- (instancetype)initWithImage:(ProceduralImage *)image aspect:(float)aspect {
    if ((self = [super init])) {
        _image = image;
        _aspect = aspect;
    }
    return self;
}
@end

@implementation ProceduralTextures
+ (ProceduralImage *)imageWidth:(NSInteger)w height:(NSInteger)h shade:(simd_float3 (^)(float, float))shade {
    return RenderImage(w, h, shade);
}
+ (TextureSet *)bakeWidth:(NSInteger)w
                   height:(NSInteger)h
                     bump:(float)bump
                    shade:(Texel (^)(float, float))shade {
    return Bake(w, h, bump, shade);
}
+ (ProceduralTexturesLettering *)sign:(NSString *)text color:(simd_float3)color height:(NSInteger)height {
    TextMask *m = [[TextMask alloc] initWithText:text height:height tracking:.12f];
    ProceduralImage *image = RenderImage(m.width, m.height,
                                 ^simd_float3(float u, float v) { return color * [m sample:u t:1 - v]; });
    return [[ProceduralTexturesLettering alloc] initWithImage:image aspect:m.aspect];
}
+ (ProceduralTexturesLettering *)lettering:(NSString *)text
                                     color:(simd_float3)color
                                     plate:(const simd_float3 *_Nullable)plate {
    return MakeLettering(text, color, plate);
}
@end
