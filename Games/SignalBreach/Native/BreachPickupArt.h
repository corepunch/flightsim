#pragma once
#import <SceneKit/SceneKit.h>
#import "../Game/BreachRules.h"

// Shared meshes and paint for arena pickups and repair carriers.
@interface BreachPickupArt : NSObject
@property(nonatomic, readonly) SCNMaterial *repairArmor;
- (SCNNode *)nodeForKind:(BreachPickupKind)kind;
- (void)pose:(SCNNode *)node pickup:(const BreachPickup *)pickup time:(float)time;
@end
