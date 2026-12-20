#import "Harbor.h"

int HDamageHood(uint32_t damage) {
    return MAX(HDamageAt(damage, HDamageNose),
               MIN(6, MAX(HDamageAt(damage, HDamageLeftFront), HDamageAt(damage, HDamageRightFront))));
}

float HDamagePillar(HCarModel *model) { return model.seat.z + 0.1f; }

uint32_t HDamageStrikeRoof(uint32_t damage, float deltaSpeed) {
    if (deltaSpeed < 2.7f) return damage;
    int steps = 1 + (int)fminf(2, (deltaSpeed - 2.7f) / 2.3f);
    return damage + ((uint32_t)MIN(3 - HDamageRoof(damage), steps) << 30);
}

uint32_t HDamageStrike(uint32_t damage, simd_float2 point, simd_float2 normal, float deltaSpeed, HCarModel *model) {
    if (deltaSpeed < 2.7f) return damage;
    BOOL left = point.x < 0;
    HDamageZone zone;
    if (fabsf(normal.y) >= fabsf(normal.x)) {
        BOOL center = fabsf(point.x) < model.halfSize.x * 0.45f;
        if (point.y < 0) zone = center ? HDamageNose : (left ? HDamageLeftFront : HDamageRightFront);
        else zone = center ? HDamageTail : (left ? HDamageLeftRear : HDamageRightRear);
    } else if (point.y < model.hinge.y) {
        zone = left ? HDamageLeftFront : HDamageRightFront;
    } else if (point.y < HDamagePillar(model)) {
        zone = left ? HDamageFrontLeftDoor : HDamageFrontRightDoor;
    } else if (point.y < HDamagePillar(model) + 1.15f) {
        zone = left ? HDamageRearLeftDoor : HDamageRearRightDoor;
    } else {
        zone = left ? HDamageLeftRear : HDamageRightRear;
    }
    int steps = 1 + (int)fminf(6, (deltaSpeed - 2.7f) / 1.15f);
    int current = HDamageAt(damage, zone);
    // Reserve the final nose level for another heavy impact after the hood buckles.
    int limit = zone == HDamageNose && (current < 5 || deltaSpeed < 9.6f) ? 6 : 7;
    return damage + ((uint32_t)MIN(MAX(0, limit - current), steps) << zone);
}
