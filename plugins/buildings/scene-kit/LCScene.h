#pragma once
#import "../src/LCBuilding.h"

SCNMaterial *LCSceneTexture(NSString *file, BOOL tiled);
NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream);
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette);
SCNNode *LCSceneMeshNodeWithIndexPool(LCMesh *mesh, NSArray<SCNMaterial *> *palette, NSHashTable<NSData *> *pool);
// Only immutable attribute and render-index data. Preparation does not touch SceneKit.
@interface LCPreparedSceneMesh : NSObject
@property(nonatomic, readonly) NSUInteger indexBytes, indexBytesSaved, storedIndexBytes;
@property(nonatomic, readonly) NSUInteger attributeBytes, storedAttributeBytes;
- (instancetype)initWithMesh:(LCMesh *)mesh;
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette;
@end

NSArray<SCNMaterial *> *LCSceneBalconyMaterials(void);
void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials);

SCNNode *LCScenePhotoLayout(LCPhotoLayout layout, LCBuildingSpec *spec, LCRegionalBuilding *survey,
                            LCTextureCatalog *catalog, LCTexture *podium,
                            LCTexture *shaft, LCTexture *side, LCPalette *palette);
SCNNode *LCSceneDistrict(float width, NSInteger floors, float height, NSString *style, NSString *use,
                         uint32_t seed, BOOL side, LCTextureCatalog *catalog, LCPalette *palette,
                         NSString * __autoreleasing *caption);

// MARK: - Compact static buildings
@protocol MTLDevice, MTLBuffer;
@interface LCBuildingStreams : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
- (void)install:(LCBuildingOutput *)output root:(SCNNode *)root palette:(NSArray<SCNMaterial *> *)palette;
@property(nonatomic,copy) void (^didResolve)(SCNMaterial *material);
@property(nonatomic,copy) void (^didFallback)(int part,const char *reason);
@end
id<MTLBuffer> LCBuildingVertexBuffer(SCNGeometry *geometry);
