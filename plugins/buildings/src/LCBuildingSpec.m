#import "LCBuildingSpec.h"

@implementation LCDoorSpec

+ (instancetype)doorAtX:(float)x {
    LCDoorSpec *door = [[LCDoorSpec alloc] init];
    door.x = x;
    door.width = 1.05f;
    door.height = 2.3f;
    return door;
}

@end

@implementation LCMarqueeSpec

+ (instancetype)marqueeAtX:(float)x width:(float)width depth:(float)depth rise:(float)rise {
    LCMarqueeSpec *marquee = [[LCMarqueeSpec alloc] init];
    marquee.x = x;
    marquee.width = width;
    marquee.depth = depth;
    marquee.rise = rise;
    return marquee;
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
