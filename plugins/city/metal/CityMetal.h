#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CGImage.h>
#import <Metal/Metal.h>
#import <simd/simd.h>

@class LCCityMap;
@protocol HCityGate;

// MARK: - City frame and material bindings
typedef struct {
    simd_float4x4 viewTransform,inverseViewTransform,projection;
    simd_float4 ambient,sun,fill,sunDirection,fillDirection,fogColor,fog;
    float time;
    float night,reflection,windows;
} RCFrame;
typedef struct { simd_float4x4 modelViewTransform,normalTransform; simd_float2 shutter; } RCNode;
typedef struct {
    simd_float4 tint,ambient,multiply,emission,uv0,uv1,params;
    simd_float4 args[12];
} RCUniforms;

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
// Generated meshes can store an exact color table between their rows and
// triangle indices. Free palette.codes after copying its bytes to the mesh.
typedef struct { uint16_t *codes; uint8_t *colors; uint32_t bytes; } RCVertexPalette;
RCVertexPalette RCIndexColors(RCPMeshHeader *header,RCPackChannel color);
void RCWriteVertices(uint8_t *rows,const RCPMeshHeader *header,RCPackChannel position,RCPackChannel normal,
                     RCPackChannel uv,RCPackChannel color,const uint16_t *codes);
enum { RCPWideUV=1, RCPWhite=2, RCPHalfColor=4, RCPFloatColor=8, RCPByteColor=16, RCPGray=32, RCPIndexedColor=64 };
enum { RCPGlobal=0,RCPBase=1,RCPDetail=2,RCPBuilding=3,RCPGround=4,RCPRoad=5 };

// MARK: - City pack v1, little endian
enum { RCPMagic=0x4c434d31 };
typedef struct {
    uint32_t magic,columns,rows,sky;
    uint32_t meshCount,itemCount;
    simd_float2 origin;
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

_Static_assert(sizeof(RCPMeshHeader)==52 && offsetof(RCPMeshHeader,stride)==50,"Packed vertex decoder ABI");

// MARK: - Visibility of indexed model ranges
// Query only existing rigid models. Use the same positions, matrices and
// depth test as the color pass. Each bit covers 256 complete triangles.
// Small parts keep the object test. For a larger part than one mask, or
// when the per-frame budget runs out, keep the full draw as well.
enum { RCRangeIndices=3*256, RCRangeBits=16, RCRangeBudget=256 };
static inline unsigned RCRangeCount(RCPPart part) {
    if (part.count<2*RCRangeIndices || part.count>RCRangeBits*RCRangeIndices) return 0;
    return (part.count+RCRangeIndices-1)/RCRangeIndices;
}

static inline uint16_t RCVisibleRanges(RCPPart part,const uint64_t **samples) {
    if (!*samples) return UINT16_MAX;
    unsigned n=RCRangeCount(part);
    if (!n) return UINT16_MAX;
    uint16_t mask=0;
    for (unsigned i=0;i<n;i++) if ((*samples)[i]) mask|=1u<<i;
    *samples+=n;
    return mask;
}

// Preserve index order and turn adjacent visible ranges back into one draw.
static inline RCPPart RCNextRun(RCPPart part,uint16_t *mask) {
    if (*mask==UINT16_MAX) {
        *mask=0;
        return part;
    }
    // The caller consumed zero masks. The high 16 bits of the inverted
    // word guarantee a terminating zero in the visible run.
    unsigned first=__builtin_ctz(*mask);
    unsigned end=first+__builtin_ctz(~((unsigned)*mask>>first));
    *mask&=UINT32_MAX<<end;
    part.offset+=first*RCRangeIndices*part.width;
    part.count=MIN(end*RCRangeIndices,part.count)-first*RCRangeIndices;
    return part;
}

// MARK: - Directional light interactions
typedef struct { uint16_t a,b,c; } RCFace;
typedef id<MTLBuffer> (^RCShadowAllocate)(NSUInteger);
@class RCMetalMaterials;
@interface RCShadowMesh : NSObject
@property(nonatomic,readonly) NSUInteger vertexCount;
- (void)updatePositions:(const simd_float3 *)points count:(NSUInteger)n;
+ (instancetype)points:(const simd_float3 *)points count:(NSUInteger)n
                 faces:(const RCFace *)faces count:(NSUInteger)m closed:(BOOL)closed;
+ (instancetype)packed:(const RCPMeshHeader *)mesh bytes:(NSUInteger)bytes materials:(RCMetalMaterials *)materials;
+ (instancetype)prism:(const simd_float2 *)xz count:(NSUInteger)n roof:(const uint16_t *)roof
                count:(NSUInteger)indices top:(float)top bottom:(float)bottom;
@end
@interface RCSunVolume : NSObject
@property(nonatomic,readonly) NSUInteger bytes,triangles;
- (void)draw:(id<MTLRenderCommandEncoder>)encoder;
@end
@interface RCShadowBatch : NSObject
@property(nonatomic,readonly) NSUInteger vertexCount;
- (void)reset;
- (void)resetWithSun:(simd_float3)sun;
- (instancetype)initWithSun:(simd_float3)sun;
- (void)add:(RCShadowMesh *)mesh transform:(simd_float4x4)transform;
- (void)add:(RCShadowMesh *)mesh transform:(simd_float4x4)transform shutter:(simd_float2)shutter;
- (BOOL)isClosed;
- (RCSunVolume *)upload:(RCShadowAllocate)allocate;
@end

@interface LCWalkerProxy : NSObject
@property(nonatomic,readonly) RCShadowMesh *mesh;
- (instancetype)initWithJointNames:(NSArray<NSString *> *)names;
- (void)pose:(const simd_float3 *)joints;
@end

enum { LCWindowShardMaterialSlot=45 };
@interface RCPlanGeometry : NSObject
- (BOOL)canDeferWithMaterials:(RCMetalMaterials *)materials;
- (instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city world:(const RCPWorld *)world;
- (void)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
          allocate:(void *(^)(NSUInteger size))allocate;
- (void)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
         shadows:(NSArray<RCShadowMesh *> * __autoreleasing *)shadows
        allocate:(void *(^)(NSUInteger size))allocate;
- (NSArray<RCShadowMesh *> *)shadowMeshesForItem:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level;
- (void)generateWindowShardsAt:(float)time allocate:(void *(^)(NSUInteger size))allocate;
@end
uint8_t RCPlanLevel(uint8_t previous,float distance);
typedef struct {
    uint64_t vertices,indices,heaps,textures,targets,activeMeshes,indexFile;
    uint64_t geometry,heapUsed,skyIndices,shadow,uniforms,drawList,modelBytes;
    uint64_t vertexCount,indexCount,colorTables;
    uint64_t colorTriangles,shadowTriangles,volumeBytes,vehicleTriangles,personTriangles;
    uint32_t buildings,props,people,vehicles,cutoutTriangles;
    uint32_t terrain,detail,entered,exited,programs,textureCount,drawCalls,shadowCalls;
} RCPStats;
// Opaque actors and scenery write both lighting outcomes and the same receiver depth.
static inline void LCCityAttachments(MTLRenderPipelineDescriptor *p) {
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    p.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;
    p.colorAttachments[0].pixelFormat=p.colorAttachments[1].pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    p.colorAttachments[2].pixelFormat=MTLPixelFormatR32Float;
    for (unsigned i=0;i<3;i++) p.colorAttachments[i].writeMask=MTLColorWriteMaskNone;
}

// MARK: - Compiled materials
typedef struct { uint16_t vertex,fragment; } RCPFunctions;
_Static_assert(sizeof(RCPFunctions)==4,"Unexpected shader index layout");

// The Metal material table is little endian. Records follow the header in
// count order, then packed map indices and a 16-byte aligned uniform pool.
#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error City pack requires a little-endian host
#endif
enum { RCImage=0, RCFloorPans=1, RCWindowMask=2 };
enum { RCPMaterialMagic=0x324d4352, RCPCullMask=3, RCPBlend=4, RCPCutout=8, RCPWritesDepth=16, RCPDisplaced=32, RCPDiscard=64 };
typedef struct {
    uint32_t magic;
    uint16_t textures,programs,samplers,materials,maps,uniforms;
} RCPMaterialHeader;
typedef struct {
    uint32_t offset,length;
    uint16_t width,height,depth,arrayLength,format;
    uint8_t type,mips,block,bytes;
    uint16_t role;
} RCPTexture;
typedef struct { RCPFunctions functions; uint8_t blend,writesDepth; } RCPPipeline;
typedef struct { uint8_t wrapS,wrapT,mip,anisotropy; } RCPSampler;
typedef struct {
    uint16_t pipeline,uniforms,firstMap;
    uint8_t mapCount,sampler,flags,mipLimit;
} RCPMaterial;
_Static_assert(sizeof(RCPMaterialHeader)==16 && sizeof(RCPTexture)==24 && sizeof(RCPPipeline)==6 &&
               sizeof(RCPSampler)==4 && sizeof(RCPMaterial)==10 && sizeof(RCUniforms)==304,"Metal table ABI");

// Unused plan slots have no material. A displaced or unknown generated
// surface needs its geometry before testing visibility against its bounds.
static inline BOOL RCPlanPaletteCanDefer(NSData *slots,const RCPMaterial *materials,NSUInteger count) {
    NSUInteger length=slots.length;
    if (!length || length%sizeof(uint32_t)) return NO;
    const uint8_t *bytes=slots.bytes;
    for (NSUInteger i=0;i<length;i+=sizeof(uint32_t)) {
        uint32_t slot;
        memcpy(&slot,bytes+i,sizeof(slot));
        if (slot!=UINT32_MAX && (slot>=count || (materials[slot].flags&RCPDisplaced))) return NO;
    }
    return YES;
}

typedef struct {
    __unsafe_unretained id<MTLRenderPipelineState> pipeline;
    __unsafe_unretained id<MTLSamplerState> sampler;
    const uint16_t *maps;
    id<MTLTexture> __strong const *textures;
} RCBindings;
@interface RCMetalMaterials : NSObject
@property(nonatomic,readonly) id<MTLLibrary> library;
@property(nonatomic,readonly) id<MTLBuffer> uniforms;
@property(nonatomic,readonly) NSUInteger uniformStride;
- (instancetype)initWithDevice:(id<MTLDevice>)device directory:(NSString *)directory;
- (RCPMaterial)material:(uint32_t)materialID;
- (BOOL)canDeferPalette:(NSData *)slots;
- (simd_float2)uvPerTexel:(uint32_t)materialID;
- (void)request:(uint32_t)materialID texelPixels:(float)pixels;
- (RCBindings)bindings:(uint32_t)materialID;
- (id<MTLTexture>)texture:(uint32_t)textureID;
- (void)beginFrameWithFloor:(id<MTLTexture>)texture windows:(BOOL)windows;
- (void)endFrame;
- (uint64_t)textureBytes;
- (void)collectMemory:(RCPStats *)stats;
@end

// MARK: - Vehicle receivers
NSData *LCBuildFloorPanGrid(NSData *poses);
@interface LCMetalFloorPans : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
- (void)update:(NSData *)poses;
- (id<MTLTexture>)textureForCommandBuffer:(id<MTLCommandBuffer>)commands;
@end

// MARK: - Live signal banks
enum { LCSignalPackMagic=0x4c435331, LCSignalPaintCount=5 };
typedef struct { uint32_t magic,count,paint[LCSignalPaintCount]; } LCSignalPack;
typedef struct { uint32_t item,junction; int8_t stage; uint8_t reserved[3]; } LCSignalPackBank;
@interface LCMetalSignals : NSObject
- (instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city;
- (void)updateTime:(float)time;
- (uint32_t)resolveMaterial:(uint32_t)material item:(uint32_t)item;
@end

// MARK: - Local city lighting
enum {
    LCMetalStreetLightLimit=6, LCMetalHeadlightCount=2,
    LCMetalLightLimit=LCMetalStreetLightLimit+LCMetalHeadlightCount
};
typedef NS_ENUM(uint8_t, LCMetalLampKind) {
    LCMetalLampOmni, LCMetalLampSpot, LCMetalLampTunnel, LCMetalLampHeadlight
};
typedef struct {
    simd_float3 point,direction;  // World-space socket and direction toward a spot source.
    float intensity;
    LCMetalLampKind kind;
} LCMetalLamp;
typedef struct {
    simd_float3 color,linearColor;
    float start,end,exponent,inner,outer;
} LCMetalLampStyle;
typedef struct {
    uint32_t count;
    LCMetalLamp lamps[LCMetalLightLimit];
} LCMetalLampList;

LCMetalLampStyle LCMetalStyleForLamp(LCMetalLampKind kind);

typedef struct {
    simd_float4 pointRadius,colorStart,directionExponent,cone;
} LCMetalLocalLight;
typedef struct {
    uint32_t count,reserved[3];
    LCMetalLocalLight lights[LCMetalLightLimit];
} LCMetalLightFrame;

_Static_assert(sizeof(LCMetalLightFrame)==528,"City local light Metal ABI");
void LCMetalEncodeLights(const LCMetalLampList *list,simd_float4x4 view,LCMetalLightFrame *frame);

@interface LCMetalLights : NSObject
- (instancetype)initWithCity:(LCCityMap *)city;
- (void)updateEye:(simd_float3)eye time:(float)time strength:(float)strength lamps:(LCMetalLampList *)list;
@end



// A caster can be out of view. Intersect its swept box with the camera
// frustum shortened to the directional light's receiver range.
typedef struct { simd_float4 planes[6]; simd_float3 sun; float floorY; } LCShadowView;
static inline BOOL LCShadowVisible(const LCShadowView *view,simd_float3 center,simd_float3 extent) {
    float enter=0,exit=fmaxf(0,(center.y+extent.y-view->floorY+.25f)/fmaxf(view->sun.y,.001f));
    for (int i=0;i<6;i++) {
        simd_float4 p=view->planes[i];
        float distance=simd_dot(p.xyz,center)+simd_dot(simd_abs(p.xyz),extent)+p.w;
        float rate=-simd_dot(p.xyz,view->sun);
        if (rate<0) exit=fminf(exit,-distance/rate);
        else if (distance<0) {
            if (rate==0) return NO;
            enter=fmaxf(enter,-distance/rate);
        }
        if (enter>exit) return NO;
    }
    return YES;
}

// MARK: - Actor silhouettes
enum { LCShadowVehicle=0x40, LCShadowPerson=0x80, LCShadowActor=LCShadowVehicle|LCShadowPerson };
@protocol MeshShadowPose;
@interface LCActorVolumes : NSObject
@property(nonatomic,readonly) RCSunVolume *people,*vehicles;
@property(nonatomic,readonly) NSUInteger personCount,vehicleCount;
- (void)beginWithView:(const LCShadowView *)view;
- (void)pose:(id<MeshShadowPose>)provider transform:(simd_float4x4)transform;
- (void)vehicle:(NSData *)positions faces:(NSData *)faces transform:(simd_float4x4)transform;
- (void)finish:(RCShadowAllocate)allocate;
@end

// MARK: - Directional shadow pass
@interface LCVolumePass : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library;
- (void)prepare:(MTLRenderPassDescriptor *)pass;
- (void)beginReceivers:(id<MTLRenderCommandEncoder>)encoder;
- (void)beginLeaves:(id<MTLRenderCommandEncoder>)encoder frame:(const RCFrame *)frame;
- (void)resolve:(id<MTLRenderCommandEncoder>)encoder actors:(LCActorVolumes *)actors
          world:(NSArray<RCSunVolume *> *)world clip:(simd_float4x4)clip extrusion:(simd_float4)extrusion;
@end

// MARK: - Live city
typedef struct {
    simd_float4x4 eye,projection;
    simd_float3 sunDirection;
    simd_float4 ambient,sun,fill,fillDirection,fogColor,fog;
    simd_float4 sky[4];
    float clock,night,reflection,windows;
    float shadowDistance,viewDistance;
    LCMetalLampList lamps;
} LCMetalView;

// MARK: - Metal actors
// Rigid vertices are float3, snorm8x4, half2, unorm8x4. Posed meshes
// use the compute result (packed float3 position and normal) and a shared
// static stream of float2 UV and unorm8x4 colour. Indices are local UInt16.
#include "ActorFlags.metalh"
typedef struct {
    simd_float4 tint, emission, params; // linear RGB + opacity, then specular, gloss, reflection and reserve
    simd_float4x4 panel;
    uint32_t flags;
} LCActorSurface;
typedef struct {
    __unsafe_unretained id diffuse, environment, detail, badge, wear, shade;
} LCActorMaps;
@class LCActorBatch;
@protocol LCActorSource <NSObject>
- (void)submitActors:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows;
@end
@interface LCActorBatch : NSObject
@property(nonatomic,readonly) NSUInteger drawCalls, triangles;
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library;
- (void)prepare:(id<MTLCommandBuffer>)commands frame:(const RCFrame *)frame
         source:(id<LCActorSource>)source shadows:(LCActorVolumes *)shadows allocate:(RCShadowAllocate)allocate;
- (BOOL)visible:(simd_float3)center radius:(float)radius;
// During actor submission, nominate one immutable 2D CGImage near the frustum.
- (void)prefetchImage:(CGImageRef)image;
- (void)submit:(NSData *)vertices skin:(id<MTLBuffer>)skin indices:(NSData *)indices range:(NSRange)range
     transform:(simd_float4x4)transform surface:(LCActorSurface)surface maps:(LCActorMaps)maps
      receiver:(uint32_t)receiver;
- (void)draw:(id<MTLRenderCommandEncoder>)encoder transparent:(BOOL)transparent;
@end
@interface LCMetalCity : NSObject
@property(nonatomic,readonly) id<MTLLibrary> library;
@property(nonatomic,readonly) double visibilityGPUTime;
@property(nonatomic,weak) id<LCActorSource> actorSource;
@property(nonatomic,readonly) LCActorBatch *actorBatch;
- (instancetype)initWithDevice:(id<MTLDevice>)device directory:(NSString *)directory
                          city:(LCCityMap *)city gates:(NSArray<id<HCityGate>> *)gates;
- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom;
- (void)updateVehiclePans:(NSData *)pans;
- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass view:(LCMetalView)view;
- (RCPStats)stats;
@end
