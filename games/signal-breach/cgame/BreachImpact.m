#import "BreachEffectLight.h"
#import <CoreGraphics/CoreGraphics.h>
#import <SpriteKit/SpriteKit.h>

typedef NS_ENUM(int, ImpactSprite) {
    ImpactFlash,
    ImpactSpark,
    ImpactFlame,
    ImpactSmoke,
    ImpactSpriteCount
};

typedef struct {
    simd_float3 velocity;
    float delay, life, size, angle, spin;
} ImpactParticle;

static const simd_float3 ImpactUp = {0, 1, 0};

static float Saturate(float value) {
    return fminf(1, fmaxf(0, value));
}

static float Smooth(float value) {
    value = Saturate(value);
    return value * value * (3 - 2 * value);
}

static uint32_t Scramble(uint32_t value) {
    value ^= value >> 16;
    value *= 0x7feb352d;
    value ^= value >> 15;
    value *= 0x846ca68b;
    return value ^ (value >> 16);
}

static float Sample(uint32_t seed) {
    return (Scramble(seed) >> 8) * (1.f / 16777216);
}

static float Noise(float x, float y) {
    const int column = (int)floorf(x), row = (int)floorf(y);
    const uint32_t corner = (uint32_t)column + 531u * (uint32_t)row;
    const float u = Smooth(x - column), v = Smooth(y - row);
    const float a = Sample(corner), b = Sample(corner + 1);
    const float c = Sample(corner + 531), d = Sample(corner + 532);
    return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v;
}

static simd_float4 SpritePixel(ImpactSprite kind, float x, float y) {
    const float distance = hypotf(x, y);
    const float edge = 1 - Smooth((distance - .64f) / .35f);
    if (kind == ImpactFlash) {
        const float core = expf(-24 * distance * distance);
        const float halo = expf(-5.3f * distance * distance);
        const float rays = expf(-32 * fminf(fabsf(x), fabsf(y))) * halo;
        return (simd_float4){1, .42f + .56f * core, .08f + .88f * core,
                             edge * (.63f * core + .29f * halo + .22f * rays)};
    }
    if (kind == ImpactSpark) {
        const float head = Smooth((y + 1) * .54f);
        const float radius = fabsf(x) / (.21f + .79f * head);
        const float taper = head * (1 - Smooth((y - .64f) / .35f));
        const float core = expf(-25 * radius * radius);
        return (simd_float4){1, .32f + .68f * core, .035f + .9f * core,
                             taper * (1 - Smooth(radius)) * (.88f * core + .43f)};
    }

    const float coarse = Noise(3.2f * x + 7, 3.2f * y + 11);
    const float ridges = Noise(7.5f * x + 3, 7.5f * y + 5);
    const float grain = Noise(18 * x + 1, 19 * y + 12);
    const float density = 1 - distance + .88f * (coarse - .5f) + .32f * (ridges - .5f);
    if (kind == ImpactFlame) {
        const float heat = Smooth((density + .19f * grain - .2f) / .86f);
        const float filaments = .65f + .35f * Smooth(2 * ridges);
        return (simd_float4){1, .15f + .81f * heat, .014f + .79f * heat * heat,
                             edge * filaments * Smooth(density / .62f)};
    }

    const float light = .12f + .25f * coarse + .11f * ridges + .05f * grain;
    return (simd_float4){.81f * light, .87f * light, .93f * light,
                         edge * (.45f + .55f * ridges) * Smooth((density - .06f) / .63f)};
}

static SCNPlane *CreateSprite(ImpactSprite kind) {
    const size_t size = 64;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef canvas = CGBitmapContextCreate(NULL, size, size, 8, size * 4, space,
                                                kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);

    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.blendMode = kind == ImpactSmoke ? SCNBlendModeAlpha : SCNBlendModeAdd;
    material.writesToDepthBuffer = NO;
    material.doubleSided = YES;
    if (canvas) {
        uint8_t *pixels = CGBitmapContextGetData(canvas);
        for (size_t row = 0; row < size; row++) {
            for (size_t column = 0; column < size; column++) {
                const float x = 2 * (column + .5f) / size - 1;
                const float y = 1 - 2 * (row + .5f) / size;
                const simd_float4 color = SpritePixel(kind, x, y);
                const size_t pixel = (row * size + column) * 4;
                const float alpha = Saturate(color.w) * 255;
                for (int channel = 0; channel < 3; channel++)
                    pixels[pixel + channel] = (uint8_t)roundf(Saturate(color[channel]) * alpha);
                pixels[pixel + 3] = (uint8_t)roundf(alpha);
            }
        }
        material.diffuse.contents = (__bridge_transfer id)CGBitmapContextCreateImage(canvas);
        material.diffuse.mipFilter = SCNFilterModeLinear;
        CGContextRelease(canvas);
    }

    SCNPlane *plane = [SCNPlane planeWithWidth:1 height:1];
    plane.firstMaterial = material;
    return plane;
}

static SCNPlane *Sprite(ImpactSprite kind) {
    static NSArray<SCNPlane *> *sprites;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<SCNPlane *> *planes = [NSMutableArray arrayWithCapacity:ImpactSpriteCount];
        for (int i = 0; i < ImpactSpriteCount; i++) [planes addObject:CreateSprite((ImpactSprite)i)];
        sprites = [planes copy];
    });
    return sprites[kind];
}

static SCNNode *Billboard(ImpactSprite kind, NSInteger order) {
    SCNNode *pivot = [SCNNode node];
    SCNBillboardConstraint *billboard = [SCNBillboardConstraint billboardConstraint];
    pivot.constraints = @[billboard];

    SCNNode *card = [SCNNode nodeWithGeometry:Sprite(kind)];
    card.renderingOrder = order;
    card.castsShadow = NO;
    [pivot addChildNode:card];
    return pivot;
}

static SCNNode *Spark(void) {
    SCNNode *spark = [SCNNode node];
    for (int i = 0; i < 2; i++) {
        SCNNode *strip = [SCNNode nodeWithGeometry:Sprite(ImpactSpark)];
        strip.simdOrientation = simd_quaternion(i * (float)M_PI_2, ImpactUp);
        strip.renderingOrder = 16;
        strip.castsShadow = NO;
        [spark addChildNode:strip];
    }
    return spark;
}

static SCNNode *Fragment(int index) {
    SCNBox *shard = [SCNBox boxWithWidth:1 height:.4f length:.68f chamferRadius:.08f];
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = [SKColor colorWithRed:.19 green:.135 blue:.095 alpha:1];
    if (index % 2 == 0) {
        SCNMaterial *edge = [SCNMaterial material];
        edge.lightingModelName = SCNLightingModelConstant;
        edge.diffuse.contents = [SKColor colorWithRed:.68 green:.37 blue:.155 alpha:1];
        shard.materials = @[material, edge, material, material, edge, material];
    } else {
        shard.firstMaterial = material;
    }
    SCNNode *fragment = [SCNNode nodeWithGeometry:shard];
    fragment.castsShadow = NO;
    return fragment;
}

static void SetBillboard(SCNNode *node, float size, float opacity, float angle) {
    SCNNode *card = node.childNodes.firstObject;
    card.simdScale = (simd_float3){size, size, 1};
    card.simdOrientation = simd_quaternion(angle, (simd_float3){0, 0, 1});
    node.opacity = opacity;
}

enum { MaxSparks = 16, FlameCount = 8, SmokeCount = 7, FragmentCount = 7 };

@implementation BreachImpact {
    SCNNode *_flash, *_sparks[MaxSparks], *_flames[FlameCount], *_smoke[SmokeCount], *_fragments[FragmentCount];
    ImpactParticle _sparkMotion[MaxSparks], _flameMotion[FlameCount], _smokeMotion[SmokeCount], _fragmentMotion[FragmentCount];
    simd_float3 _normal;
    float _elapsed;
    int _sparkCount;
    BOOL _explosion;
}

- (instancetype)initWithNormal:(simd_float3)normal explosion:(BOOL)explosion {
    if (!(self = [super init])) return nil;
    self.name = explosion ? @"Robot destruction" : @"Impact sparks";
    self.castsShadow = NO;
    _explosion = explosion;
    _normal = simd_length_squared(normal) > 1e-6f ? simd_normalize(normal) : ImpactUp;
    const simd_float3 reference = fabsf(_normal.y) < .9f ? ImpactUp : (simd_float3){1, 0, 0};
    const simd_float3 right = simd_normalize(simd_cross(reference, _normal));
    const simd_float3 up = simd_cross(_normal, right);
    _flash = Billboard(ImpactFlash, 15);
    [self addChildNode:_flash];

    _sparkCount = explosion ? MaxSparks : 14;
    for (int i = 0; i < _sparkCount; i++) {
        const uint32_t seed = i * 19u + 31u;
        const float angle = 2 * (float)M_PI * (i + .65f * Sample(seed)) / _sparkCount;
        const simd_float3 tangent = cosf(angle) * right + sinf(angle) * up;
        const float spread = .22f + (explosion ? 1.65f : 1.25f) * Sample(seed + 1);
        _sparkMotion[i] = (ImpactParticle){
            .velocity = (3.3f + 4.8f * Sample(seed + 2)) * simd_normalize(_normal + tangent * spread),
            .delay = .022f * Sample(seed + 3),
            .life = .21f + .19f * Sample(seed + 4),
            .size = .085f + .056f * Sample(seed + 5)
        };
        _sparks[i] = Spark();
        [self addChildNode:_sparks[i]];
    }

    if (explosion) {
        for (int i = 0; i < FlameCount; i++) {
            const uint32_t seed = i * 29u + 43u;
            const float angle = 2 * (float)M_PI * (i + .6f * Sample(seed)) / FlameCount;
            const simd_float3 outward = cosf(angle) * right + sinf(angle) * up;
            _flameMotion[i] = (ImpactParticle){
                .velocity = .4f * _normal + (.55f + Sample(seed + 1)) * outward + .35f * ImpactUp,
                .delay = .055f * Sample(seed + 2),
                .life = .29f + .21f * Sample(seed + 3),
                .size = .48f + .45f * Sample(seed + 4),
                .angle = angle,
                .spin = 3 * Sample(seed + 5) - 1.5f
            };
            _flames[i] = Billboard(ImpactFlame, 14);
            [self addChildNode:_flames[i]];
        }
        for (int i = 0; i < SmokeCount; i++) {
            const uint32_t seed = i * 31u + 103u;
            const float angle = 2 * (float)M_PI * (i + Sample(seed)) / SmokeCount;
            _smokeMotion[i] = (ImpactParticle){
                .velocity = (.3f + .35f * Sample(seed + 1)) * _normal
                            + .65f * cosf(angle) * right + (.65f + .22f * sinf(angle)) * ImpactUp,
                .delay = .048f + .14f * Sample(seed + 2),
                .life = .63f + .16f * Sample(seed + 3),
                .size = .59f + .5f * Sample(seed + 4),
                .angle = angle,
                .spin = 2 * Sample(seed + 5) - 1
            };
            _smoke[i] = Billboard(ImpactSmoke, 13);
            [self addChildNode:_smoke[i]];
        }
        for (int i = 0; i < FragmentCount; i++) {
            const uint32_t seed = i * 37u + 223u;
            const float angle = 2 * (float)M_PI * (i + .7f * Sample(seed)) / FragmentCount;
            const simd_float3 outward = cosf(angle) * right + sinf(angle) * up;
            _fragmentMotion[i] = (ImpactParticle){
                .velocity = .7f * _normal + (1.4f + Sample(seed + 1)) * outward + 2.2f * ImpactUp,
                .life = .48f + .22f * Sample(seed + 2),
                .size = .075f + .09f * Sample(seed + 3),
                .angle = angle,
                .spin = 9 + 12 * Sample(seed + 4)
            };
            _fragments[i] = Fragment(i);
            [self addChildNode:_fragments[i]];
        }
    }

    [self advance:0];
    return self;
}

// MARK: - Particle motion

- (BOOL)advance:(float)dt {
    _elapsed += fmaxf(0, dt);
    if (_elapsed >= (_explosion ? .98f : .45f)) return NO;

    const float flashLife = _explosion ? .22f : .16f;
    const float flashAge = Saturate(_elapsed / flashLife);
    const float burst = _explosion ? 1.85f : 1.05f;
    _flash.simdPosition = _normal * (_explosion ? .19f : .065f);
    _flash.hidden = flashAge >= 1;
    SetBillboard(_flash, burst * (.53f + .72f * Smooth(flashAge)), 1 - Smooth(flashAge), .2f);

    for (int i = 0; i < _sparkCount; i++) {
        SCNNode *spark = _sparks[i];
        const ImpactParticle motion = _sparkMotion[i];
        const float time = _elapsed - motion.delay;
        spark.hidden = time < 0 || time >= motion.life;
        if (spark.hidden) continue;
        const float age = time / motion.life;
        const simd_float3 velocity = motion.velocity - 8.3f * time * ImpactUp;
        const float length = (.12f + .044f * simd_length(velocity)) * (1 - .52f * age);
        const simd_float3 direction = simd_normalize(velocity);
        const float width = motion.size * (1 - .55f * age);
        spark.simdOrientation = simd_quaternion(ImpactUp, direction);
        spark.simdScale = (simd_float3){width, length, width};
        spark.simdPosition = .044f * _normal + time * motion.velocity
                           - 4.15f * time * time * ImpactUp - .33f * length * direction;
        spark.opacity = .96f * (1 - Smooth((age - .25f) / .75f));
    }

    if (!_explosion) return YES;

    for (int i = 0; i < FlameCount; i++) {
        SCNNode *flame = _flames[i];
        const ImpactParticle motion = _flameMotion[i];
        const float time = _elapsed - motion.delay;
        flame.hidden = time < 0 || time >= motion.life;
        if (flame.hidden) continue;
        const float age = time / motion.life;
        flame.simdPosition = .14f * _normal + time * motion.velocity + .65f * time * time * ImpactUp;
        const float opacity = Smooth(time / .064f) * (1 - Smooth((age - .24f) / .76f));
        SetBillboard(flame, motion.size * (.56f + 1.08f * Smooth(age)), .86f * opacity,
                     motion.angle + time * motion.spin);
    }
    for (int i = 0; i < SmokeCount; i++) {
        SCNNode *smoke = _smoke[i];
        const ImpactParticle motion = _smokeMotion[i];
        const float time = _elapsed - motion.delay;
        smoke.hidden = time < 0 || time >= motion.life;
        if (smoke.hidden) continue;
        const float age = time / motion.life;
        smoke.simdPosition = .2f * _normal + time * motion.velocity + .3f * time * time * ImpactUp;
        const float opacity = Smooth(time / .15f) * (1 - Smooth((age - .39f) / .61f));
        SetBillboard(smoke, motion.size * (.62f + age), .77f * opacity, motion.angle + time * motion.spin);
    }
    for (int i = 0; i < FragmentCount; i++) {
        SCNNode *fragment = _fragments[i];
        const ImpactParticle motion = _fragmentMotion[i];
        fragment.hidden = _elapsed >= motion.life;
        if (fragment.hidden) continue;
        fragment.simdPosition = .13f * _normal + _elapsed * motion.velocity
                              - 4.7f * _elapsed * _elapsed * ImpactUp;
        const simd_float3 axis = simd_normalize((simd_float3){cosf(motion.angle), .58f, sinf(motion.angle)});
        fragment.simdOrientation = simd_quaternion(motion.angle + _elapsed * motion.spin, axis);
        const float size = motion.size * (1 - Smooth((_elapsed / motion.life - .72f) / .28f));
        fragment.simdScale = (simd_float3){size, size, size};
    }
    return YES;
}
@end
