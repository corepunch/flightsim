#pragma once
#import <SceneKit/SceneKit.h>
#import "../Game/BreachRules.h"

// Shared meshes and paint for arena pickups.
@interface BreachPickupArt : NSObject
- (SCNNode *)nodeForKind:(BreachPickupKind)kind;
- (void)pose:(SCNNode *)node pickup:(const BreachPickup *)pickup time:(float)time;
@end
