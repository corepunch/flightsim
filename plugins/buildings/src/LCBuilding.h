#import <SceneKit/SceneKit.h>
#import "LCBuildingSpec.h"

@class LCTextureCatalog;
@class LCPalette;
@class LCRandom;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, LCArchetype) {
    LCArchetypeTenement = 0,
    LCArchetypeOffice,
    LCArchetypeTower,
    LCArchetypeWarehouse,
    LCArchetypePub,
    LCArchetypeChurch,
    LCArchetypeCivic
};

/// One low-poly block. Local origin is the center of the street facade, on the ground.
/// +X is along the street, +Y is up, +Z points at the camera. The mass goes to z = -depth.
@interface LCBuilding : NSObject
@property (nonatomic, readonly) SCNNode *node;
@property (nonatomic, readonly) float width;
@property (nonatomic, readonly) float depth;
@property (nonatomic, readonly) float height;
@property (nonatomic, readonly) float crown;
@property (nonatomic, readonly, copy) NSString *kindName;
@property (nonatomic, readonly, copy) NSString *blurb;
@property (nonatomic, readonly, copy) NSString *debugLine;

+ (instancetype)buildingOfArchetype:(LCArchetype)archetype
                            catalog:(LCTextureCatalog *)catalog
                            palette:(LCPalette *)palette
                             random:(LCRandom *)rng
                        fireEscape:(BOOL)fireEscape;

/// Build one block from a caller spec. Photo windows stay. A listed door,
/// garage, or marquee replaces the photo's copy of that feature.
+ (instancetype)buildingWithSpec:(LCBuildingSpec *)spec
                         catalog:(LCTextureCatalog *)catalog
                         palette:(LCPalette *)palette;

/// 0 is closed, 1 is fully raised. No effect when the spec has no garage.
- (void)setGarageOpen:(float)open;
@end

NS_ASSUME_NONNULL_END
