#pragma once
#import <Foundation/Foundation.h>
#ifndef RC_DIRECT
#import <AppKit/AppKit.h>
#endif
#import <Metal/Metal.h>
#ifndef RC_DIRECT
#import "../../../mesh/MeshPickableAttributes.h"
#import <SceneKit/SceneKit.h>
#import "../../render/CityRender.h"
#endif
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
    BOOL blend,doubleSided,cullFront,writesDepth,alphaTest;
}
@end

// MARK: - Packed city geometry
typedef struct {
    float low[3],extent[3],uvLow[2],uvExtent[2];
    uint32_t vertices,indexBytes;
    uint16_t partCount;
    uint8_t stride,flags;
} RCPMeshHeader;
typedef struct { uint32_t material,offset,count; uint16_t width,noShadow; } RCPPart;
typedef struct { const uint8_t *base; NSUInteger stride,width,count; BOOL floating; } RCPackChannel;
RCPMeshHeader RCVertexLayout(RCPackChannel position,RCPackChannel normal,RCPackChannel uv,RCPackChannel color,
                             uint32_t count,simd_float3 low,simd_float3 high);
void RCWriteVertices(uint8_t *rows,const RCPMeshHeader *header,RCPackChannel position,RCPackChannel normal,
                     RCPackChannel uv,RCPackChannel color);
enum { RCPWideUV=1, RCPWhite=2, RCPHalfColor=4, RCPFloatColor=8, RCPByteColor=16, RCPGray=32 };
enum { RCPGlobal=0,RCPBase=1,RCPDetail=2,RCPBuilding=3,RCPGround=4,RCPRoad=5 };

// MARK: - Local city pack, native little-endian layout
enum { RCPMagic=0x52435032 };
typedef struct {
    uint32_t magic,columns,rows,sky;
    uint32_t meshCount,itemCount;
    simd_float2 origin;
    simd_float4x4 sunWorld;
    simd_float4 ambient,sun,fill,fillDirection,fogColor,fog,horizon;
    float shadowDistance;
} RCPWorld;
typedef struct { uint32_t first,count; } RCPSlice;
typedef struct {
    uint64_t offset;
    uint32_t bytes;
    RCPMeshHeader header;
} RCPMeshInfo;
typedef struct {
    union {
        float transform[4][3];
        struct { float low[3],high[3],planLow[3],planHigh[3]; };
    };
    uint32_t mesh,farMesh;
    float distance;
    uint16_t building;
    uint8_t layer,castsShadow;
} RCPItem;
static inline simd_float3 RCPVector(const float *p) {return (simd_float3){p[0],p[1],p[2]};}

typedef struct {
    simd_float4 low,extent,uv;
    uint32_t stride,flags;
} RCPDecode;

#ifdef RC_DIRECT
// MARK: - Independent Metal runtime
@interface RCPlanGeometry : NSObject
- (instancetype)initWithDirectory:(NSString *)directory map:(NSString *)map world:(const RCPWorld *)world;
- (void)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
        allocate:(void *(^)(NSUInteger size))allocate;
@end
uint8_t RCPlanLevel(uint8_t previous,float distance);
typedef struct {
    uint64_t vertices,indices,heaps,textures,targets,activeMeshes,indexFile;
    uint32_t terrain,detail,entered,exited;
} RCPStats;
@interface RCDirect : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory
                           map:(NSString *)map;
- (void)update:(SCPose)pose;
- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass;
- (RCPStats)stats;
- (NSDictionary *)textureAudit;
@end
#endif

// MARK: - Compiled materials
@interface RCProgram : NSObject {
@public
    id<MTLRenderPipelineState> pipeline,cutout;
    NSArray<NSString *> *maps,*values;
}
@end
@interface RCShader : NSObject
+ (RCProgram *)layoutForModifiers:(NSDictionary *)modifiers;
+ (RCProgram *)compileDevice:(id<MTLDevice>)device base:(NSString *)base
                   modifiers:(NSDictionary *)modifiers blend:(BOOL)blend label:(NSString *)label direct:(BOOL)direct;
@end
typedef struct { uint8_t cull; bool blend,alphaTest; } RCDrawState;
@interface RCMetalMaterials : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory;
- (RCDrawState)state:(uint32_t)materialID;
- (simd_float2)uvPerTexel:(uint32_t)materialID;
- (void)request:(uint32_t)materialID texelPixels:(float)pixels;
- (RCSurface *)surface:(uint32_t)materialID;
- (id<MTLTexture>)texture:(uint32_t)textureID;
- (void)endFrame;
- (uint64_t)textureBytes;
- (NSDictionary *)textureAudit:(NSIndexSet *)color shadows:(NSIndexSet *)shadows sky:(uint32_t)sky;
@end

#ifndef RC_DIRECT
// MARK: - Offline authoring
@class LCCityMap;
@interface RCCookMaterials : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory;
- (uint32_t)materialID:(SCNMaterial *)material;
- (uint32_t)materialID:(SCNMaterial *)material diffuseLimit:(NSUInteger)limit;
- (void)labelMaterial:(uint32_t)material source:(NSString *)source;
- (uint32_t)textureID:(id)contents;
- (void)finish;
@end
NSData *RCWeld(NSData *data);
NSData *RCPackGeometry(SCNGeometry *geometry,uint32_t (^materialID)(SCNMaterial *));
void RCCookWorld(LCCityScenery *scenery,LCCityMap *city,SCNNode *root,
                 RCCookMaterials *materials,NSString *directory,
                 void (^emit)(int32_t cell,RCPItem item,SCNNode *node));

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

@interface RCPalette : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device textures:(RCTextures *)textures;
- (RCSurface *)surface:(SCNMaterial *)material;
@end
simd_float4 RCColor(id value,simd_float4 fallback);
#endif
