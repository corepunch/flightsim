#import "CityRender.h"
#import "../src/City.h"

static NSString *const TreeLighting =
    @"\n"
    @"float3 facadePoint = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;\n"
    @"float streetLight = mix(0.74,1.0,smoothstep(0.0,24.0,facadePoint.y));\n"
    @"float2 footprint = (facadePoint.xz-float2(%g,%g)) / float2(%g,%g);\n"
    @"float levelY = (facadePoint.y/2.0+0.5)/16.0;\n"
    @"constexpr sampler treeSampler(filter::linear,address::clamp_to_zero);\n"
    @"float crown = treeShade.sample(treeSampler,float3(footprint,levelY)).r;\n"
    @"_output.color.rgb *= streetLight * (1.0-crown*float3(0.58,0.37,0.64));\n";

enum { TreeSide = 512, TreeLayers = 16 };

static void AddCrown(uint8_t *shade,simd_float2 low,simd_float2 pitch,simd_float3 foot,float height) {
    simd_float3 center = foot+(simd_float3){0,.72f*height,0};
    float radius = fminf(height*1.12f,12);
    simd_float2 first = simd_clamp(LCFloor2((center.xz-radius-low)/pitch),0.f,(float)TreeSide);
    simd_float2 end = simd_clamp(LCCeil2((center.xz+radius-low)/pitch),0.f,(float)TreeSide);
    for (int z=first.y;z<end.y;++z) {
        for (int x=first.x;x<end.x;++x) {
            simd_float2 ground = low+((simd_float2){x,z}+.5f)*pitch;
            float d2 = simd_distance_squared(ground,center.xz);
            for (int y=0;y<TreeLayers;++y) {
                float rise = y*2.f-center.y;
                float weight = 1-(d2+rise*rise)/(radius*radius);
                if (weight<=0) continue;
                size_t i = (y*TreeSide+z)*TreeSide+x;
                shade[i] = MAX(shade[i],(uint8_t)(255*weight*weight));
            }
        }
    }
}

NSArray<SCNMaterial *> *LCBuildingLightPalette(NSArray<SCNMaterial *> *materials,LCCityMap *city) {
    simd_float2 low = city.low, span = city.high-low, pitch = span/(float)TreeSide;
    NSMutableData *shade = [NSMutableData dataWithLength:TreeSide*TreeSide*TreeLayers];
    uint8_t *pixels = shade.mutableBytes;
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) {
        for (LCFixture *fixture in [city fixturesForKey:key]) {
            if (fixture.kind!=LCFixtureTree && fixture.kind!=LCFixturePalm) continue;
            SCNGeometry *model = LCStreetTree(city.roots,fixture.treeModel+(fixture.kind==LCFixturePalm ? 3 : 0));
            SCNVector3 high;
            if ([model getBoundingBoxMin:NULL max:&high]) AddCrown(pixels,low,pitch,fixture.position,high.y*fixture.scale);
        }
    }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor new];
    descriptor.textureType = MTLTextureType3D;
    descriptor.pixelFormat = MTLPixelFormatR8Unorm;
    descriptor.width = descriptor.height = TreeSide;
    descriptor.depth = TreeLayers;
    descriptor.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    if (!texture) return materials;
    [texture replaceRegion:MTLRegionMake3D(0,0,0,TreeSide,TreeSide,TreeLayers) mipmapLevel:0 slice:0
                 withBytes:pixels bytesPerRow:TreeSide bytesPerImage:TreeSide*TreeSide];
    SCNMaterialProperty *volume = [SCNMaterialProperty materialPropertyWithContents:texture];
    NSString *lighting = [NSString stringWithFormat:TreeLighting,low.x,low.y,span.x,span.y];
    NSMutableArray *palette = [materials mutableCopy];
    for (NSUInteger slot=0;slot<palette.count;++slot) {
        if (slot==4 || slot==LCMeshDeckLight) continue;
        SCNMaterial *material = [palette[slot] copy];
        NSMutableDictionary *modifiers = [material.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
        NSString *fragment = modifiers[SCNShaderModifierEntryPointFragment] ?: @"#pragma arguments\n#pragma body\n";
        fragment = [fragment stringByReplacingOccurrencesOfString:@"#pragma arguments"
                                                       withString:@"#pragma arguments\ntexture3d<float> treeShade;"];
        modifiers[SCNShaderModifierEntryPointFragment] = [fragment stringByAppendingString:lighting];
        material.shaderModifiers = modifiers;
        [material setValue:volume forKey:@"treeShade"];
        palette[slot] = material;
    }
    return palette;
}
