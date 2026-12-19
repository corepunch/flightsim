#pragma once
#import <SceneKit/SceneKit.h>
#import "../src/LCSurface.h"

/// The engine supplies the elevation sampler and the map's surface photograph.
SCNNode *FlightBuildings(NSURL *plans, NSURL *photo, NSURL *textures, float width, LCGround ground);
