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

static NSString *PlantPath(NSUInteger slot) {
    NSString *species=slot<3 ? @"tree" : slot<6 ? @"palm" : @"bush";
    return [NSString stringWithFormat:@"foliage/%@%lu",species,(unsigned long)(slot%3)];
}

float LCStreetTreeTop(NSArray<NSURL *> *roots,NSUInteger variant) {
    return LCPropTop(roots,PlantPath(variant%6));
}

// A presentation owns the clock. Mounted cells own the plant geometry,
// including its selectable distant level and shared bark/leaf finishes.
@implementation LCPlantCatalog {
    NSArray<NSURL *> *_roots;
    __weak SCNGeometry *_near[9];
    __weak SCNGeometry *_far[9];
    __weak SCNMaterial *_bark;
    __weak SCNMaterial *_leaves[2];
    float _night;
}
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots {
    if ((self=[super init])) _roots=[roots copy];
    return self;
}
- (void)setNight:(float)night {
    _night=night;
    for (int i=0;i<2;i++) [_leaves[i] setValue:@(night) forKey:@"nightFoliage"];
}
- (SCNGeometry *)distantTree:(NSUInteger)variant {
    return _far[variant%6] ?: [self plant:variant bush:NO].levelsOfDetail.firstObject.geometry;
}
- (SCNGeometry *)plant:(NSUInteger)variant bush:(BOOL)bush {
    NSUInteger slot=bush ? 6+variant%3 : variant%6;
    SCNGeometry *model=_near[slot];
    if (model) return model;
    SCNMaterial *bark=_bark;
    if (!bark) {
        bark=PlantMaterial(LCCityImage(_roots,@"foliage/street-bark.jpg",0),NO);
        bark.name=@"street-bark.jpg";
        bark.diffuse.wrapT=SCNWrapModeRepeat;
        _bark=bark;
    }
    BOOL palm=slot>=3 && slot<6;
    SCNMaterial *leaves=_leaves[palm];
    if (!leaves) {
        NSString *file=palm ? @"foliage/palm-frond.png" : @"foliage/street-foliage.png";
        leaves=PlantMaterial(LCCityImage(_roots,file,0),YES);
        leaves.name=file.lastPathComponent;
        [leaves setValue:@(_night) forKey:@"nightFoliage"];
        _leaves[palm]=leaves;
    }
    NSArray<SCNGeometry *> *levels=LCPropModels(_roots,PlantPath(slot),@{@0:bark,@1:leaves});
    model=levels[0];
    SCNGeometry *distant=_far[slot] ?: levels[1];
    model.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:distant worldSpaceDistance:28]];
    _near[slot]=model;
    _far[slot]=distant;
    return model;
}
@end
