#import "BreachEffectLight.h"

static NSString *const PositionKeys[] = {
    @"effectPosition0", @"effectPosition1", @"effectPosition2", @"effectPosition3", @"effectPosition4", @"effectPosition5",
};
static NSString *const ColorKeys[] = {
    @"effectColor0", @"effectColor1", @"effectColor2", @"effectColor3", @"effectColor4", @"effectColor5",
};
_Static_assert(sizeof(PositionKeys)/sizeof(PositionKeys[0])==BreachEffectLightLimit,"position binding count");
_Static_assert(sizeof(ColorKeys)/sizeof(ColorKeys[0])==BreachEffectLightLimit,"color binding count");

NSString *BreachEffectLightPositionKey(NSUInteger slot) { return PositionKeys[slot]; }
NSString *BreachEffectLightColorKey(NSUInteger slot) { return ColorKeys[slot]; }

NSString *BreachBakedSurfaceShader(BOOL grille) {
    NSMutableString *shader=[NSMutableString stringWithString:@"#pragma arguments\n"];
    for (NSUInteger i=0;i<BreachEffectLightLimit;++i)
        [shader appendFormat:@"float4 %@;\nfloat4 %@;\n",
            BreachEffectLightPositionKey(i),BreachEffectLightColorKey(i)];
    [shader appendString:@"#pragma body\n"];
    if (grille) [shader appendString:@"if (_surface.diffuse.a < 0.5) discard_fragment();\n"];
    [shader appendString:@"float3 movingLight = float3(0);\n"];
    for (NSUInteger i=0;i<BreachEffectLightLimit;++i) {
        NSString *p=BreachEffectLightPositionKey(i), *c=BreachEffectLightColorKey(i);
        // SceneKit supplies position and normal in view space at this stage.
        [shader appendFormat:
         @"if (%@.w > 0) {\n"
          "    float3 delta = %@.xyz - _surface.position;\n"
          "    float distance2 = dot(delta, delta);\n"
          "    float attenuation = max(0.0, 1.0 - distance2 / (%@.w * %@.w));\n"
          "    float lambert = max(0.0, dot(_surface.normal, delta) * rsqrt(max(distance2, 0.01)));\n"
          "    movingLight += %@.rgb * (attenuation * attenuation * lambert);\n"
          "}\n",p,p,p,p,c];
    }
    [shader appendString:
     @"_surface.diffuse.rgb *= _surface.multiply.rgb + min(float3(1.65), movingLight);\n"
      "_surface.multiply = float4(1);"];
    return shader;
}
