#pragma once

#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#include "Shared.h"
#import "Shared.h"

// MARK: - ModelInfo

// Collision for the server: a baked capital asset loaded from Models/Capital in
// the game folder (baked from the .obj): its
// parts, bounding radius and subsystems (children named Turret_*, Engine_*,
// Shield_*, Core_*, in file order). Shared by the server, which traces
// against it, and the renderer, which dresses copies of its geometry.
// Thread-safe: the cache may be filled from any queue.
@interface ModelInfo : NSObject

+ (ModelInfo *)capitalAsset:(NSString *)asset;

@property (nonatomic, readonly) NSString *asset;
@property (nonatomic, readonly) NSArray<SCNNode *> *nodes;     // placeholder materials, named after the source materials
@property (nonatomic, readonly) float radius;
@property (nonatomic, readonly) const GameModelInfo *info;

// Subsystem kind of a part node by name, or -1 for hull parts.
+ (int)partKindForName:(NSString *)name;

// Segment test in model space. Ignores parts set in deadParts.
- (BOOL)traceFrom:(simd_float3)a to:(simd_float3)b deadParts:(uint64_t)deadParts
            point:(simd_float3 *)point part:(int *)part;

@end

// MARK: - HullPartTrace

// Intersects one part's triangles in capital space, independently of SceneKit's
// renderer. The fraction is measured along the segment from start to end.
@interface HullPartTrace : NSObject

- (instancetype)initWithNode:(SCNNode *)node part:(int)part;
@property (nonatomic, readonly) int part;
- (BOOL)traceFrom:(simd_float3)start to:(simd_float3)end fraction:(double *)fraction;

@end

// MARK: - SceneAsset

// Loads a baked model, <subdirectory>/<name>.scn on the search path (Models/… in the game folder, (made from
// the .obj sources by build.sh / Tools/BakeModels.m), and returns its
// top-level nodes, detached so they can go straight into another scene.
// Empty if the file is missing or unreadable.
static inline NSArray<SCNNode *> *SceneAssetNodes(NSString *name, NSString *subdirectory) {
    NSURL *url = FSURL(subdirectory, name, @"scn");
    if (!url) return @[];
    NSError *error = nil;
    SCNScene *scene = [SCNScene sceneWithURL:url options:nil error:&error];
    if (!scene) {
        NSLog(@"SceneAsset: %@.scn unreadable: %@", name, error.localizedDescription);
        return @[];
    }
    NSArray<SCNNode *> *nodes = [scene.rootNode.childNodes copy];
    for (SCNNode *n in nodes) [n removeFromParentNode];
    return nodes;
}

// MARK: - PackedModel

// Packed capital meshes share this layout between the baker and the loader.
// A compressed binary plist holds part names, material runs and four vertex streams.
// Positions and UVs are stored as float vectors. Normal and tangent directions
// use quantized low and high byte planes for each channel in each part. A
// constant channel stores only its bounds. Both ends run on little-endian Apple
// platforms.
typedef struct {
    float minimum, maximum;
    uint32_t delta;
} PackedChannel;

enum { PackedModelVersion = 1, PackedStreamCount = 4 };

_Static_assert(sizeof(PackedChannel) == 12, "packed mesh channel header");

static inline unsigned PackedChannelBits(NSUInteger channel) {
    return channel == 2 ? 1 : 10;
}

static inline NSUInteger PackedComponentCount(NSUInteger stream) {
    static const NSUInteger counts[] = {3, 2, 3, 4};
    return counts[stream];
}

static inline NSString *PackedSemantic(NSUInteger stream) {
    switch (stream) {
        case 0: return SCNGeometrySourceSemanticVertex;
        case 1: return SCNGeometrySourceSemanticTexcoord;
        case 2: return SCNGeometrySourceSemanticNormal;
        default: return SCNGeometrySourceSemanticTangent;
    }
}

static inline simd_float2 PackedOctEncode(simd_float3 direction) {
    float sum = simd_reduce_add(simd_abs(direction));
    if (!sum) return simd_make_float2(0, 0);
    simd_float2 xy = direction.xy / sum;
    if (direction.z < 0)
        xy = simd_make_float2(copysignf(1 - fabsf(xy.y), xy.x), copysignf(1 - fabsf(xy.x), xy.y));
    return xy;
}

static inline simd_float3 PackedOctDecode(simd_float2 xy) {
    float z = 1 - fabsf(xy.x) - fabsf(xy.y);
    if (z < 0)
        xy = simd_make_float2(copysignf(1 - fabsf(xy.y), xy.x), copysignf(1 - fabsf(xy.x), xy.y));
    return simd_normalize(simd_make_float3(xy, z));
}

// Reads a complete baked model. An empty result indicates a malformed asset.
NSArray<SCNNode *> *PackedModelNodes(NSData *file);
