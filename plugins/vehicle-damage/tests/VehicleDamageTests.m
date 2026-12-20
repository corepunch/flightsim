#import "../VehicleDamage.h"
#import <assert.h>

static void CheckDent(void) {
    VehicleDentProfile profile = {
        .front = {7, 0, 0}, .halfWidth = 1, .halfLength = 2,
        .hinge = -1, .pillar = 0, .crown = 1.5,
    };
    VehicleDent *dent = [[VehicleDent alloc] initWithProfile:profile];
    simd_float3 nose = [dent point:simd_make_float3(0, 0, -2)];
    assert(simd_distance(nose, simd_make_float3(0, -0.13, -1.54)) < 1e-5f);
    simd_float3 tail = simd_make_float3(0, 0, 2);
    assert(simd_equal([dent point:tail], tail));
    profile.frontLeftDoor = 7;
    VehicleDent *doorDent = [[VehicleDent alloc] initWithProfile:profile];
    simd_float3 door = [doorDent point:simd_make_float3(-1, 0.76, -0.5)];
    assert(simd_distance(door, simd_make_float3(-0.68, 0.76, -0.5)) < 1e-5f);
}

static void CheckMarks(void) {
    CGContextRef maskContext = VehicleDamageCanvas(3, 3);
    CGContextSetRGBFillColor(maskContext, 1, 1, 0, 1);
    CGContextFillRect(maskContext, CGRectMake(0, 0, 3, 3));
    CGImageRef mask = CGBitmapContextCreateImage(maskContext);
    VehicleImpactStamps *stamps = [[VehicleImpactStamps alloc] initWithMask:mask];
    CGContextRef canvas = VehicleDamageCanvas(3, 3);
    CGRect rect = CGRectMake(0, 0, 3, 3);
    VehicleDamageStamp(stamps.scrape, canvas, rect, 1, rect, NO);
    const uint8_t *pixels = CGBitmapContextGetData(canvas);
    assert(pixels[3] == 0 && pixels[4 * 4 + 3] == 232);
    CGContextClearRect(canvas, rect);
    VehicleDamageStamp(stamps.crack, canvas, rect, 1, CGRectMake(1, 1, 1, 1), YES);
    assert(pixels[3] == 0 && pixels[4 * 4] == 225 && pixels[4 * 4 + 3] == 255);
    CGContextRelease(canvas);
    CGImageRelease(mask);
    CGContextRelease(maskContext);
}

static void CheckDebris(void) {
    SCNNode *parent = [SCNNode node], *chassis = [SCNNode node], *piece = [SCNNode node];
    [parent addChildNode:chassis];
    chassis.simdPosition = simd_make_float3(1, 2, 3);
    piece.simdPosition = simd_make_float3(0, 0.12, 0);
    VehiclePanelDebris *debris = [VehiclePanelDebris new];
    [debris launchNode:piece chassis:chassis parent:parent velocity:simd_make_float3(2, 3, -1)
              spinAxis:simd_make_float3(1, 0, 0) spinAngle:M_PI];
    assert(piece.parentNode == parent);
    assert(simd_distance(piece.simdPosition, simd_make_float3(1, 2.12, 3)) < 1e-5f);
    [debris update:0.25f];
    assert(simd_distance(piece.simdPosition, simd_make_float3(1.5, 2.5634375, 2.75)) < 1e-5f);
    [debris update:3.5f];
    assert(fabs(piece.opacity - 0.5) < 1e-5);
    [debris update:0.25f];
    assert(piece.parentNode == nil);
}

int main(void) {
    @autoreleasepool {
        CheckDent();
        CheckMarks();
        CheckDebris();
    }
    return 0;
}
