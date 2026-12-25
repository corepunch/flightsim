#pragma once
#import "../src/LCBuilding.h"

SCNMaterial *LCSceneTexture(NSString *file, BOOL tiled);
NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream);
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette);
void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials);
// The same material/decal installer accepts already cooked residual geometry.
void LCSceneInstallBuildingMeshes(LCMesh * _Nullable shell, LCMesh * _Nullable upper, LCMesh * _Nullable street, LCMesh * _Nullable balconies, SCNNode *root, NSArray<SCNMaterial *> *materials);

SCNNode *LCScenePhotoLayout(LCPhotoLayout layout, LCBuildingSpec *spec, LCRegionalBuilding *survey,
                            LCTextureCatalog *catalog, LCTexture *podium,
                            LCTexture *shaft, LCTexture *side, LCPalette *palette);
SCNNode *LCSceneDistrict(float width, NSInteger floors, float height, NSString *style, NSString *use,
                         uint32_t seed, BOOL side, LCTextureCatalog *catalog, LCPalette *palette,
                         NSString * __autoreleasing *caption);
