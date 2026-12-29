#pragma once
#import <SceneKit/SceneKit.h>
#import "WorldLighting.h"

NS_ASSUME_NONNULL_BEGIN
// Shared light-grid response for mobile matte surfaces. Material ownership is
// explicit: configure already isolated native character slots, or clone a
// stock actor's bindings while retaining its identical skinner/geometry data.
// This must never be applied to baked static BSP surfaces or emissive fixtures.
void WorldConfigureProbeMaterial(SCNMaterial *material);
NSArray<SCNMaterial *> *WorldProbeMaterials(SCNNode *root);
// Caller owns the ten-value stamp and resets validity on provider replacement.
void WorldPaintProbeMaterials(NSArray<SCNMaterial *> *materials,WorldLightSample sample,
                              float *submitted,bool *submittedValid);
NS_ASSUME_NONNULL_END
