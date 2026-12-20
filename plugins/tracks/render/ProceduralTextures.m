#import "TrackRender.h"
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>

static simd_float3 V3(float x, float y, float z) {
    return simd_make_float3(x, y, z);
}
static simd_float2 V2(float x, float y) {
    return simd_make_float2(x, y);
}
static float Chevron(float x, float y, float hw, float slope, float thick, float aa) {
    return TextureBand(y + fabsf(x) * slope, thick, aa) * TextureBand(x, hw, aa);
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
static UIImage *MakeImage(const uint8_t *p, NSInteger w, NSInteger h, BOOL linear) {
    NSData *d = [NSData dataWithBytes:p length:(NSUInteger)w * h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(linear ? kCGColorSpaceLinearSRGB : kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
    CGImageRef image =
        CGImageCreate(w, h, 8, 32, (size_t)w * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider,
                      NULL, true, kCGRenderingIntentDefault);
    UIImage *result = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    return result;
}
static float Px(const uint8_t *p, NSInteger w, NSInteger x, NSInteger y) {
    return (float)p[(NSUInteger)y * w + x] / 255.0f;
}
@implementation TextureSet
- (instancetype)initWithAlbedo:(UIImage *)a surface:(UIImage *)s emission:(UIImage *)e normal:(UIImage *)n {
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
    UIFont *font = [UIFont fontWithName:@"DINCondensed-Bold" size:size]
                       ?: [UIFont monospacedSystemFontOfSize:size * .8 weight:UIFontWeightHeavy];
    NSAttributedString *string =
        [[NSAttributedString alloc] initWithString:text
                                        attributes:@{
                                            NSFontAttributeName : font,
                                            NSForegroundColorAttributeName : UIColor.whiteColor,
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
        UIGraphicsPushContext(ctx);
        CGFloat y = ((CGFloat)height - font.capHeight) / 2 - (font.ascender - font.capHeight);
        [string drawAtPoint:CGPointMake(2 / stretch, y)];
        UIGraphicsPopContext();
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

static UIImage *RenderImage(NSInteger w, NSInteger h, simd_float3 (^shade)(float, float)) {
    uint8_t *pixels = malloc((size_t)w * h * 4);
    dispatch_apply((size_t)h, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t yy) {
        float v = ((float)yy + .5f) / (float)h;
        for (NSInteger x = 0; x < w; x++) {
            simd_float3 c = shade(((float)x + .5f) / (float)w, v);
            PixelStore(c, pixels + ((NSUInteger)yy * w + x) * 4);
        }
    });
    UIImage *im = MakeImage(pixels, w, h, NO);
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
static void Corrode(Texel *t, float wear, float grain, float amount) {
    float r = smoothstep(.45f, .95f, wear + grain * .2f) * amount;
    simd_float3 rust = V3(.42f, .20f, .09f) * (.75f + grain * .5f);
    t->albedo = simd_mix(t->albedo, rust, V3(r, r, r));
    t->metal = mix(t->metal, .1f, r);
    t->rough = mix(t->rough, .9f, r);
}
typedef struct {
    float seam, tint, bolt;
} Plate;
static Plate Plates(float u, float v, int cols, int rows, simd_float2 size, float seam, BOOL stagger,
                    Noise2D *n) {
    float fv = v * rows;
    NSInteger row = (NSInteger)floorf(fv);
    float fu = u * cols + (stagger && (row & 1) ? .5f : 0);
    NSInteger col = (NSInteger)floorf(fu);
    float lu = fu - col, lv = fv - row, ex = fminf(lu, 1 - lu) * size.x / cols,
          ey = fminf(lv, 1 - lv) * size.y / rows, groove = 1 - smoothstep(seam * .4f, seam, fminf(ex, ey));
    NSInteger hash = [n hash:((col % cols + cols) % cols) * 7 + 3 y:row * 13 + 5];
    float tint = (float)(hash & 255) / 255, bx = ex - .22f, by = ey - .22f,
          bolt = 1 - smoothstep(.045f, .07f, sqrtf(bx * bx + by * by));
    return (Plate){groove, tint, bolt};
}
static NSCache *LetteringCache(void) {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; });
    return c;
}
static TextureSet *TrackDeck(DeckPattern pattern, TrackTheme theme, uint64_t seed, BOOL apron) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    // A continuous brushed alloy base keeps pattern changes from breaking
    // the longitudinal wear and reflection bands.
    static Noise2D *asphaltNoise;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        asphaltNoise = [[Noise2D alloc] initWithSeed:37];
    });
    simd_float3 asphaltColor = V3(.144f, .163f, .20f) + theme.hull * .14f;
    float aa = .003f;
    simd_float3 dark = V3(.035f, .037f, .04f), white = V3(.88f, .88f, .88f), cream = V3(.86f, .83f, .74f);
    NSString *code = [NSString stringWithFormat:@"%02d", (int)(seed % 89) + 7];
    TextMask *label = nil;
    if (pattern == DeckPatternPlain)
        label = [[TextMask alloc] initWithText:[NSString stringWithFormat:@"TRK-%@ // MAGLOCK", code]
                                        height:96
                                      tracking:.12];
    else if (pattern == DeckPatternHazard || pattern == DeckPatternGrate || pattern == DeckPatternBoost ||
             pattern == DeckPatternBarcode) {
        NSString *text = pattern == DeckPatternHazard  ? @"CAUTION"
                         : pattern == DeckPatternGrate ? [NSString stringWithFormat:@"VENT %@", code]
                         : pattern == DeckPatternBoost ? @"BOOST"
                         : [NSString stringWithFormat:@"SECTOR %@  AG-7", code];
        label = [[TextMask alloc] initWithText:text height:96 tracking:.12];
    }
    return Bake(1024, 1024, 0, ^Texel(float u, float v) {
        simd_float2 pm = V2(u * 16, v * 16);
        float x = u * 2 - 1;
        float streak = [asphaltNoise noise:u * 64 y:v * 2 period:2],
              fine = [asphaltNoise noise:u * 176 y:v * 4 period:4],
              blotch = [asphaltNoise fbm:u * 4 y:v * 4 octaves:3 period:4 gain:.5f],
              grain = [asphaltNoise noise:u * 200 y:v * 200 period:200],
              stone = [asphaltNoise noise:u * 94 y:v * 94 period:94];
        float rubber = TextureBand(x, .4f, .3f) * (.55f + .45f * [asphaltNoise noise:u * 24 y:v * 2 period:2]);
        float lanes = TextureBand(fabsf(x) - .255f, .16f, .12f);
        float scrape = smoothstep(.33f, .76f, .56f + streak * .36f + blotch * .32f);
        float shoulder = smoothstep(.66f, .87f, fabsf(x));
        float patch = TextureBox(x + .37f + blotch * .055f, v - .65f, .16f, .23f, .025f);
        float stain = smoothstep(.25f, .7f,
                                 [asphaltNoise fbm:u * 6 y:v * 2 octaves:3 period:2 gain:.5f] + streak * .3f);
        Texel t = TexelMake();
        t.albedo = asphaltColor * (1 + streak * .3f + fine * .16f + blotch * .12f + grain * .07f) *
                   (1 - rubber * .28f);
        float rust = stain * .4f * .15f;
        t.albedo = simd_mix(t.albedo, V3(.3f, .19f, .11f) * (1 + fine * .3f), V3(rust, rust, rust));
        t.albedo *= (1 - lanes * scrape * .29f) * (1 - shoulder * .18f);
        t.albedo *= 1 + patch * (.13f + stone * .08f) + stone * .13f;
        float wet = smoothstep(-.4f, .4f, blotch + .33f*streak);
        t.metal = .43f + wet * .22f;
        t.rough = .39f - .23f * wet + shoulder * .10f + .055f * grain;
        float expansion = TextureBand(fabsf(x) - .59f, .006f, aa);
        float plate = TextureBand(TextureFract(v * 2 + fabsf(x) * .32f) - .5f, .006f, aa);
        t.albedo *= 1 - .63f * fmaxf(plate * shoulder, expansion);
        float studs = TextureBand(TextureFract(v * 8) - .5f, .093f, aa * 8);
        TexelGlow(&t, theme.neonA, TextureBand(fabsf(x) - .624f, .008f, aa) * studs * .82f);
        t.emission += theme.neonA * (.085f * shoulder * wet * (.7f + streak * .3f));

        float laneDistance = (fabsf(x) - .44f + blotch * .055f) / .19f;
        float laneWear = expf(-laneDistance * laneDistance) * (.88f + blotch * .29f);
        t.albedo *= 1 - laneWear * .43f;
        float joint = fmaxf(TextureBand(v, .003f, .001f), TextureBand(v - 1, .003f, .001f));
        t.albedo *= 1 - joint * .6f;
        float chips = [n fbm:u * 48 y:v * 48 octaves:2 period:48 gain:.5f],
              wear = 1 - .75f * smoothstep(.5f, .75f, chips * .5f + .3f + blotch * .3f + rubber * .15f),
              e = fminf(u, 1 - u) / .105f;
        if (apron) {
            // Even row counts tile from section to section. Keep the existing grain
            // and tire wear in both colors, with the checks ending before the kerbs.
            float check = smoothstep(-.085f, .085f, sinf(u * 10 * (float)M_PI) * sinf(v * 6 * (float)M_PI));
            float mask = 1 - smoothstep(.83f, .862f, fabsf(x));
            float tone = mix(.87f, 1.67f, check);
            t.albedo *= mix(1, tone, mask * (.78f + .22f * wear));
        }
        if (pattern != DeckPatternHazard && e < 1.2f) {
            if (theme.edge == TrackThemeEdgeSawtooth) {
                float tooth = 1 - fabsf(TextureFract(v * 4) * 2 - 1),
                      tri = 1 - smoothstep(-.03f, .03f, e - tooth * .95f);
                TexelPaint(&t, cream, tri * (.45f + wear * .5f));
                TexelGlow(&t, theme.neonA, TextureBand(e - 1.02f, .025f, .015f) * wear);
            } else {
                BOOL block = TextureFract(v * 4) < .5f;
                float kerb = (1 - smoothstep(.6f, .66f, e)) * TextureBand(TextureFract(v * 8) - .5f, .47f, .02f);
                TexelPaint(&t, block ? theme.neonB : theme.hull, kerb * (.55f + wear * .45f));
                TexelGlow(&t, theme.neonA, TextureBand(e - .95f, .06f, .03f) * wear);
            }
        }
        switch (pattern) {
        case DeckPatternPlain: {
            float dash = TextureBand(TextureFract(v * 4) - .5f, .25f, aa * 4) * TextureBand(x, .01f, aa * 2);
            TexelGlow(&t, cream, dash * wear * .8f);
            TexelPaint(&t, white, [label coverage:pm center:V2(12.2f, 2.6f) size:.42f] * wear);
            break;
        }
        case DeckPatternChevrons: {
            float slab = TextureBox(x, v - .5f, .74f, .42f, aa);
            t.albedo = simd_mix(t.albedo, t.albedo * 1.45f + V3(.03f, .03f, .03f),
                                V3(slab * .8f, slab * .8f, slab * .8f));
            float c = Chevron(x, v - .72f, .66f, .36f, .13f, aa);
            TexelPaint(&t, dark * 2.2f, c * slab * (.45f + wear * .4f));
            break;
        }
        case DeckPatternBands: {
            float inside = TextureBand(x, .78f, aa * 2),
                  stripes = fmaxf(TextureBand(v - .2f, .13f, aa), TextureBand(v - .8f, .13f, aa));
            TexelPaint(&t, theme.paint * .85f, stripes * inside * (.5f + wear * .4f));
            TexelPaint(&t, cream, Chevron(x, v - .6f, .62f, .3f, .06f, aa) * wear * .6f);
            break;
        }
        case DeckPatternHazard: {
            float side = fmaxf(TextureBand(u - .12f, .06f, aa), TextureBand(u - .88f, .06f, aa)),
                  stripe = TextureBand(TextureFract((u * (u < .5f ? 1 : -1) + v) * 14) - .5f, .25f, aa * 14);
            TexelPaint(&t, dark, side);
            TexelPaint(&t, theme.paint, side * stripe * wear);
            float plate = TextureBox(x, v - .5f, .34f, .07f, aa),
                  bars = TextureBand(TextureFract(v * 8) - .5f, .12f, aa * 8) * TextureBand(x, .3f, aa * 2) * (1 - plate);
            TexelPaint(&t, theme.paint, bars * wear * .9f);
            TexelPaint(&t, dark, plate);
            TexelPaint(&t, theme.paint, [label coverage:pm center:V2(8, 8) size:1.3f] * wear);
            break;
        }
        case DeckPatternGrate: {
            float frame = TextureBox(x, v - .5f, .52f, .44f, aa), inside = TextureBox(x, v - .5f, .47f, .415f, aa),
                  slot = TextureBand(TextureFract(v * 28) - .5f, .2f, aa * 28) *
                         TextureBand(TextureFract(u * 3) - .5f, .42f, aa * 3);
            TexelPaint(&t, theme.paint, (frame - inside) * wear);
            float hole = inside * slot;
            t.albedo = simd_mix(t.albedo, dark, V3(hole, hole, hole));
            t.rough = mix(t.rough, .7f, hole);
            t.emission += theme.neonB * hole * .12f;
            TexelPaint(&t, white, [label coverage:pm center:V2(14.1f, 8) size:.5f] * wear);
            break;
        }
        case DeckPatternBoost: {
            float pad = TextureBox(x, v - .5f, .42f, .44f, aa);
            TexelPaint(&t, dark, pad);
            float c = 0;
            for (int k = 0; k < 4; k++) c = fmaxf(c, Chevron(x, v - (.3f + k * .2f), .34f, .38f, .035f, aa));
            TexelGlow(&t, theme.neonA, c * pad);
            float rim = TextureBox(x, v - .5f, .44f, .455f, aa) - pad;
            TexelGlow(&t, theme.neonA * .6f, fmaxf(rim, 0));
            float word = fmaxf([label coverage:pm center:V2(2.3f, 8) size:.9f], [label coverage:pm
                                                                                         center:V2(13.7f, 8)
                                                                                           size:.9f]);
            TexelPaint(&t, white, word * wear);
            break;
        }
        case DeckPatternBarcode: {
            NSInteger ix = (NSInteger)floorf(v * 32);
            BOOL on = ([n hash:ix y:91] & 3) != 0;
            float bar =
                on ? TextureBand(TextureFract(v * 32) - .5f, .36f, aa * 32) * TextureBand(x + .52f, .2f, aa * 2) : 0;
            TexelPaint(&t, theme.paint, bar * wear);
            NSInteger gx = (NSInteger)floorf((x - .3f) / .075f), gy = (NSInteger)floorf(v * 12);
            if (gx >= 0 && gx < 6 && ([n hash:gx + 40 y:gy + 7] & 1) == 0) {
                float cm = TextureBand(TextureFract((x - .3f) / .075f) - .5f, .4f, .05f) *
                           TextureBand(TextureFract(v * 12) - .5f, .4f, .05f);
                TexelPaint(&t, V3(.85f, .85f, .85f), cm * wear);
            }
            TexelPaint(&t, white, [label coverage:pm center:V2(11.6f, 14.6f) size:.6f] * wear);
            break;
        }
        case DeckPatternStart:
            break;
        }
        return t;
    });
}
static TextureSet *TrackWall(WallPattern pattern, TrackTheme theme, uint64_t seed, NSString *label) {
    TextMask *letters =
        pattern == WallPatternLabel ? [[TextMask alloc] initWithText:label height:96 tracking:.12] : nil;
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    simd_float3 dark = V3(.04f, .042f, .046f), cream = V3(.86f, .83f, .74f);
    return Bake(128, 1024, 2.5f, ^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u * .125f, v, 4);
        Plate p = Plates(u, v, 1, 4, V2(40, 16), .05f, NO, n);
        Texel t = TexelMake();
        t.albedo = theme.hull * (.9f + p.tint * .4f) * m.tone * 1.5f;
        t.rough = .36f + m.wear * .2f;
        Corrode(&t, m.wear, m.grain, theme.rust);
        t.height = -p.seam;
        t.albedo *= 1 - p.seam * .7f;
        float trim = fmaxf(1 - smoothstep(.06f, .08f, u), smoothstep(.9f, .92f, u));
        t.albedo = simd_mix(t.albedo, dark, V3(trim * .8f, trim * .8f, trim * .8f));
        t.height += trim * .5f;
        float guide = TextureBand(u - .83f, .039f, .011f) * TextureBand(TextureFract(v * 2) - .5f, .462f, .01f);
        TexelGlow(&t, theme.neonA, guide);
        t.emission += theme.neonA * .14f * TextureBand(u - .83f, .065f, .16f);
        float y = v * 16, x = u * 1.36f, scuff = .7f + m.wear * .3f;
        switch (pattern) {
        case WallPatternStrip: {
            TexelPaint(&t, theme.paint, TextureBand(u - .68f, .035f, .02f) * scuff);
            float vent = TextureBand(u - .3f, .1f, .02f) * TextureBand(TextureFract(y / .25f) - .5f, .25f, .08f) *
                         TextureBand(TextureFract(v * 4) - .5f, .3f, .01f);
            t.albedo = simd_mix(t.albedo, dark, V3(vent, vent, vent));
            t.height -= vent * .6f;
            break;
        }
        case WallPatternBlocks: {
            float back = TextureBand(u - .5f, .3f, .02f);
            TexelPaint(&t, TextureFract(y / 4) < .5f ? theme.paint : cream, back * scuff);
            break;
        }
        case WallPatternHazard: {
            float back = TextureBand(u - .48f, .3f, .02f),
                  stripe = TextureBand(TextureFract((x + y) / .8f) - .5f, .25f, .04f);
            TexelPaint(&t, dark, back);
            TexelPaint(&t, theme.paint, back * stripe * scuff);
            break;
        }
        case WallPatternLabel: {
            float back = TextureBand(u - .47f, .3f, .02f);
            TexelPaint(&t, dark, back);
            simd_float2 q = V2(4 - fmodf(y, 8), x);
            TexelPaint(&t, cream, [letters coverage:q center:V2(0, .64f) size:.5f] * back);
            break;
        }
        }
        return t;
    });
}
static TextureSet *HullTexture(TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    return Bake(512, 512, 3, ^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u, v, 4);
        Plate p = Plates(u, v, 2, 4, V2(8, 8), .06f, YES, n);
        Texel t = TexelMake();
        t.albedo = theme.hull * (.75f + p.tint * .5f) * m.tone;
        t.rough = .42f + m.wear * .25f;
        Corrode(&t, m.wear, m.grain, theme.rust);
        float rib = TextureBand(TextureFract(u * 16) - .5f, .12f, .05f) * (p.tint > .55f ? 1 : 0);
        t.height = -p.seam + rib * .5f + p.bolt * .4f;
        t.albedo *= (1 - p.seam * .7f) * (1 + rib * .12f);
        return t;
    });
}
static TextureSet *BellyTexture(TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    return Bake(256, 512, 2.5f, ^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u, v, 2);
        Plate p = Plates(u, v, 2, 2, V2(6, 8), .06f, NO, n);
        Texel t = TexelMake();
        t.albedo = theme.hull * (.7f + p.tint * .4f) * m.tone;
        t.rough = .45f + m.wear * .2f;
        Corrode(&t, m.wear, m.grain, theme.rust);
        t.height = -p.seam;
        TexelGlow(&t, theme.neonA, TextureBox(u - .5f, v - .5f, .2f, .2f, .01f));
        return t;
    });
}

static UIImage *RaceReflectionProbe(TrackTheme theme) {
    // Broad skylight and narrow bands of track lights give curved panels readable reflections.
    return RenderImage(512, 256, ^simd_float3(float u, float v) {
        float rise = .5f - v;
        float sky = smoothstep(-.07f, .34f, rise);
        simd_float3 base = simd_mix(theme.skyHorizon * .33f, theme.skyZenith * .84f, V3(sky, sky, sky));
        float tower = TextureFract(u * 8 + .13f);
        float glazing = TextureBand(tower - .53f, .25f, .08f) * TextureBand(rise - .027f, .09f, .045f);
        float floors = TextureBand(TextureFract(v * 38) - .5f, .18f, .1f);
        float rail = TextureBand(rise + .054f, .013f, .012f);
        float signs = TextureBand(TextureFract(u * 4 + .25f) - .5f, .23f, .09f);
        float overhead = TextureBand(TextureFract(u * 2 + rise * .28f) - .5f, .105f, .055f) *
                         TextureBand(rise - .21f, .09f, .085f);
        simd_float3 cool = simd_mix(theme.neonA, V3(.82f, .9f, 1), V3(.7f, .7f, .7f));
        float strips = TextureBand(TextureFract(u * 18 + .09f) - .5f, .073f, .03f);
        float crown = .13f + .06f * sinf(6.283185f * floorf(u * 18 + .09f) * .33f);
        base += theme.neonA * strips * TextureBand(rise - .05f, crown, .015f);
        return base + theme.window * (glazing * (.39f + .55f * floors)) +
               theme.neonB * rail * signs * .61f + cool * overhead * .82f;
    });
}
static TextureSet *FacadeTexture(NSInteger variant, TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    // Three facade kits give the skyline different silhouettes at racing distance:
    // framed offices, ribbon glazing, and ribbed service cores.
    int columns = variant == 1 ? 26 : 20, floors = variant == 2 ? 12 : 16;
    simd_float3 glass = V3(.055f, .072f, .104f);
    simd_float3 cladding = variant == 0 ? simd_mix(theme.hull, V3(.43f, .41f, .39f), V3(.56f, .56f, .56f))
                           : variant == 1 ? theme.hull * .99f
                                          : simd_mix(theme.hull, V3(.36f, .39f, .42f), V3(.52f, .52f, .52f));
    return Bake(512, 512, 1.5f, ^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u, v, 4);
        Texel t = TexelMake();
        NSInteger col = (NSInteger)floorf(u * columns), row = (NSInteger)floorf(v * floors);
        float lu = TextureFract(u * columns), lv = TextureFract(v * floors);
        NSInteger h = [n hash:col * 3 + variant * 17 y:row * 5 + 1];
        float ledge = TextureBand(lv - .13f, .05f, .018f);
        float seam = TextureBand(lu - .055f, .035f, .014f);
        float sill = TextureBand(lv - .25f, .06f, .02f) * TextureBand(lu - .51f, .41f, .025f);
        t.albedo = cladding * (m.tone + ((h >> 8) & 7) * .023f - .14f * seam + .25f * sill);
        t.rough = variant == 1 ? .47f : .76f;
        t.metal = variant == 1 ? .50f : .16f;
        t.height = ledge * .22f + sill * .18f - seam * .16f;
        float window = 0, lit = 0;
        simd_float3 lamp = theme.window;
        if (variant == 0) {
            window = TextureBox(lu - .51f, lv - .56f, .34f, .247f, .025f);
            lit = (h & 7) < 3 ? .24f + (float)((h >> 3) & 7) * .065f : 0;
            lamp = (h & 32) ? theme.window : simd_mix(theme.window, V3(.60f, .83f, 1), V3(.52f, .52f, .52f));
        } else if (variant == 1) {
            window = TextureBox(lu - .5f, lv - .54f, .46f, .31f, .018f);
            NSInteger zone = [n hash:col / 3 + 9 y:row * 7 + variant];
            lit = (zone & 7) < 3 ? .44f : (zone & 7) == 3 ? .15f : 0;
            lamp = simd_mix(theme.window, V3(.60f, .79f, 1), V3(.66f, .66f, .66f));
        } else {
            // Alternating concrete fins and occasional illuminated equipment bays.
            float fin = TextureBand(lu - .12f, .12f, .035f);
            t.albedo *= .82f + fin * .40f;
            t.height += fin * .44f;
            window = col % 4 == 2 ? TextureBox(lu - .6f, lv - .52f, .22f, .30f, .03f) : 0;
            lit = row % 4 == 3 ? .50f : (h & 7) == 0 ? .21f : 0;
            lamp = row % 4 == 3 ? theme.neonB : theme.window;
        }
        float transom = TextureBand(lv - .50f, .024f, .015f);
        float blind = (h & 64) ? .82f + .18f * TextureBand(TextureFract(lv * 5) - .5f, .21f, .10f) : 1;
        t.albedo = simd_mix(t.albedo, glass * (.85f + lv * .44f), V3(window, window, window));
        t.rough = mix(t.rough, .22f, window);
        float lobby = row % 6 == 1 ? 1 : 0;
        float gradient = smoothstep(.16f, .97f, lv);
        float mullion = TextureBand(lu - .50f, .027f, .017f);
        float partition = (h & 256) ? 1 - .65f*mullion : 1;
        float signage = lobby * TextureBand(lv - .13f, .045f, .018f) * TextureBand(lu - .5f, .46f, .03f);
        float penthouse = window * lit * blind * partition * (.62f + .58f*gradient);
        t.emission = lamp * penthouse * (1 - transom * .51f) + theme.neonA * signage * .51f;
        t.albedo += window * theme.skyHorizon * (.27f + gradient * .39f);
        t.height -= window * .55f;
        return t;
    });
}
static TextureSet *CityFloorTexture(TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    return Bake(512, 512, 0, ^Texel(float u, float v) {
        Texel t = TexelMake();
        t.albedo = theme.hull * .25f;
        t.metal = 0;
        t.rough = .8f;
        float lu = TextureFract(u * 16), lv = TextureFract(v * 16),
              street = fmaxf(fmaxf(TextureBand(lu, .04f, .02f), TextureBand(lu - 1, .04f, .02f)),
                             fmaxf(TextureBand(lv, .04f, .02f), TextureBand(lv - 1, .04f, .02f))),
              dashes =
                  TextureBand(TextureFract(u * 128) - .5f, .25f, .1f) * TextureBand(TextureFract(v * 128) - .5f, .25f, .1f);
        t.emission = theme.window * street * dashes * .9f;
        NSInteger h = [n hash:(NSInteger)floorf(u * 64) y:(NSInteger)floorf(v * 64)];
        float block =
            (1 - street) * TextureBox(TextureFract(u * 64) - .5f, TextureFract(v * 64) - .5f, .3f, .3f, .1f);
        if ((h & 7) == 0) t.emission += (h & 8 ? theme.neonB : theme.neonA) * block * .5f;
        if ((h & 7) == 1) t.emission += theme.window * block * .3f;
        return t;
    });
}
typedef struct {
    float roof, shade;
} SkylineColumn;

// Build a periodic roofline in longitude so the distant city stays fixed at infinity.
static NSData *SkylineLayer(NSInteger width, uint64_t seed, BOOL foreground) {
    SplitMix64 rng = SplitMix64Make(seed);
    NSMutableData *profile = [NSMutableData dataWithLength:(NSUInteger)width * sizeof(SkylineColumn)];
    SkylineColumn *columns = profile.mutableBytes;
    for (NSInteger i = 0; i < width; i++) columns[i].roof = -.24f;
    NSInteger origin = (NSInteger)SplitMix64Float(&rng, 0, (float)(width - 1));
    NSInteger at = 0;
    while (at < width) {
        NSInteger cluster = (NSInteger)SplitMix64Float(&rng, 3, 10);
        float envelope = SplitMix64Float(&rng, .62f, 1.18f);
        for (NSInteger i = 0; i < cluster && at < width; i++) {
            NSInteger facade = (NSInteger)SplitMix64Float(&rng, foreground ? 6 : 4, foreground ? 28 : 21);
            float rise = SplitMix64Float(&rng, .036f, foreground ? .161f : .103f) * envelope;
            float foot = rise * SplitMix64Float(&rng, .54f, .84f);
            float shade = SplitMix64Float(&rng, .86f, 1.10f);
            NSInteger kind = (NSInteger)SplitMix64Float(&rng, 0, 5);
            for (NSInteger x = 0; x < facade && at + x < width; x++) {
                float centre = fabsf((2.f * x + 1) / facade - 1);
                float roof = rise;
                if (kind == 1) roof = centre < .55f ? rise : foot;
                if (kind == 2) roof = rise - centre * (rise - foot) * .78f;
                if (kind == 3 && centre < .10f) roof += .028f;
                if (kind == 4) roof = (centre < .25f ? rise : centre < .64f ? (rise + foot) * .5f : foot);
                columns[(origin + at + x) % width] = (SkylineColumn){
                    roof, shade * (x < (facade * 3 / 4) ? 1.f : .91f)};
            }
            at += facade + (NSInteger)SplitMix64Float(&rng, 1, foreground ? 5 : 3);
        }
        at += (NSInteger)SplitMix64Float(&rng, 6, foreground ? 38 : 17);
    }
    return profile;
}

static simd_float3 SkyCityBlend(simd_float3 sky, SkylineColumn column, float elevation,
                              simd_float3 tint, float strength) {
    float roof = 1.f - smoothstep(column.roof - .003f, column.roof + .002f, elevation);
    float haze = smoothstep(-.215f, .018f, elevation);
    float opacity = roof * haze * strength;
    return simd_mix(sky, tint * column.shade, V3(opacity, opacity, opacity));
}

static UIImage *Sky(TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    const NSInteger width = 2048;
    NSData *farCity = SkylineLayer(width, seed + 1103, NO);
    NSData *nearCity = SkylineLayer(width, seed + 877, YES);
    simd_float3 farTint = theme.skyHorizon * .61f + theme.skyZenith * .12f;
    simd_float3 nearTint = theme.skyHorizon * .33f + theme.skyZenith * .21f;
    return RenderImage(width, 1024, ^simd_float3(float u, float v) {
        float elevation = (.5f - v) * (float)M_PI, h = sinf(elevation);
        simd_float3 c;
        if (h >= 0) {
            float powh = powf(h, .45f);
            c = simd_mix(theme.skyHorizon, theme.skyZenith, V3(powh, powh, powh));
            float streak = [n fbm:u * 8 y:v * 40 octaves:3 period:8 gain:.5f] * .5f + .5f,
                  cloud = smoothstep(.5f, .8f, streak) * expf(-powf(elevation / .5f, 2));
            // A backlit satellite and an orbital transit arc sit above the clouds.
            float longitude = u * 2 * (float)M_PI;
            float bearing = longitude - (.74f + (seed % 7) * .71f);
            float dx = sinf(bearing) * cosf(elevation);
            float dy = h * .94f - cosf(bearing) * cosf(elevation) * .341f;
            float limb = hypotf(dx, dy) - .176f;
            if (cosf(bearing) > 0 && limb < .32f) {
                float light = smoothstep(-.18f, .16f, dx + dy * .58f);
                simd_float3 sun = theme.skyGlow * .68f + V3(.41f, .32f, .23f);
                float disc = 1 - smoothstep(-.002f, .002f, limb);
                c = c * (1 - disc) + (theme.skyZenith * .75f + theme.skyHorizon * .17f) * disc;
                c += sun * ((.16f + .84f * light) * expf(-fabsf(limb) * 92)
                          + light * light * .56f * expf(-fabsf(limb) * 15));
            }
            float arc = h - .44f - .24f * sinf(longitude + .8f);
            float sunlit = .16f + .48f * smoothstep(-.6f, .9f, sinf(longitude * 3));
            c += theme.skyGlow * sunlit * (TextureBand(arc, .003f, .002f) + .43f*TextureBand(arc - .011f, .002f, .002f));
            c += theme.skyGlow * cloud * .55f;
            Noise2DCellular cell = [n cellular:u * 240 y:v * 120 cells:240];
            float star = (1 - smoothstep(.03f, .09f, cell.f1)) * ((cell.id & 7) == 0 ? 1 : 0);
            c += V3(star * theme.stars * smoothstep(.1f, .5f, h) * .9f,
                    star * theme.stars * smoothstep(.1f, .5f, h) * .9f,
                    star * theme.stars * smoothstep(.1f, .5f, h) * .9f);
        } else {
            float f = smoothstep(0, .6f, -h);
            c = simd_mix(theme.skyHorizon, theme.skyHorizon * .3f, V3(f, f, f));
        }
        float glow = expf(-powf(elevation / .13f, 2)) * (.55f + .45f * [n fbm:u * 6
                                                                                 y:.5f
                                                                           octaves:2
                                                                            period:6
                                                                              gain:.5f]);
        c += theme.skyGlow * glow * .58f;
        if (elevation > -.215f && elevation < .224f) {
            NSInteger x = MIN(width - 1, (NSInteger)(u * width));
            c = SkyCityBlend(c, ((const SkylineColumn *)farCity.bytes)[x], elevation, farTint, .62f);
            c = SkyCityBlend(c, ((const SkylineColumn *)nearCity.bytes)[x], elevation, nearTint, .81f);
        }
        return c;
    });
}

static TextureSet *TunnelWall(TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    simd_float3 dark = V3(.03f, .032f, .036f);
    return Bake(512, 1024, 3, ^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u, v, 4);
        Plate p = Plates(u, v, 4, 4, V2(8, 16), .05f, YES, n);
        Texel t = TexelMake();
        t.albedo = theme.hull * (.8f + p.tint * .5f) * m.tone;
        t.rough = .4f + m.wear * .25f;
        Corrode(&t, m.wear, m.grain, theme.rust);
        t.height = -p.seam + p.bolt * .4f;
        t.albedo *= 1 - p.seam * .7f;
        float rib = fmaxf(TextureBand(v, .035f, .004f), TextureBand(v - 1, .035f, .004f));
        t.albedo = simd_mix(t.albedo, dark, V3(rib * .85f, rib * .85f, rib * .85f));
        t.height += rib * 1.2f;
        float recess = TextureBand(u - .5f, .045f, .006f) * (1 - rib);
        t.albedo = simd_mix(t.albedo, dark, V3(recess, recess, recess));
        t.height -= recess * .6f;
        TexelGlow(&t, theme.window, TextureBand(u - .5f, .016f, .006f) * (1 - rib) * .8f);
        float tray = fmaxf(TextureBand(u - .2f, .025f, .004f), TextureBand(u - .8f, .025f, .004f)) * (1 - rib),
              cable = .5f + .5f * sinf(u * 8 * 160 * (float)M_PI);
        t.albedo = simd_mix(t.albedo, dark * (1 + cable), V3(tray * .8f, tray * .8f, tray * .8f));
        t.height += tray * cable * .5f;
        float tick = Chevron((u - .36f) * 8, TextureFract(v * 8) - .7f, .3f, .5f, .035f, .01f) * (1 - rib);
        TexelPaint(&t, theme.paint, tick * (.5f + m.wear * .3f));
        return t;
    });
}
static TextureSet *TunnelLight(TrackTheme theme, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    simd_float3 warm = simd_mix(theme.window, V3(1, 1, 1), V3(.3f, .3f, .3f));
    return Bake(64, 512, 2.5f, ^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u * .25f, v, 4);
        Texel t = TexelMake();
        t.albedo = theme.hull * .7f * m.tone;
        t.rough = .45f;
        float lv = TextureFract(v * 4), panel = TextureBand(u - .5f, .3f, .03f) * TextureBand(lv - .5f, .36f, .01f),
              frame = TextureBand(u - .5f, .36f, .03f) * TextureBand(lv - .5f, .4f, .01f);
        t.height = frame * .6f - panel * .4f;
        t.albedo *= 1 - (frame - panel) * .6f;
        TexelGlow(&t, warm, panel * (.82f + .18f * sinf(lv * 40 * (float)M_PI)));
        return t;
    });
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
    UIImage *image = [UIImage imageWithCGImage:cg];
    ProceduralTexturesLettering *made =
        [[ProceduralTexturesLettering alloc] initWithImage:image aspect:(float)w / (float)h];
    [LetteringCache() setObject:made forKey:key];
    CGImageRelease(cg);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    return made;
}

@implementation ProceduralTexturesLettering
- (instancetype)initWithImage:(UIImage *)image aspect:(float)aspect {
    if ((self = [super init])) {
        _image = image;
        _aspect = aspect;
    }
    return self;
}
@end

@implementation ProceduralTextures
+ (UIImage *)imageWidth:(NSInteger)w height:(NSInteger)h shade:(simd_float3 (^)(float, float))shade {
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
    UIImage *image = RenderImage(m.width, m.height,
                                 ^simd_float3(float u, float v) { return color * [m sample:u t:1 - v]; });
    return [[ProceduralTexturesLettering alloc] initWithImage:image aspect:m.aspect];
}
+ (TextureSet *)deck:(DeckPattern)p theme:(TrackTheme)t seed:(uint64_t)s {
    return TrackDeck(p, t, s, p == DeckPatternStart);
}
+ (TextureSet *)apronBoostTheme:(TrackTheme)t seed:(uint64_t)s {
    return TrackDeck(DeckPatternBoost, t, s, YES);
}
+ (TextureSet *)wall:(WallPattern)p theme:(TrackTheme)t seed:(uint64_t)s label:(NSString *)label {
    return TrackWall(p, t, s, label);
}
+ (TextureSet *)hullTheme:(TrackTheme)t seed:(uint64_t)s {
    return HullTexture(t, s);
}
+ (TextureSet *)bellyTheme:(TrackTheme)t seed:(uint64_t)s {
    return BellyTexture(t, s);
}
+ (ProceduralTexturesLettering *)lettering:(NSString *)text
                                     color:(simd_float3)color
                                     plate:(const simd_float3 *_Nullable)plate {
    return MakeLettering(text, color, plate);
}
+ (TextureSet *)tunnelWallTheme:(TrackTheme)t seed:(uint64_t)s {
    return TunnelWall(t, s);
}
+ (TextureSet *)tunnelLightTheme:(TrackTheme)t seed:(uint64_t)s {
    return TunnelLight(t, s);
}
+ (TextureSet *)facadeVariant:(NSInteger)v theme:(TrackTheme)t seed:(uint64_t)s {
    return FacadeTexture(v, t, s);
}
+ (TextureSet *)cityFloorTheme:(TrackTheme)t seed:(uint64_t)s {
    return CityFloorTexture(t, s);
}
+ (UIImage *)skyTheme:(TrackTheme)t seed:(uint64_t)s {
    return Sky(t, s);
}
+ (UIImage *)raceReflections:(TrackTheme)theme {
    return RaceReflectionProbe(theme);
}
@end
