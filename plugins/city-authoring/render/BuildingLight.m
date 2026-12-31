#import "CityRender.h"
#import "../../city/src/City.h"

static NSString *const TreeLighting =
    @"\n"
    @"float3 facadePoint = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;\n"
    @"float2 footprint = (facadePoint.xz-treeShadeBounds.xy) / treeShadeBounds.zw;\n"
    @"float levelY = (facadePoint.y/2.0+0.5)/16.0;\n"
    @"constexpr sampler treeSampler(filter::linear,address::clamp_to_zero);\n"
    @"float crown = treeShade.sample(treeSampler,float3(footprint,levelY)).r;\n"
    @"_surface.ambient.rgb *= 1.0-crown*float3(0.58,0.37,0.64);\n";

enum { TreeSide = 512, TreeLayers = 16 };

typedef struct {
    simd_float3 center;
    float radius;
    simd_int2 first, end;
} LCCrown;

static SCNMaterialProperty *CanopyVolume(LCCityMap *city) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor new];
    descriptor.textureType=MTLTextureType3D;
    descriptor.pixelFormat=MTLPixelFormatR8Unorm;
    descriptor.width=descriptor.height=TreeSide;
    descriptor.depth=TreeLayers;
    descriptor.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[device newTextureWithDescriptor:descriptor];
    if (!texture) return nil;
    texture.label=@"Building canopy shade";

    simd_float2 low=city.low, pitch=(city.high-low)/(float)TreeSide;
    NSMutableData *crowns=[NSMutableData data];
    float tops[6]={0};
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) {
        for (LCFixture *fixture in [city fixturesForKey:key]) {
            if (fixture.kind!=LCFixtureTree && fixture.kind!=LCFixturePalm) continue;
            NSUInteger model=(fixture.treeModel+(fixture.kind==LCFixturePalm ? 3 : 0))%6;
            if (!tops[model]) tops[model]=LCStreetTreeTop(city.roots,model);
            float height=tops[model]*fixture.scale;
            simd_float3 center=fixture.position+(simd_float3){0,.72f*height,0};
            float radius=fminf(height*1.12f,12);
            simd_float2 first=simd_clamp(LCFloor2((center.xz-radius-low)/pitch),0.f,(float)TreeSide);
            simd_float2 end=simd_clamp(LCCeil2((center.xz+radius-low)/pitch),0.f,(float)TreeSide);
            LCCrown crown={center,radius,{(int)first.x,(int)first.y},{(int)end.x,(int)end.y}};
            [crowns appendBytes:&crown length:sizeof(crown)];
        }
    }

    // replaceRegion consumes the source synchronously. Reuse one R8 plane
    // instead of keeping a second, CPU-side copy of the complete volume.
    const LCCrown *items=crowns.bytes;
    NSUInteger plane=TreeSide*TreeSide;
    NSMutableData *shade=[NSMutableData dataWithLength:plane];
    uint8_t *pixels=shade.mutableBytes;
    for (int y=0;y<TreeLayers;++y) {
        memset(pixels,0,plane);
        for (NSUInteger i=0;i<crowns.length/sizeof(*items);++i) {
            LCCrown c=items[i];
            float rise=y*2.f-c.center.y;
            if (fabsf(rise)>=c.radius) continue;
            for (int z=c.first.y;z<c.end.y;++z) for (int x=c.first.x;x<c.end.x;++x) {
                simd_float2 ground=low+((simd_float2){x,z}+.5f)*pitch;
                float d2=simd_distance_squared(ground,c.center.xz);
                float weight=1-(d2+rise*rise)/(c.radius*c.radius);
                if (weight<=0) continue;
                size_t at=z*TreeSide+x;
                pixels[at]=MAX(pixels[at],(uint8_t)(255*weight*weight));
            }
        }
        [texture replaceRegion:MTLRegionMake3D(0,0,y,TreeSide,TreeSide,1) mipmapLevel:0 slice:0
                     withBytes:pixels bytesPerRow:TreeSide bytesPerImage:plane];
    }
    return [SCNMaterialProperty materialPropertyWithContents:texture];
}

// The canopy transform is identical for the entire palette. A numeric
// modifier argument costs a separate Metal buffer per material, whereas
// all of these materials can bind the same immutable texture.
static SCNMaterialProperty *CanopyRegion(id<MTLDevice> device,simd_float2 low,simd_float2 span) {
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float
        width:1 height:1 mipmapped:NO];
    descriptor.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[device newTextureWithDescriptor:descriptor];
    if (!texture) return nil;
    simd_float4 bounds=simd_make_float4(low,span);
    [texture replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&bounds bytesPerRow:sizeof(bounds)];
    return [SCNMaterialProperty materialPropertyWithContents:texture];
}

NSArray<SCNMaterial *> *LCBuildingLightPalette(NSArray<SCNMaterial *> *materials,LCCityMap *city) {
    simd_float2 low=city.low, span=city.high-low;
    __block SCNMaterialProperty *volume=nil,*region=nil;
    __block NSString *lighting=TreeLighting;
    __block BOOL attempted=NO;
    NSValue *bounds = [NSValue valueWithSCNVector4:SCNVector4Make(low.x,low.y,span.x,span.y)];
    // Preserve identity sharing from the source palette. Never merge distinct
    // mutable materials merely because their shader text or albedo matches.
    NSMapTable *litBySource=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsWeakMemory
                                                   valueOptions:NSPointerFunctionsWeakMemory];
    LCMaterialSlots *lit=[[LCMaterialSlots alloc] initWithCount:materials.count resolve:^SCNMaterial *(NSArray *slots,NSUInteger slot) {
        SCNMaterial *source=materials[slot];
        if ([source.lightingModelName isEqual:SCNLightingModelConstant]) return source;
        if (!attempted) {
            attempted=YES;
            @autoreleasepool {
                volume=CanopyVolume(city);
                if (volume) region=CanopyRegion([(id<MTLTexture>)volume.contents device],low,span);
                if (region) lighting=[@"\nfloat4 treeShadeBounds = canopyRegion.read(uint2(0));\n" stringByAppendingString:TreeLighting];
            }
        }
        if (!volume) return source;
        SCNMaterial *material=[litBySource objectForKey:source];
        if (material) return material;
        material = [source copy];
        NSMutableDictionary *modifiers = [material.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
        modifiers[SCNShaderModifierEntryPointSurface] = LCShaderExtension(modifiers[SCNShaderModifierEntryPointSurface],
            @"#pragma arguments",region ? @"texture3d<float> treeShade;\ntexture2d<float> canopyRegion;" :
                @"texture3d<float> treeShade;\nfloat4 treeShadeBounds;",lighting);
        material.shaderModifiers = modifiers;
        [material setValue:volume forKey:@"treeShade"];
        if (region) [material setValue:region forKey:@"canopyRegion"];
        else [material setValue:bounds forKey:@"treeShadeBounds"];
        [litBySource setObject:material forKey:source];
        return material;
    }];
    if ([materials isKindOfClass:LCMaterialSlots.class])
        lit.canonicalSlot=((LCMaterialSlots *)materials).canonicalSlot;
    return lit;
}
