#import "LCBuilding.h"

void LCBalcony(LCElevation e, LCFacadeRect door, float depth) {
    // One concrete box at every distance. The wall closes the back and the
    // facade photograph already carries the contact shadow at the threshold.
    float span = fminf(LCFacadeRectHeight(door), fminf(LCFacadeRectWidth(door), depth * 3));
    float thickness = fminf(0.17f, span * 0.085f);
    LCLedgeAO(e, e.balconies, door.l, door.r, door.b, depth, thickness, 0, 0, YES, NULL, LCZERO, nil);
}
