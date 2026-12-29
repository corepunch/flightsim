#pragma once
#import <SceneKit/SceneKit.h>

// Quake II v38 little-endian records shared by the draw and visibility readers.
typedef struct { int32_t offset, length; } Lump;
typedef struct { char magic[4]; int32_t version; Lump lumps[19]; } Header;
typedef struct { char name[24]; Lump data; } BSPXEntry;
typedef struct { float xyz[3]; } BSPPoint;
typedef struct { float n[3], distance; int32_t type; } Plane;
typedef struct { float axes[2][4]; int32_t flags, value; char name[32]; int32_t next; } Texture;
typedef struct { uint16_t plane; int16_t side; int32_t first; int16_t count, texture; uint8_t styles[4]; int32_t light; } Face;
typedef struct { uint16_t vertices[2]; } Edge;
typedef struct { float boundsAndOrigin[9]; int32_t head, first, count; } Model;
typedef struct { int32_t plane,children[2]; int16_t bounds[6]; uint16_t faces[2]; } BSPNode;
typedef struct { int32_t contents; int16_t cluster,area,bounds[6]; uint16_t first,count,brushes[2]; } BSPLeaf;

static inline BOOL BSPRange(int64_t start,int64_t count,int64_t limit) {
    return start>=0 && count>=0 && start<=limit && count<=limit-start;
}
BOOL BSPReadExtensions(NSData *file, const BSPXEntry **entries, int32_t *count);
// Shared Q2/Q3 static batch membership. Geometry nodes stay independent;
// packed cluster rows are render-time data, not a second map/PVS. A NULL
// camera row means outside the clustered world (all registered batches).
@interface BSPVisibilityBatches : NSObject
- (void)registerNode:(SCNNode *)node clusters:(NSIndexSet *)clusters;
- (uint32_t)registerClusters:(NSIndexSet *)clusters;
- (const uint8_t *)hiddenGroups;
- (void)finishRegistration;
- (void)applyVisibleBits:(const uint8_t *)row byteCount:(NSUInteger)bytes;
@end

@interface BSPVisibility : NSObject
- (instancetype)initWithFile:(NSData *)file head:(int)head;
- (NSIndexSet *)clustersForFace:(NSUInteger)face;
- (void)registerNode:(SCNNode *)node clusters:(NSIndexSet *)clusters;
// Per-face clusters are needed only while static batches are built.
- (void)finishRegistration;
- (void)updateAtMapPoint:(simd_float3)point;
@end
