#pragma once
#import "CityRender.h"
#import "../src/City.h"

// Metadata only, shared by a presentation's immutable section catalogue.
@interface LCCitySectionVariant : NSObject
@property(nonatomic,readonly) NSInteger key;
@property(nonatomic,readonly) NSArray<NSNumber *> *levels;
- (BOOL)matchesPlans:(NSArray<LCRegionalBuilding *> *)plans levels:(NSArray<NSNumber *> *)levels;
@end

// One detached complete presentation owner, without original selected meshes
// or a second physical world. Once attached, ordinary City fixtures and actors
// remain independently owned by the host. The owner retains the BSP renderer
// rather than relying on SCNNode ownership to keep provider state alive.
@interface LCCookedCitySection : NSObject
@property(nonatomic,readonly) LCCitySectionVariant *variant;
@property(nonatomic,readonly) SCNNode *terrain,*buildings;
@property(nonatomic,readonly,nullable) SCNNode *detail;
@property(nonatomic,readonly) id<WorldRenderer> renderer;
@property(nonatomic,readonly) NSUInteger selectedTriangles,residualTriangles,originalTriangles;
@end

@interface LCCitySectionCatalogue : NSObject
@property(nonatomic,readonly) NSArray<NSNumber *> *keys;
// A missing catalogue is normal. Malformed or stale sections are rejected
// without changing the map's authoritative native renderer or physics.
- (nullable instancetype)initWithCity:(LCCityMap *)city
                              loader:(id<WorldRenderLoaderV1>)loader
                               error:(NSError **)error;
- (nullable LCCitySectionVariant *)variantForKey:(NSInteger)key;
- (nullable LCCookedCitySection *)prepare:(LCCitySectionVariant *)variant
                             streetPalette:(NSArray<SCNMaterial *> *)street
                           buildingPalette:(NSArray<SCNMaterial *> *)building
                                      error:(NSError **)error;
@end
