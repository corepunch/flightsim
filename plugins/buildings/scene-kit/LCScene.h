#pragma once
#import "../src/LCBuilding.h"
#import <Metal/Metal.h>

SCNMaterial *LCSceneTexture(NSString *file, BOOL tiled);
NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream);
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette);
void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials);

// Explicit role contract at the city renderer boundary. Color/UV unit
// encoding is only eligible for true unit tint/atlas data, not authored
// window contact/atlas codes. Numeric range/error checks still fail closed.
// Pass a nil device for CPU-only readers; the original neutral path is used.
typedef NS_OPTIONS(uint8_t, LCSceneStaticVertexFlags) {
    LCSceneStaticNeedsNormals=1,
    LCSceneStaticUnitColor=2,
    LCSceneStaticUnitUV=4,
};
typedef LCSceneStaticVertexFlags (^LCSceneStaticVertexPolicy)(NSInteger slot, SCNMaterial *material, BOOL balcony);
void LCSceneInstallStaticBuilding(LCBuildingOutput *output,SCNNode *root,NSArray<SCNMaterial *> *materials,
                                  id<MTLDevice> device,LCSceneStaticVertexPolicy policy);

SCNNode *LCScenePhotoLayout(LCPhotoLayout layout, LCBuildingSpec *spec, LCRegionalBuilding *survey,
                            LCTextureCatalog *catalog, LCTexture *podium,
                            LCTexture *shaft, LCTexture *side, LCPalette *palette);
SCNNode *LCSceneDistrict(float width, NSInteger floors, float height, NSString *style, NSString *use,
                         uint32_t seed, BOOL side, LCTextureCatalog *catalog, LCPalette *palette,
                         NSString * __autoreleasing *caption);
