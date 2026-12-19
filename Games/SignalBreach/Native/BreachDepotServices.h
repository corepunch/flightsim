#pragma once

#import <SceneKit/SceneKit.h>

// Visual-only fixtures authored on the west faces of the shipped depot.
SCNNode *BreachDepotServices(NSURL *placements, SCNMaterial *inserts, BOOL atlas, SCNMaterial *metal,
                            SCNMaterial *recess, SCNMaterial *cool, SCNMaterial *warm);
