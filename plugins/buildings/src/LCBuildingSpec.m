#import "LCBuilding.h"

@implementation LCDoorSpec

+ (instancetype)doorAtX:(float)x {
    LCDoorSpec *door = [[LCDoorSpec alloc] init];
    door.x = x;
    door.width = 1.05f;
    door.height = 2.3f;
    return door;
}

@end

@implementation LCBuildingSpec

+ (instancetype)spec {
    LCBuildingSpec *spec = [[LCBuildingSpec alloc] init];
    spec.width = 12.f;
    spec.depth = 11.f;
    spec.floors = 4;
    spec.floorHeight = 3.3f;
    spec.seed = 1;
    spec.facade = @"facade_windows";
    spec.garageWidth = 3.1f;
    return spec;
}

@end
