#pragma once
#import "../src/LCBuilding.h"

SCNMaterial *LCSceneTexture(NSString *file, BOOL tiled);
NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream);
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette);
// Only immutable attribute and render-index data. Preparation does not touch SceneKit.
@interface LCPreparedSceneMesh : NSObject
@property(nonatomic, readonly) NSUInteger indexBytes, indexBytesSaved;
@property(nonatomic, readonly) NSUInteger attributeBytes;
- (instancetype)initWithMesh:(LCMesh *)mesh;
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette;
@end

// Immutable render data shared by housing preparation and any mounted nodes.
typedef struct { simd_float3 low, high; BOOL followsCell; } LCGroupBounds;
@interface LCPreparedSceneBuilding : NSObject
@property(nonatomic, readonly) simd_float3 low, high;
@property(nonatomic, readonly) NSUInteger groupCount;
@property(nonatomic, readonly) const LCGroupBounds *groupBounds;
- (void)installOn:(SCNNode *)root palette:(NSArray<SCNMaterial *> *)palette selected:(const uint8_t *)selected;
- (instancetype)initWithOutput:(LCBuildingOutput *)output;
- (void)installOn:(SCNNode *)root palette:(NSArray<SCNMaterial *> *)palette;
@end

void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials);

SCNNode *LCScenePhotoLayout(LCPhotoLayout layout, LCBuildingSpec *spec, LCRegionalBuilding *survey,
                            LCTextureCatalog *catalog, LCTexture *podium,
                            LCTexture *shaft, LCTexture *side, LCPalette *palette);
SCNNode *LCSceneDistrict(float width, NSInteger floors, float height, NSString *style, NSString *use,
                         uint32_t seed, BOOL side, LCTextureCatalog *catalog, LCPalette *palette,
                         NSString * __autoreleasing *caption);
