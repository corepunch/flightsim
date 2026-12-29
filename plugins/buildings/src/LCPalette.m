#import "LCBuilding.h"

static SCNMaterial *LCFlat(LCColor *color) {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelLambert;
    m.locksAmbientWithDiffuse = YES;
    m.doubleSided = NO;
    m.diffuse.contents = color;
    return m;
}

static SCNMaterial *LCImageMat(LCImage *image, BOOL repeat) {
    SCNMaterial *m = LCFlat([LCColor whiteColor]);
    m.diffuse.contents = image;
    m.diffuse.wrapS = repeat ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.wrapT = repeat ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.mipFilter = SCNFilterModeLinear;
    m.diffuse.minificationFilter = SCNFilterModeLinear;
    m.diffuse.magnificationFilter = SCNFilterModeLinear;
    return m;
}

/// Periodic grain so the texture can repeat without a seam.
/// `freq` is cycles per tile. Keep it high on the road or the sines read as cells.
static LCImage *LCSeamless(int size, float r, float g, float b, float amp, float border, float seed, float freq) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, size, size, 8, size * 4, space,
                                              (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return nil;
    unsigned char *px = CGBitmapContextGetData(ctx);
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            float u = (float)x / (float)size;
            float v = (float)y / (float)size;
            float n = sinf((u * freq + seed) * 6.2831853f);
            n += 0.55f * sinf((v * freq * 1.37f + seed * 0.37f) * 6.2831853f);
            n += 0.35f * sinf(((u * 0.7f + v) * freq + seed * 0.2f) * 6.2831853f);
            n += 0.22f * sinf((u * freq * 2.3f - v * freq * 1.9f + seed) * 6.2831853f);
            float shade = 1.f + n * amp;
            if (border > 0.f) {
                float e = fminf(fminf(u, v), fminf(1.f - u, 1.f - v));
                if (e < border) {
                    shade *= 0.55f + 0.45f * (e / border);
                }
            }
            int i = (y * size + x) * 4;
            px[i] = (unsigned char)(lc_clampf(r * shade, 0.f, 1.f) * 255.f);
            px[i + 1] = (unsigned char)(lc_clampf(g * shade, 0.f, 1.f) * 255.f);
            px[i + 2] = (unsigned char)(lc_clampf(b * shade, 0.f, 1.f) * 255.f);
            px[i + 3] = 255;
        }
    }
    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    LCImage *image = LCWrapImage(cg);
    CGImageRelease(cg);
    return image;
}

static SCNMaterial *LCRepeatColor(float r, float g, float b, float amp, float border, float seed, float freq) {
    return LCImageMat(LCSeamless(128, r, g, b, amp, border, seed, freq), YES);
}

@implementation LCPalette

+ (LCColor *)horizon {
    return [LCColor colorWithRed:0.74 green:0.79 blue:0.82 alpha:1];
}

+ (LCColor *)skyTop {
    return [LCColor colorWithRed:0.46 green:0.60 blue:0.74 alpha:1];
}

+ (LCColor *)fogColor {
    return [LCColor colorWithRed:0.70 green:0.76 blue:0.80 alpha:1];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _tar = LCRepeatColor(0.22f, 0.21f, 0.19f, 0.035f, 0.f, 1.3f, 6.f);
        _marqueeFinishes = [LCPalette marqueeFinishesWithSteel:_tar ribbed:_tar];
        _sidewalk = LCRepeatColor(0.62f, 0.60f, 0.56f, 0.02f, 0.055f, 2.1f, 5.f);
        _earth = LCRepeatColor(0.34f, 0.34f, 0.35f, 0.03f, 0.f, 4.4f, 11.f);
        _curb = LCFlat([LCColor colorWithRed:0.52 green:0.51 blue:0.49 alpha:1]);
        _fireEscape = LCFlat([LCColor colorWithRed:0.20 green:0.22 blue:0.24 alpha:1]);
        _iron = LCFlat([LCColor colorWithRed:0.17 green:0.16 blue:0.15 alpha:1]);
        _wood = LCFlat([LCColor colorWithRed:0.40 green:0.29 blue:0.19 alpha:1]);
        _steel = LCFlat([LCColor colorWithRed:0.66 green:0.68 blue:0.70 alpha:1]);
        _concrete = LCFlat([LCColor colorWithRed:0.55 green:0.54 blue:0.52 alpha:1]);
        _door = LCFlat([LCColor colorWithRed:0.14 green:0.12 blue:0.11 alpha:1]);
        _antenna = LCFlat([LCColor colorWithRed:0.12 green:0.12 blue:0.13 alpha:1]);
        _hydrant = LCFlat([LCColor colorWithRed:0.62 green:0.09 blue:0.07 alpha:1]);
        _bin = LCFlat([LCColor colorWithRed:0.15 green:0.26 blue:0.18 alpha:1]);
        _lineYellow = LCFlat([LCColor colorWithRed:0.86 green:0.72 blue:0.16 alpha:1]);
        _lineWhite = LCFlat([LCColor colorWithRed:0.82 green:0.82 blue:0.78 alpha:1]);
        _lampPole = LCFlat([LCColor colorWithRed:0.24 green:0.24 blue:0.26 alpha:1]);
        _lampHead = LCFlat([LCColor colorWithRed:0.95 green:0.90 blue:0.72 alpha:1]);
        _lampHead.emission.contents = [LCColor colorWithRed:1 green:0.86 blue:0.45 alpha:1];
        _lampHead.emission.intensity = 0.25f;
        _fallback = LCFlat([LCColor colorWithRed:0.60 green:0.56 blue:0.50 alpha:1]);

        NSMutableArray *boards = [NSMutableArray array];
        float boardRGB[][3] = {
            {0.80f, 0.14f, 0.12f}, {0.90f, 0.74f, 0.14f}, {0.14f, 0.32f, 0.68f},
            {0.92f, 0.92f, 0.88f}, {0.12f, 0.42f, 0.28f},
        };
        for (int i = 0; i < 5; i++) {
            [boards addObject:LCFlat([LCColor colorWithRed:boardRGB[i][0]
                                                               green:boardRGB[i][1]
                                                                blue:boardRGB[i][2]
                                                               alpha:1])];
        }
        _billboards = boards;
    }
    return self;
}

- (SCNMaterial *)repeatingPhoto:(NSString *)path {
    LCImage *image = [[LCImage alloc] initWithContentsOfFile:path];
    if (!image) {
        return nil;
    }
    SCNMaterial *m = LCImageMat(image, YES);
    m.multiply.contents = [LCColor colorWithRed:0.94 green:0.92 blue:0.87 alpha:1];
    return m;
}

// Paint and occlusion arrive in the vertex color. Only the metal's grain
// modulates it, so all signs batch by finish regardless of the fascia color.
static SCNMaterial *PaintedMetal(SCNMaterial *sheet, float base, float contrast) {
    SCNMaterial *m = LCFlat([LCColor whiteColor]);
    m.multiply.contents = sheet.diffuse.contents;
    m.multiply.wrapS = m.multiply.wrapT = SCNWrapModeRepeat;
    m.multiply.contentsTransform = sheet.diffuse.contentsTransform;
    m.multiply.mipFilter = SCNFilterModeLinear;
    m.multiply.maxAnisotropy = 8;
    NSString *surface =
        @"#pragma arguments\nfloat3 paintGrain;\n#pragma body\n"
        @"float grain = dot(_surface.multiply.rgb, float3(0.2126,0.7152,0.0722));\n"
        @"_surface.multiply.rgb = float3(clamp(paintGrain.x + paintGrain.y * grain, 0.25, 1.45));\n";
    m.shaderModifiers = @{SCNShaderModifierEntryPointSurface:surface};
    [m setValue:[NSValue valueWithSCNVector3:SCNVector3Make(base,contrast,0)] forKey:@"paintGrain"];
    LCUseVertexVisibility(m,YES);
    return m;
}

+ (NSArray<SCNMaterial *> *)marqueeFinishesWithSteel:(SCNMaterial *)steel ribbed:(SCNMaterial *)ribbed {
    // Smooth enamel softens the steel grain. Worn paint lets the pitting show.
    return @[PaintedMetal(steel,.94f,.65f), PaintedMetal(ribbed,.12f,1.58f), PaintedMetal(steel,.42f,6.f)];
}

- (void)loadSurfacesFromDirectory:(NSString *)directory {
    if (directory.length == 0) {
        return;
    }
    NSString *roof = [directory stringByAppendingPathComponent:@"roof_gravel.jpg"];
    NSString *sheet = [directory stringByAppendingPathComponent:@"canopy_metal.jpg"];
    SCNMaterial *tar = [self repeatingPhoto:roof];
    if (tar) {
        _tar = tar;
    }
    SCNMaterial *canopy = [self repeatingPhoto:sheet];
    SCNMaterial *steel = [self repeatingPhoto:[directory stringByAppendingPathComponent:@"metal_plate_02.jpg"]];
    _marqueeFinishes = [LCPalette marqueeFinishesWithSteel:steel ?: _tar ribbed:canopy ?: _tar];
}

#if TARGET_OS_OSX
- (LCImage *)skyImage {
    LCImage *img = [[LCImage alloc] initWithSize:NSMakeSize(512, 256)];
    [img lockFocus];
    NSGradient *gradient = [[NSGradient alloc] initWithColorsAndLocations:
        [LCPalette horizon], 0.0,
        [LCColor colorWithRed:0.62 green:0.72 blue:0.80 alpha:1], 0.35,
        [LCPalette skyTop], 1.0,
        nil];
    [gradient drawInRect:NSMakeRect(0, 0, 512, 256) angle:90];
    [img unlockFocus];
    return img;
}

#endif

- (SCNMaterial *)masonryTinted:(LCColor *)facade {
    CGFloat r = 0.55, g = 0.52, b = 0.48, a = 1;
    if (facade) {
        [facade getRed:&r green:&g blue:&b alpha:&a];
    }
    float y = (float)(0.25 * r + 0.55 * g + 0.20 * b);
    float rr = lc_clampf((float)r * 0.50f + y * 0.35f + 0.14f, 0.16f, 0.78f);
    float gg = lc_clampf((float)g * 0.50f + y * 0.35f + 0.12f, 0.14f, 0.74f);
    float bb = lc_clampf((float)b * 0.45f + y * 0.28f + 0.10f, 0.12f, 0.68f);
    return LCFlat([LCColor colorWithRed:rr green:gg blue:bb alpha:1]);
}

@end
