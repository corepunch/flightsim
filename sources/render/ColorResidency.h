#pragma once
#import "TextureImages.h"
#import <SceneKit/SceneKit.h>

// One immutable texture mount, one presentation on its serial scene writer.
// Built-in diffuse and named shader texture inputs have identical asset
// identity, but keep their own material property/sampling state.
@class RenderColorResidency;
typedef id _Nullable (^RenderSourceColorFallback)(NSURL *source);
@interface RenderCookedColorLibrary (Residency)
- (RenderColorResidency *)newResidencyWithIdleBudget:(NSUInteger)bytes fallback:(RenderSourceColorFallback)fallback;
@end
@interface RenderColorResidency : NSObject
- (BOOL)registerDiffuse:(NSURL *)url material:(SCNMaterial *)material;
// Calibration and the old processed fallback belong to this particular plate.
- (BOOL)registerPlate:(NSURL *)url extent:(CGSize)extent material:(SCNMaterial *)m fallback:(RenderSourceColorFallback)oldMaterial;
- (void)copyBindingsFrom:(SCNMaterial *)original to:(SCNMaterial *)copy;
- (void)bindDiffuseOf:(SCNMaterial *)source to:(SCNMaterial *)consumer parameter:(NSString *)name;
// A changed stream owner is prepared, including every prewarmed LOD,
// before it becomes drawable. Independent nested owners are prepared separately.
- (void)prepareNode:(SCNNode *)node;
// Explicit prewarm for a known imminent section; pins exactly those assets.
- (void)prepareMaterials:(NSArray<SCNMaterial *> *)materials owner:(NSObject *)owner;
- (void)releaseOwner:(NSObject *)owner;
// QA validates the complete submitted graph including LOD-only and shader inputs.
- (BOOL)allInputsReadyInNode:(SCNNode *)node;
- (void)trimIdle;
- (NSDictionary<NSString *,NSNumber *> *)statistics;
@end
