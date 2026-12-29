#pragma once
enum { SCDoubleSided=1, SCMonochromeLight=2, SCLand=4, SCSky=8 };
#ifndef __METAL_VERSION__
#include <stdint.h>

// MARK: - Native, temporary snapshot of one mounted static city
// The exporter and both readers run on the same host. Meshes, vertex streams,
// groups and 4-byte-aligned triangle lists precede the shared images.
enum { SCMagic = 0x53434d34 };
typedef struct { uint32_t magic, meshCount, textureCount; } SCHeader;
typedef struct { uint32_t vertexCount, groupCount; } SCMesh;
typedef struct {
    float position[3], uv[2];
    int8_t normal[4];
    uint8_t color[4];
} SCVertex;
_Static_assert(sizeof(SCVertex)==28, "Unexpected vertex layout");
typedef struct {
    uint32_t indexCount, indexWidth, texture, flags;
    float tint[4], uv[6];
} SCGroup;
typedef struct { uint32_t width, height, codec; } SCImage; // RGBA8 or a full BC1/BC7 mip chain

#ifdef __OBJC__
#import <Metal/Metal.h>
#import <simd/simd.h>

// MARK: - Static renderer
enum { SCWidth=1280, SCHeight=768, SCShadowSize=1536 };
typedef struct {
    simd_float4x4 clip, light;
    simd_float4 eye, sun;
} SCFrame;
typedef struct {
    simd_float3 low, high;
    uint32_t firstVertex, count, firstDraw, draws;
} SCBounds;
typedef struct {
    SCGroup group;
    uint32_t offset;
} SCDraw;

@interface SCStaticCity : NSObject {
@public
    id<MTLDevice> device;
    id<MTLLibrary> library;
    id<MTLBuffer> vertices, indices;
    id<MTLTexture> shadow;
    NSArray<id<MTLTexture>> *textures;
    SCBounds *meshes;
    SCDraw *draws;
    uint32_t meshCount, drawCount, triangleCount;
}
@end

void SCRequire(BOOL ok, NSString *description);
SCFrame SCView(float angle);
void SCBakeSun(SCStaticCity *city, id<MTLCommandQueue> queue);
@interface SCCityRenderer : NSObject
- (instancetype)initWithCity:(SCStaticCity *)city;
- (void)encode:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass
         angle:(float)angle time:(double)time;
@end
#endif
#endif
