#pragma once
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "../../../mesh/MeshPickableAttributes.h"
#import <SceneKit/SceneKit.h>
#import "../../render/CityRender.h"
#import "../static/StaticCity.h"

// MARK: - Production camera comparison
enum { SCIRouteFrames=120, SCIShotCount=6 };
static const int SCIShots[SCIShotCount]={0,10,20,30,70,100};
typedef struct { simd_float3 eye,target; } SCPose;
static inline SCPose SCIView(int frame) {
    // Turn at the central avenue, cross the next cell and return to origin.
    float yaw=frame<40 ? frame*(float)M_PI/20.f : 0;
    float travel=frame<=40 ? 0 : (40-abs(frame-80))*3.f;
    simd_float3 eye={-120,2,65-travel};
    return (SCPose){eye,eye+(simd_float3){-65*sinf(yaw),3,-65*cosf(yaw)}};
}

// MARK: - Mounted geometry
typedef MeshPickableVertex RCVertex;
@interface RCPart : NSObject {
@public
    SCNMaterial *material;
    BOOL alphaTest;
    uint32_t offset,count;
    MTLIndexType type;
}
@end
@interface RCMesh : NSObject {
@public
    SCNGeometry *geometry;
    id<MTLBuffer> data,shading;
    NSUInteger shadeOffset;
    uint32_t shadeWords;
    NSArray<RCPart *> *parts;
}
@end
@interface RCInstance : NSObject {
@public
    RCMesh *mesh;
    simd_float4x4 model;
    simd_float3 low,high;
    BOOL castsShadow;
}
@end
@interface RCStream : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
- (void)prepare:(RCMesh *)mesh;
- (NSArray<RCInstance *> *)update:(SCNNode *)root camera:(SCNNode *)camera;
@end

// MARK: - Materials
@interface RCTextures : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue;
- (id<MTLTexture>)texture:(id)contents;
@end

// MARK: - Offscreen renderer
@interface RCRenderer : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue scene:(SCNScene *)scene root:(SCNNode *)root;
- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass
        camera:(SCNNode *)camera time:(double)time;
@end

typedef struct {
    simd_float4x4 viewTransform,inverseViewTransform,projection,light;
    simd_float4 ambient,sun,fill,sunDirection,fillDirection,fogColor,fog;
    float time;
} RCFrame;
typedef struct { simd_float4x4 modelViewTransform,normalTransform; uint32_t shadeWords; } RCNode;
typedef struct {
    simd_float4 tint,ambient,multiply,emission,uv0,uv1,params;
    simd_float4 args[12];
} RCUniforms;
@interface RCSurface : NSObject {
@public
    id<MTLRenderPipelineState> pipeline,cutout;
    id<MTLSamplerState> sampler;
    NSArray<id<MTLTexture>> *maps;
    RCUniforms uniforms;
    BOOL blend;
}
@end
@interface RCPalette : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device textures:(RCTextures *)textures;
- (RCSurface *)surface:(SCNMaterial *)material;
@end
simd_float4 RCColor(id value,simd_float4 fallback);
