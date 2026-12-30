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
enum { SCIRouteFrames=120, SCITurnFrames=40, SCIShotCount=6 };
static const int SCIShots[SCIShotCount]={0,10,20,30,70,100};
typedef struct { simd_float3 eye,target; } SCPose;
enum { RCWalkFrames=148,RCWalkFPS=30,RCWalkLimit=24 };
typedef struct {
    float x,z,step,phase,ground[RCWalkFrames];
    uint32_t skin;
} RCWalkPath;
static inline SCPose SCIView(int frame) {
    // Turn at the central avenue, cross the next cell and return to origin.
    float yaw=frame<SCITurnFrames ? frame*(float)M_PI/20.f : 0;
    float travel=frame<=SCITurnFrames ? 0 : (40-abs(frame-80))*3.f;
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
// Generated meshes can store an exact color table between their rows and
// triangle indices. Free palette.codes after copying its bytes to the mesh.
typedef struct { uint16_t *codes; uint8_t *colors; uint32_t bytes; } RCVertexPalette;
RCVertexPalette RCIndexColors(RCPMeshHeader *header,RCPackChannel color);
void RCWriteVertices(uint8_t *rows,const RCPMeshHeader *header,RCPackChannel position,RCPackChannel normal,
                     RCPackChannel uv,RCPackChannel color,const uint16_t *codes);
enum { RCPWideUV=1, RCPWhite=2, RCPHalfColor=4, RCPFloatColor=8, RCPByteColor=16, RCPGray=32, RCPIndexedColor=64 };
enum { RCPGlobal=0,RCPBase=1,RCPDetail=2,RCPBuilding=3,RCPGround=4,RCPRoad=5 };

// MARK: - Local city pack, native little-endian layout
enum { RCNoProp=0,RCLamp=1,RCStreetProp=2,RCFirstSedan=3,RCNumberOfSedans=4 };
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
    union { uint16_t building,shadowKind; };
    uint8_t layer,castsShadow;
} RCPItem;
static inline simd_float3 RCPVector(const float *p) {return (simd_float3){p[0],p[1],p[2]};}

_Static_assert(sizeof(RCPMeshHeader)==52 && offsetof(RCPMeshHeader,stride)==50,"Packed vertex decoder ABI");

#ifdef RC_DIRECT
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

// MARK: - Independent Metal runtime
// Populated only by --profile. Timestamps on concurrent workers overlap.
typedef struct {
    uint64_t start,decoded,built,packed,done;
    uint32_t item,cell;
    uint8_t layer,level;
} RCJobTiming;
// MARK: - Directional light interactions
typedef struct { uint16_t a,b,c; } RCFace;
typedef id<MTLBuffer> (^RCShadowAllocate)(NSUInteger);
@interface RCShadowMesh : NSObject
@property(nonatomic,readonly) NSUInteger volumeCapacity;
- (void)updatePositions:(const simd_float3 *)points count:(NSUInteger)n;
+ (instancetype)points:(const simd_float3 *)points count:(NSUInteger)n
                 faces:(const RCFace *)faces count:(NSUInteger)m closed:(BOOL)closed;
+ (instancetype)packed:(const RCPMeshHeader *)mesh bytes:(NSUInteger)bytes;
+ (instancetype)prism:(const simd_float2 *)xz count:(NSUInteger)n roof:(const uint16_t *)roof
                count:(NSUInteger)indices top:(float)top bottom:(float)bottom;
@end
@interface RCSunVolume : NSObject
@property(nonatomic,readonly) NSUInteger bytes,triangles,sideTriangles;
- (void)draw:(id<MTLRenderCommandEncoder>)encoder instances:(NSUInteger)instances;
@end
@interface RCShadowBatch : NSObject
- (void)reset;
- (instancetype)initWithSun:(simd_float3)sun;
- (void)add:(RCShadowMesh *)mesh transform:(simd_float4x4)transform;
- (BOOL)isClosed;
- (RCSunVolume *)upload:(RCShadowAllocate)allocate;
@end
typedef void (^RCVolumeUpload)(RCShadowBatch *batch);

// MARK: - Procedural items
@class RCMetalMaterials;
@interface RCPlanGeometry : NSObject
- (BOOL)canDeferWithMaterials:(RCMetalMaterials *)materials;
- (instancetype)initWithDirectory:(NSString *)directory map:(NSString *)map world:(const RCPWorld *)world;
// Returns the number of balcony slabs in the selected building LOD.
- (uint32_t)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
          timing:(RCJobTiming *)timing volume:(RCVolumeUpload)volume allocate:(void *(^)(NSUInteger size))allocate;
@end
uint8_t RCPlanLevel(uint8_t previous,float distance);
typedef struct {
    uint64_t vertices,indices,heaps,textures,targets,activeMeshes,indexFile;
    uint64_t geometry,heapUsed,skyIndices,shadow,uniforms,drawList,modelBytes;
    uint64_t vertexCount,indexCount,colorTables;
    uint64_t colorTriangles,shadowTriangles;
    uint32_t terrain,detail,entered,exited,programs,textureCount,drawCalls,shadowCalls,slabs;
} RCPStats;
RCSunVolume *RCParkedVolume(NSData *poses,simd_float3 sun,RCShadowAllocate allocate);
// MARK: - Walking character comparison
@interface RCWalkerProxy : NSObject
@property(nonatomic,readonly) RCShadowMesh *mesh;
- (instancetype)initWithJointNames:(NSArray<NSString *> *)names simple:(BOOL)simple;
- (void)pose:(const simd_float3 *)joints;
@end
typedef struct {
    simd_float4x4 model;
    RCPMeshHeader *header;
    uint32_t mesh,offset;
} RCWalkDraw;
@interface RCWalker : NSObject
@property(nonatomic,readonly) NSUInteger count;
@property(nonatomic,readonly) const RCWalkDraw *draws;
@property(nonatomic,readonly) id<MTLBuffer> streams;
@property(nonatomic,readonly) RCSunVolume *volume;
@property(nonatomic,readonly) double shadowMS;
@property(nonatomic) BOOL simpleProxy;
- (instancetype)initWithDirectory:(NSString *)directory sun:(simd_float3)sun crowd:(NSUInteger)count
                             load:(id<MTLBuffer> (^)(uint32_t))load allocate:(RCShadowAllocate)allocate;
- (void)frame:(unsigned)frame shadows:(BOOL)shadows
       verify:(BOOL)verify allocate:(RCShadowAllocate)allocate;
@end
// Diagnostic controls change only GPU submission, after visibility and posing.
typedef NS_OPTIONS(uint8_t, RCShadowOmission) {
    RCOmitBuildings=1, RCOmitParked=2, RCOmitProps=4, RCOmitPeople=8,
    RCOmitCasters=15, RCOmitResolve=16, RCProbePeopleScissor=32,
    RCOmitLamps=64, RCOmitOtherProps=128
};
typedef struct {
    uint32_t model, instances, draws, triangles, sides, bytes;
} RCPropCost;
@interface RCDirect : NSObject
@property(nonatomic) RCShadowOmission omit;
@property(nonatomic) uint32_t omitPropModel;
- (NSData *)propCosts;
- (void)prepareWalker:(NSString *)directory crowd:(NSUInteger)count combined:(BOOL)combined;
- (SCPose)walkFrame:(unsigned)frame shadows:(BOOL)shadows verify:(BOOL)verify;
@property(nonatomic,readonly) RCWalker *walker;
- (void)prepareParkedShadows:(NSString *)directory;
@property(nonatomic) BOOL parkedShadows,propShadows;
@property(nonatomic,readonly) NSUInteger propBytes,propInstances,lampInstances,propDraws,propTriangles;
@property(nonatomic,readonly) NSUInteger lampTriangles,lampSides;
@property(nonatomic,readonly) NSUInteger parkedBytes;
@property(nonatomic,readonly) NSUInteger parkedTriangles;
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory
                           map:(NSString *)map;
- (void)update:(SCPose)pose;
- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass;
- (RCPStats)stats;
- (RCPStats)memoryStats;
- (void)enableProfile;
- (NSDictionary *)generationProfile;
- (double)visibilityGPUTime;
- (NSDictionary *)visibilityAudit;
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
typedef struct { uint16_t vertex,fragment,cutout; } RCPFunctions;
_Static_assert(sizeof(RCPFunctions)==6,"Unexpected shader index layout");

#ifndef RC_DIRECT
@interface RCShader : NSObject
+ (NSData *)writeLibrarySource:(NSString *)path materials:(NSArray<NSDictionary *> *)materials;
+ (RCProgram *)layoutForModifiers:(NSDictionary *)modifiers;
+ (RCProgram *)compileDevice:(id<MTLDevice>)device base:(NSString *)base
                   modifiers:(NSDictionary *)modifiers blend:(BOOL)blend label:(NSString *)label;
@end
#endif
// The Metal material table is little endian. Records follow the header in
// count order, then packed map indices and a 16-byte aligned uniform pool.
#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error City pack requires a little-endian host
#endif
enum { RCPMaterialMagic=0x314d4352, RCPCullMask=3, RCPBlend=4, RCPCutout=8, RCPWritesDepth=16, RCPDisplaced=32, RCPDiscard=64 };
typedef struct {
    uint32_t magic;
    uint16_t textures,programs,samplers,materials,maps,uniforms;
} RCPMaterialHeader;
typedef struct {
    uint32_t offset,length;
    uint16_t width,height,depth,arrayLength,format;
    uint8_t type,mips,block,bytes;
    uint16_t reserved;
} RCPTexture;
typedef struct { RCPFunctions functions; uint8_t blend,reserved; } RCPPipeline;
typedef struct { uint8_t wrapS,wrapT,mip,anisotropy; } RCPSampler;
typedef struct {
    uint16_t pipeline,uniforms,firstMap;
    uint8_t mapCount,sampler,flags,mipLimit;
} RCPMaterial;
_Static_assert(sizeof(RCPMaterialHeader)==16 && sizeof(RCPTexture)==24 && sizeof(RCPPipeline)==8 &&
               sizeof(RCPSampler)==4 && sizeof(RCPMaterial)==10 && sizeof(RCUniforms)==304,"Metal table ABI");

#ifdef RC_DIRECT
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
    __unsafe_unretained id<MTLRenderPipelineState> pipeline,cutout;
    __unsafe_unretained id<MTLSamplerState> sampler;
    const uint16_t *maps;
    id<MTLTexture> __strong const *textures;
} RCBindings;
@interface RCMetalMaterials : NSObject
@property(nonatomic,readonly) id<MTLLibrary> library;
@property(nonatomic,readonly) id<MTLBuffer> uniforms;
@property(nonatomic,readonly) NSUInteger uniformStride;
- (instancetype)initWithDevice:(id<MTLDevice>)device directory:(NSString *)directory volumes:(BOOL)volumes;
- (RCPMaterial)material:(uint32_t)materialID;
- (BOOL)canDeferPalette:(NSData *)slots;
- (void)beginFrameProfile;
- (double)uploadMS;
- (simd_float2)uvPerTexel:(uint32_t)materialID;
- (void)request:(uint32_t)materialID texelPixels:(float)pixels;
- (RCBindings)bindings:(uint32_t)materialID shadow:(BOOL)shadow;
- (id<MTLTexture>)texture:(uint32_t)textureID;
- (void)endFrame;
- (uint64_t)textureBytes;
- (void)collectMemory:(RCPStats *)stats;
- (NSDictionary *)textureAudit:(NSIndexSet *)color shadows:(NSIndexSet *)shadows sky:(uint32_t)sky;
@end
#endif

#ifndef RC_DIRECT
// MARK: - Offline authoring
@class LCCityMap;
void RCWalkCook(NSString *directory,LCCityMap *city,uint32_t (^store)(SCNGeometry *geometry));
NSArray *RCParkedCars(SCNNode *root,LCCityMap *city,NSString *directory,NSString *view);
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
