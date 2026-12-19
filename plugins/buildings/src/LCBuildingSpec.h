#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A door the caller places. x is the centre along the street face.
@interface LCDoorSpec : NSObject
@property (nonatomic) float x;
@property (nonatomic) float width;
@property (nonatomic) float height;
+ (instancetype)doorAtX:(float)x;
@end

/// A marquee the caller places. Depth is how far it stands into the street.
/// Rise is the flat metal cap above the sign. Pass nil marquees to keep the photo's own.
@interface LCMarqueeSpec : NSObject
@property (nonatomic) float x;
@property (nonatomic) float width;
@property (nonatomic) float depth;
@property (nonatomic) float rise;
+ (instancetype)marqueeAtX:(float)x width:(float)width depth:(float)depth rise:(float)rise;
@end

/// What a tactics map (or any other caller) asks the generator to build.
/// Openings you leave unset stay where the facade photo painted them.
@interface LCBuildingSpec : NSObject
@property (nonatomic) float width;
@property (nonatomic) float depth;
@property (nonatomic) int floors;
@property (nonatomic) float floorHeight;
@property (nonatomic) uint32_t seed;
/// Texture name, with or without the .jpg suffix. The shaft uses this plate.
@property (nonatomic, copy) NSString *facade;
/// Ground-floor shop photo. Empty leaves a plain ground floor.
@property (nonatomic, copy, nullable) NSString *shop;
/// Side-wall tile. Empty picks a wall from the seed.
@property (nonatomic, copy, nullable) NSString *side;
@property (nonatomic) float garageX;
@property (nonatomic) float garageWidth;
@property (nonatomic) BOOL hasGarage;
/// nil keeps photo doors. An empty list keeps none.
@property (nonatomic, copy, nullable) NSArray<LCDoorSpec *> *doors;
/// nil keeps photo marquees. An empty list keeps none.
@property (nonatomic, copy, nullable) NSArray<LCMarqueeSpec *> *marquees;
+ (instancetype)spec;
@end

NS_ASSUME_NONNULL_END
