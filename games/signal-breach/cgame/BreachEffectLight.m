#import "BreachEffectLight.h"

NSString *const BreachEffectLightPositionKey = @"effectPosition";
NSString *const BreachEffectLightColorKey = @"effectColor";

NSString *BreachBakedSurfaceShader(BOOL grille, float lightmapRange) {
    // Tactical shots play in sequence. SceneKit supplies position and normal in view space.
    return [NSString stringWithFormat:
        @"#pragma arguments\n"
         "float4 effectPosition;\nfloat4 effectColor;\n"
         "#pragma body\n%@"
         "float3 movingLight = float3(0);\n"
         "if (effectPosition.w > 0) {\n"
         "    float3 delta = effectPosition.xyz - _surface.position;\n"
         "    float distance2 = dot(delta, delta);\n"
         "    float attenuation = max(0.0, 1.0 - distance2 / (effectPosition.w * effectPosition.w));\n"
         "    float lambert = max(0.0, dot(_surface.normal, delta) * rsqrt(max(distance2, 0.01)));\n"
         "    movingLight = effectColor.rgb * (attenuation * attenuation * lambert);\n"
         "}\n"
         "_surface.diffuse.rgb *= _surface.multiply.rgb * %.6f + min(float3(1.65), movingLight);\n"
         "_surface.multiply = float4(1);",
         grille ? @"if (_surface.diffuse.a < 0.5) discard_fragment();\n" : @"", lightmapRange];
}
