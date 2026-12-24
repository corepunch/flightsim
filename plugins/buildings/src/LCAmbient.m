#import "LCBuilding.h"

// SceneKit combines shader snippets by stage. Keep the existing arguments,
// varyings, transparency flags and surface work when extending a material.
NSString *LCShaderExtension(NSString *source, NSString *section, NSString *declarations, NSString *body) {
    NSMutableString *shader = [(source ?: @"") mutableCopy];
    if (![shader containsString:@"#pragma body"]) [shader insertString:@"#pragma body\n" atIndex:0];
    if (declarations.length) {
        NSRange where = [shader rangeOfString:section];
        if (where.location==NSNotFound)
            [shader insertString:[NSString stringWithFormat:@"%@\n%@\n",section,declarations] atIndex:0];
        else [shader insertString:[@"\n" stringByAppendingString:declarations] atIndex:NSMaxRange(where)];
    }
    [shader appendFormat:@"\n%@\n",body];
    return shader;
}

void LCUseVertexVisibility(SCNMaterial *material, BOOL painted) {
    @synchronized(material) {
        NSMutableDictionary *shaders = [material.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
        NSString *geometry = shaders[SCNShaderModifierEntryPointGeometry];
        if ([geometry containsString:@"out.lcSkyVisibility ="]) return;
        // Generic mesh: R is sky visibility after semantic unpacking. Painted
        // fascia: RGB is true albedo, A is visibility, never material opacity.
        NSString *read = painted ?
            @"out.lcPaint = _geometry.color.rgb; out.lcSkyVisibility = saturate(_geometry.color.a); _geometry.color = float4(1.0);" :
            @"out.lcSkyVisibility = saturate(_geometry.color.r); _geometry.color = float4(1.0);";
        NSString *varyings = painted ? @"float lcSkyVisibility;\nfloat3 lcPaint;" : @"float lcSkyVisibility;";
        shaders[SCNShaderModifierEntryPointGeometry] = LCShaderExtension(geometry,@"#pragma varyings",varyings,read);
        if (![material.lightingModelName isEqual:SCNLightingModelConstant]) {
            // With SceneKit's classic lighting models ambientOcclusion also
            // attenuates direct lighting. Use the independent ambient reflectance
            // instead. Layers may multiply its initially white value (e.g. leaves).
            material.locksAmbientWithDiffuse = NO;
            material.ambient.contents = [LCColor whiteColor];
            NSString *light = @"_surface.ambient.rgb *= _surface.diffuse.rgb * in.lcSkyVisibility;";
            if (painted) light = [@"_surface.diffuse.rgb *= in.lcPaint;\n" stringByAppendingString:light];
            shaders[SCNShaderModifierEntryPointSurface] = LCShaderExtension(shaders[SCNShaderModifierEntryPointSurface],nil,nil,light);
        }
        material.shaderModifiers = shaders;
    }
}
