#pragma once
#import "LCFacade.h"
#import "LCBuildingSpec.h"
#import "LCTextureCatalog.h"
#import "LCPalette.h"

/// Catalogue dimensions, in metres. The face is centred at x=0 and looks
/// along +Z. Positive projection puts the first band in front of the upper wall.
typedef struct {
    float width, depth, ground, band, projection, parapet;
    int bays, copies, firstRow, awning;
    LCPanel garage;
} LCPhotoLayout;
