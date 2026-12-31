#import "CityRender.h"
#import "RailInstances.h"
#import <Accelerate/Accelerate.h>
#import "../../buildings/src/LCBuilding.h"

static NSString *OcclusionShader(NSString *base, NSString *rail) {
    NSString *arguments = rail ? @"texture2d<float> floorPans;\ntexture2d<float> railCover;" : @"texture2d<float> floorPans;";
    NSString *body = [NSString stringWithFormat:
@"        float4 roadPoint = scn_frame.inverseViewTransform * float4(_surface.position,1.0);\n"
@"        uint2 cell = uint2(int2(floor(roadPoint.xz / 8.0))) & 31u;\n"
@"        uint bucket = cell.y * 32u + cell.x;\n"
@"        uint2 head = uint2((bucket/4) %% 32u, (bucket/4) / 32u);\n"
@"        uint link = uint(floorPans.read(head)[bucket%%4]);\n"
@"        float visibility = 1.0;\n"
@"        while (link >= 256u) {\n"
@"            uint2 at = uint2(link %% 32u, link / 32u);\n"
@"            float4x4 pan = float4x4(floorPans.read(at),floorPans.read(at+uint2(1,0)),\n"
@"                                    floorPans.read(at+uint2(2,0)),floorPans.read(at+uint2(3,0)));\n"
@"            link = uint(pan[1].w);\n"
@"            float4 local = pan * roadPoint;\n"
@"            float gap = -local.y;\n"
@"            float2 halfPan = float2(pan[0].w,pan[2].w);\n"
@"            if (gap > 0.0 && gap < 1.3 && all(abs(local.xz) < halfPan+1.1)) {\n"
@"                float4 edge = float4(halfPan-local.xz,halfPan+local.xz);\n"
@"                float4 span = edge * rsqrt(edge*edge + max(0.004,gap*gap));\n"
@"                float2 cover = 0.5 * (span.xy + span.zw);\n"
@"                float blocked = cover.x * cover.y * (1.0-smoothstep(0.3,1.3,gap));\n"
@"                visibility *= pow(1.0-saturate(blocked),1.6);\n"
@"            }\n"
@"        }\n"
@"        %@\n"
@"        _surface.ambient.rgb *= max(0.025,visibility);", rail ?: @""];
    return LCShaderExtension(base,@"#pragma arguments",arguments,body);
}

static simd_float2 CoverExtent(LCRailCover cover) {
    return simd_abs(cover.along)*cover.half.y+
           simd_abs((simd_float2){cover.along.y,-cover.along.x})*cover.half.x;
}

static id<MTLTexture> RailShade(NSData *covers,id<MTLDevice> device,simd_float2 *origin,simd_float2 *size) {
    const LCRailCover *cover = covers.bytes;
    NSUInteger count = covers.length/sizeof(*cover);
    if (!count) return nil;
    const unsigned blur = 9;
    const float padding = blur/2+1;
    simd_float2 low = cover[0].center-CoverExtent(cover[0]), high = cover[0].center+CoverExtent(cover[0]);
    for (NSUInteger i=1;i<count;++i) {
        simd_float2 extent = CoverExtent(cover[i]);
        low = simd_min(low,cover[i].center-extent);
        high = simd_max(high,cover[i].center+extent);
    }
    *origin = LCFloor2(low)-padding;
    *size = LCCeil2(high)+padding-*origin;
    NSUInteger width = size->x, height = size->y;
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                                                            width:width height:height mipmapped:NO];
    descriptor.usage = MTLTextureUsageShaderRead;
    if(device.hasUnifiedMemory) {
        descriptor.usage |= MTLTextureUsageRenderTarget;
        descriptor.storageMode=MTLStorageModeShared;
    }
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    if (!texture) return nil;
    NSMutableData *footprint = [NSMutableData dataWithLength:width*height];
    NSMutableData *shade = [NSMutableData dataWithLength:width*height];
    uint8_t *pixels = footprint.mutableBytes;
    if (device.hasUnifiedMemory && LCRailDrawCovers(texture,covers,*origin)) {
        // Reuse the final R8 texture as the intermediate render target.
        // Keep vImage's exact tent kernel, including its rounding at edges.
        [texture getBytes:pixels bytesPerRow:width fromRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0];
    } else for (NSUInteger i=0;i<count;++i) {
        simd_float2 center = cover[i].center-*origin, extent = CoverExtent(cover[i]);
        simd_float2 a = LCFloor2(center-extent), b = LCCeil2(center+extent);
        simd_float2 across = {cover[i].along.y,-cover[i].along.x};
        for (int z=a.y;z<b.y;++z) {
            for (int x=a.x;x<b.x;++x) {
                simd_float2 delta = (simd_float2){x+.5f,z+.5f}-center;
                if (fabsf(simd_dot(delta,across))<=cover[i].half.x &&
                    fabsf(simd_dot(delta,cover[i].along))<=cover[i].half.y) pixels[z*width+x] = 255;
            }
        }
    }
    vImage_Buffer source = {pixels,height,width,width};
    vImage_Buffer destination = {shade.mutableBytes,height,width,width};
    if (vImageTentConvolve_Planar8(&source,&destination,NULL,0,0,blur,blur,0,kvImageEdgeExtend)!=kvImageNoError) return nil;
    [texture replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0 withBytes:shade.bytes bytesPerRow:width];
    return texture;
}

@implementation LCVehicleOcclusion {
    id<MTLDevice> _device;
    NSMapTable<SCNMaterial *,NSString *> *_receivers;
    SCNMaterialProperty *_railMap,*_panMap;
    NSString *_railShader;
    NSData *_previous;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _device = MTLCreateSystemDefaultDevice();
    _receivers = [NSMapTable weakToStrongObjectsMapTable];
    return self;
}

- (SCNMaterial *)receiverForSurface:(SCNMaterial *)material {
    SCNMaterial *surface = [material copy];
    NSMutableDictionary *modifiers = [surface.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *base = modifiers[SCNShaderModifierEntryPointSurface] ?: @"";
    [_receivers setObject:base forKey:surface];
    modifiers[SCNShaderModifierEntryPointSurface] = OcclusionShader(base,_railShader);
    surface.shaderModifiers = modifiers;
    if (_railMap) [surface setValue:_railMap forKey:@"railCover"];
    if (_panMap) [surface setValue:_panMap forKey:@"floorPans"];
    return surface;
}

- (void)bind:(NSMutableArray<SCNMaterial *> *)palette slots:(NSArray<NSNumber *> *)slots {
    for (NSNumber *number in slots) {
        NSUInteger slot=number.unsignedIntegerValue;
        palette[slot]=[self receiverForSurface:palette[slot]];
    }
}

- (void)shadeRail:(NSData *)covers {
    simd_float2 origin,size;
    id<MTLTexture> texture = RailShade(covers,_device,&origin,&size);
    if (!texture) return;
    SCNMaterialProperty *map = [SCNMaterialProperty materialPropertyWithContents:texture];
    NSString *rail = [NSString stringWithFormat:
        @"constexpr sampler coverSampler(filter::linear,address::clamp_to_edge);\n"
         "float2 coverUV = (roadPoint.xz-float2(%g,%g)) / float2(%g,%g);\n"
         "visibility *= 1.0-0.60*railCover.sample(coverSampler,coverUV).r;\n",origin.x,origin.y,size.x,size.y];
    _railShader=rail;
    _railMap=map;
    for (SCNMaterial *surface in _receivers) {
        [surface setValue:map forKey:@"railCover"];
        NSMutableDictionary *modifiers = [surface.shaderModifiers mutableCopy];
        modifiers[SCNShaderModifierEntryPointSurface] = OcclusionShader([_receivers objectForKey:surface],rail);
        surface.shaderModifiers = modifiers;
    }
}

- (void)update:(NSData *)poses {
    NSData *data = LCBuildFloorPanGrid(poses);
    if ([data isEqual:_previous]) return;
    id<MTLTexture> texture = LCNewFloorPanTexture(_device,data);
    if (!texture) return;
    SCNMaterialProperty *map = [SCNMaterialProperty materialPropertyWithContents:texture];
    for (SCNMaterial *surface in _receivers) [surface setValue:map forKey:@"floorPans"];
    _panMap=map;
    _previous = data;
}
@end
