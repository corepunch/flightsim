#import "Checks.h"
#import <Metal/Metal.h>

// A mounted vehicle owns mutable transforms and damage. An immutable factory
// finish must survive cache churn while any car still uses it.
static SCNGeometry *BodyOf(SCNNode *root) {
    for (SCNNode *n in root.childNodes)
        if ([n.geometry.name isEqual:@"Vehicle:body"]) return n.geometry;
    return nil;
}
static SCNGeometry *WheelOf(HVehicleMounted *car) {
    return car.wheels.firstObject.childNodes.firstObject.geometry;
}
static void CheckCars(void) {
    HVehicleArtLibrary *library = [HVehicleArtLibrary new];
    HCarModel *sedan = HCarModel.sedan;
    HVehicleArt *art = [library required:sedan];
    HVehicleFinish finish = {0x407786,0,-1,0};
    HVehicleMounted *first = [art mountOn:SCNNode.node finish:finish];
    SCNGeometry *body = BodyOf(first.near), *wheel = WheelOf(first);
    HCheck(body && wheel && wheel.levelsOfDetail.firstObject.geometry);
    for (int i=0; i<40; ++i) @autoreleasepool {
        HVehicleFinish other = {0x205000+i,0,-1,0};
        HVehicleMounted *twin = [art mountOn:SCNNode.node finish:other];
        HCheck(BodyOf(twin.near)!=body && WheelOf(twin)==wheel);
    }
    HVehicleMounted *second = [art mountOn:SCNNode.node finish:finish lazyNear:YES];
    HCheck(!second.near.childNodes.count && BodyOf(second.far)==BodyOf(first.far));
    HCheck(second.wheels.firstObject!=first.wheels.firstObject && WheelOf(second)==wheel);
    [art ensureNear:second];
    [art ensureNear:second];
    HCheck(BodyOf(second.near)==body && second.near.childNodes.count==first.near.childNodes.count);
    uint32_t damage = HDamageStrike(0,(simd_float2){0,-2.4f},(simd_float2){0,1},8,sedan);
    HCheck(damage);
    [art setDamage:damage model:sedan on:second departing:nil];
    HCheck(BodyOf(first.near)==body && BodyOf(second.near)!=body);
    [art setDamage:0 model:sedan on:second departing:nil];
    HCheck(BodyOf(second.near)==body);
    NSURL *directory = [HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
    NSUInteger matching=0,different=0;
    for (HCarModel *profile in [HCarModel lineupIn:directory error:NULL]) {
        HVehicleArt *other = [library required:profile];
        HVehicleMounted *car = [other mountOn:SCNNode.node finish:finish];
        SCNGeometry *g = WheelOf(car);
        HCheck(g.firstMaterial==wheel.firstMaterial);
        if ([profile.identifier isEqual:@"bahia"]) { HCheck(g==wheel); ++matching; }
        if ([profile.identifier isEqual:@"pico"]) { HCheck(g!=wheel); ++different; }
    }
    HCheck(matching && different);
    puts("PASS shared wheel geometry, distinct sizes, finish churn, deferred mount and independent damage");
}

int main(void) {
    @autoreleasepool { CheckCars(); }
    return 0;
}
