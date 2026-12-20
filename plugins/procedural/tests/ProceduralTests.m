#import "../Procedural.h"
#import <AppKit/AppKit.h>
#import <SceneKit/SceneKit.h>
#import <assert.h>

int main(void) {
    @autoreleasepool {
        SplitMix64 rng = SplitMix64Make(0);
        assert(SplitMix64Next(&rng) == UINT64_C(0x6E789E6AA1B965F4));
        assert(SplitMix64Next(&rng) == UINT64_C(0x06C45D188009454F));

        rng = SplitMix64Make(0);
        assert(SplitMix64Bounded(&rng, 10) == 4);
        assert(SplitMix64Bounded(&rng, 1) == 0);
        rng = SplitMix64Make(0);
        // This bound rejects the first draw. Check the result and stream position.
        assert(SplitMix64Bounded(&rng, UINT64_C(0x8000000000000001)) == UINT64_C(0x03622E8C4004A2A7));
        assert(SplitMix64Next(&rng) == UINT64_C(0xF88BB8A8724C81EC));

        Noise2D *noise = [[Noise2D alloc] initWithSeed:42];
        float sample = [noise noise:.25f y:1.75f period:8];
        assert(sample == [noise noise:8.25f y:-6.25f period:8]);
        assert(sample == [[[Noise2D alloc] initWithSeed:42] noise:.25f y:1.75f period:8]);
        Noise2DCellular cell = [noise cellular:.25f y:1.75f cells:8];
        assert(isfinite(cell.f1) && cell.f1 <= cell.f2);

        ProceduralImage *image = [ProceduralTextures imageWidth:4 height:2 shade:^simd_float3(float u, float v) {
            return simd_make_float3(u, v, .25f);
        }];
        assert(image.size.width == 4 && image.size.height == 2);
        TextureSet *maps = [ProceduralTextures bakeWidth:4 height:2 bump:2 shade:^Texel(float u, float v) {
            Texel texel = TexelMake();
            TexelPaint(&texel, simd_make_float3(u, v, .25f), 1);
            texel.height = u * v;
            return texel;
        }];
        assert(maps.albedo.size.width == 4 && maps.normal.size.height == 2);
        SCNMaterial *material = [maps materialName:@"Fixture" tile:simd_make_float2(2, 4) glow:.5];
        assert(material.diffuse.contents == maps.albedo);
        assert(material.roughness.textureComponents == SCNColorMaskGreen);
        assert(material.normal.contentsTransform.m22 == .25);

        TextMask *mask = [[TextMask alloc] initWithText:@"DEPOT" height:32 tracking:.12f];
        assert(mask.width > 4 && [mask sample:0 t:.5] == 0);
        float coverage = 0;
        for (NSInteger y = 0; y < mask.height; y++)
            for (NSInteger x = 0; x < mask.width; x++)
                coverage += [mask sample:(x + .5f) / mask.width t:(y + .5f) / mask.height];
        assert(coverage > 0);
    }
    return 0;
}
