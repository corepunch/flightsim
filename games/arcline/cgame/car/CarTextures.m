#import "../Racing.h"

const simd_float2 ProceduralTexturesCarTile = {4, 2}, ProceduralTexturesCarBlank = {.5f, .75f};
const float ProceduralTexturesCarFlank = 1.1f;
const NSInteger ProceduralTexturesCarLiveryStyles = 3;

static TextureSet *CarDetail(BOOL panels, float rough, uint64_t seed) {
    Noise2D *n = [[Noise2D alloc] initWithSeed:seed];
    return [ProceduralTextures bakeWidth:1024 height:512 bump:2.5f shade:^Texel(float u, float v) {
        TextureMetalSample m = TextureSampleMetal(n, u, v, 4);
        Texel t = TexelMake();
        float shade = 1 - m.wear * .06f + (m.tone - 1) * .2f;
        t.rough = rough + m.wear * .16f + m.grain * .03f;
        if (!panels) {
            t.albedo = simd_make_float3(shade - .04f + m.grain * .04f, shade - .04f + m.grain * .04f,
                          shade - .04f + m.grain * .04f);
            t.height = m.grain * .08f;
            return t;
        }
        // Fine orange peel and a brushed undercoat catch light at different
        // angles. Body seams come from the separate shells, never a tiled grid.
        float brush = [n noise:u * 224 y:v * 4 period:4];
        float fleck = [n noise:u * 500 y:v * 250 period:250];
        float pearl = .97f + .012f * brush + .021f * fleck;
        t.albedo = simd_make_float3(pearl, pearl, .995f * pearl + .005f);
        t.rough = rough + .036f * brush + .063f * fleck;
        t.height = .004f * fleck + .003f * brush;
        return t;
    }];
}
static NSCache *LiveryCache(void) {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; });
    return c;
}

static simd_float3 BlendRGB(simd_float3 a, simd_float3 b, float t) {
    return simd_mix(a, b, simd_make_float3(t, t, t));
}
static simd_float3 Livery(float a, simd_float3 paint, simd_float3 ink, NSInteger style) {
    // Keep fine coachlines on the longitudinal centre panels. Flanks use the
    // other end of the UV range so the lines stay off the sides and air intakes.
    float shoulder = smoothstep(.16f, 1.07f, a);
    simd_float3 coat = paint * (1 - .16f * shoulder) + simd_make_float3(.015f, .027f, .049f) * shoulder;
    float stripe = style == 0 ? TextureBand(a-.138f, .019f, .006f)
                 : style == 1 ? TextureBand(a-.091f, .063f, .006f)
                              : TextureBand(a, .092f, .006f) + TextureBand(a-.128f, .009f, .004f);
    simd_float3 pigment = BlendRGB(ink, simd_make_float3(.74f,.79f,.84f), .24f);
    return BlendRGB(coat, pigment, stripe * .86f);
}

static UIImage *Studio(void) {
    // A dark floor under a pale wall wash gives lacquer a horizon to mirror; the light panels
    // above it draw the highlights that run along a body.
    return [ProceduralTextures imageWidth:512 height:256 shade:^simd_float3(float u, float v) {
        float az = 2 * (float)M_PI * u, polar = (float)M_PI * v;
        simd_float3 ray = simd_make_float3(sinf(polar) * cosf(az), cosf(polar), sinf(polar) * sinf(az));
        float wash = expf(-powf((ray.y - .06f) / .17f, 2)), floor = smoothstep(.02f, -.1f, ray.y);
        simd_float3 light = simd_make_float3(.043f, .050f, .062f) * (1 - .6f * floor) + simd_make_float3(.09f, .11f, .15f) * wash;
        if (ray.y > 0) {
            float x = ray.x / ray.y, z = ray.z / ray.y;
            light += simd_make_float3(.95f, .94f, .90f) * TextureBox(x + .30f, z, .48f, 1.45f, .075f);
        }
        if (ray.x > 0) {
            float z = ray.z / ray.x, y = ray.y / ray.x;
            light += simd_make_float3(.88f, .93f, .98f) * TextureBox(z + .15f, y - .38f, 1.55f, .14f, .035f);
        }
        if (ray.z < 0) {
            float x = ray.x / -ray.z, y = ray.y / -ray.z;
            light += simd_make_float3(.72f, .77f, .82f) * TextureBox(x + .62f, y - .36f, .19f, .58f, .055f);
        }
        float bays = TextureBand(TextureFract(u * 18) - .5f, .29f, .017f);
        float glazing = TextureBand(ray.y - .16f, .22f, .018f) * bays;
        light += BlendRGB(simd_make_float3(.13f, .42f, .70f), simd_make_float3(1, .51f, .21f), smoothstep(.1f, .9f, u)) * glazing;
        light += simd_make_float3(.62f, .83f, 1) * TextureBand(ray.y - .48f, .021f, .013f);
        light += simd_make_float3(1, .51f, .18f) * TextureBand(ray.y + .064f, .009f, .008f) * bays;
        return light;
    }];
}

@implementation ProceduralTextures (CarTextures)
+ (TextureSet *)carPanels {
    static TextureSet *v;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ v = CarDetail(YES, .28f, 0xCA7); });
    return v;
}
+ (TextureSet *)carMetal {
    static TextureSet *v;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ v = CarDetail(NO, .45f, 0xCA8); });
    return v;
}
+ (TextureSet *)brushedSteel {
    static TextureSet *v;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Noise2D *noise = [[Noise2D alloc] initWithSeed:0xCA9];
        v = [ProceduralTextures bakeWidth:256 height:256 bump:1.15f shade:^Texel(float u, float y) {
            float grain = [noise noise:u * 128 y:y * 4 period:128];
            float shade = .91f + .09f * grain;
            Texel texel = TexelMake();
            texel.albedo = simd_make_float3(shade, shade, shade);
            texel.rough = .27f + .075f * grain;
            texel.height = .055f * grain;
            return texel;
        }];
    });
    return v;
}
+ (UIImage *)canopy {
    static UIImage *v;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        v = [ProceduralTextures imageWidth:256 height:128 shade:^simd_float3(float u, float y) {
            float tint = smoothstep(.13f, .88f, y);
            float frit = 1 - .5f * TextureBand(y - .18f, .034f, .01f) * TextureBand(TextureFract(u * 64) - .5f, .24f, .06f);
            return BlendRGB(simd_make_float3(.15f, .39f, .61f), simd_make_float3(.37f, .66f, .84f), tint) * frit;
        }];
    });
    return v;
}
+ (UIImage *)studio {
    static UIImage *v;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ v = Studio(); });
    return v;
}
+ (UIImage *)carLiveryPaint:(simd_float3)paint graphics:(simd_float3)graphics style:(NSInteger)style {
    NSString *key =
        [NSString stringWithFormat:@"%02X%02X%02X-%02X%02X%02X-%ld", (int)(TextureClamp(paint.x, 0, 1) * 255),
                                   (int)(TextureClamp(paint.y, 0, 1) * 255), (int)(TextureClamp(paint.z, 0, 1) * 255),
                                   (int)(TextureClamp(graphics.x, 0, 1) * 255), (int)(TextureClamp(graphics.y, 0, 1) * 255),
                                   (int)(TextureClamp(graphics.z, 0, 1) * 255), (long)style];
    UIImage *cached = [LiveryCache() objectForKey:key];
    if (cached) return cached;
    UIImage *image = [ProceduralTextures imageWidth:256 height:1 shade:^simd_float3(float u, float v) {
        float a = fabsf(TextureFract(u + .5f) - .5f) * 4;
        return Livery(a, paint, graphics, style);
    }];
    [LiveryCache() setObject:image forKey:key];
    return image;
}
@end
