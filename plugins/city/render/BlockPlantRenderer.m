#import "CityRender.h"

static SCNMaterial *PlantMaterial(id image,BOOL foliage) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelLambert;
    material.diffuse.contents = image;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.minificationFilter = SCNFilterModeLinear;
    material.diffuse.magnificationFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 4;
    if (!foliage) return material;
    material.doubleSided = YES;
    material.blendMode = SCNBlendModeReplace;
    material.writesToDepthBuffer = YES;
    material.shaderModifiers = @{
        SCNShaderModifierEntryPointGeometry:
            @"#pragma varyings\n"
            @"float3 foliageNormal;\n"
            @"#pragma body\n"
            @"out.foliageNormal = normalize((scn_node.normalTransform * float4(_geometry.normal, 0.0)).xyz);\n",
        SCNShaderModifierEntryPointSurface:
            @"#pragma arguments\n"
            @"float nightFoliage;\n"
            @"#pragma body\n"
            @"_surface.normal = normalize(in.foliageNormal);\n"
            // Low-poly alpha cards otherwise expose the entire crown to a
            // local street lamp. Approximate mutual leaf occlusion at night.
            @"_surface.diffuse.rgb *= mix(1.0,0.44,nightFoliage);\n",
        SCNShaderModifierEntryPointFragment:
            @"#pragma opaque\n"
            @"#pragma body\n"
            @"if (_output.color.a < 0.435) { discard_fragment(); }\n"
            @"_output.color.a = 1.0;\n",
        SCNShaderModifierEntryPointLightingModel:
            @"#pragma body\n"
            @"float incidence = dot(_surface.normal, _light.direction);\n"
            @"float wrapped = saturate((incidence + 0.45) / 1.45);\n"
            @"float transmitted = 0.24 * saturate(-incidence);\n"
            @"_lightingContribution.diffuse += (wrapped + transmitted) * _light.intensity.rgb;\n",
    };
    [material setValue:@0.f forKey:@"nightFoliage"];
    return material;
}

static NSArray<SCNGeometry *> *PlantKit(NSArray<NSURL *> *roots) {
    static NSMutableDictionary<NSArray *,NSArray<SCNGeometry *> *> *sets;
    static dispatch_once_t once;
    dispatch_once(&once,^{ sets = [NSMutableDictionary dictionary]; });
    NSArray<SCNGeometry *> *models;
    @synchronized (sets) {
        models = sets[roots];
        if (!models) {
            SCNMaterial *bark = PlantMaterial(LCCityImage(roots,@"foliage/street-bark.jpg",0),NO);
            bark.diffuse.wrapT = SCNWrapModeRepeat;
            NSArray *species = @[@"tree",@"palm",@"bush"];
            SCNMaterial *broadleaf=PlantMaterial(LCCityImage(roots,@"foliage/street-foliage.png",0),YES);
            SCNMaterial *palm=PlantMaterial(LCCityImage(roots,@"foliage/palm-frond.png",0),YES);
            NSMutableArray *kit = [NSMutableArray arrayWithCapacity:9];
            for (NSUInteger s=0;s<species.count;++s) {
                SCNMaterial *leaves = s==1 ? palm : broadleaf;
                for (NSUInteger i=0;i<3;++i) {
                    NSString *path = [NSString stringWithFormat:@"foliage/%@%lu",species[s],(unsigned long)i];
                    NSArray<SCNGeometry *> *levels = LCPropModels(roots,path,@{@0:bark,@1:leaves});
                    levels[0].levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:levels[1] worldSpaceDistance:28]];
                    [kit addObject:levels[0]];
                }
            }
            models = kit;
            sets[roots] = models;
        }
    }
    return models;
}
SCNGeometry *LCStreetTree(NSArray<NSURL *> *roots,NSUInteger variant) {
    return PlantKit(roots)[variant%6];
}
SCNGeometry *LCStreetBush(NSArray<NSURL *> *roots,NSUInteger variant) {
    return PlantKit(roots)[6+variant%3];
}
