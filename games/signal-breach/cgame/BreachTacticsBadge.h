#pragma once
#import <SceneKit/SceneKit.h>

// Camera-facing, depth-tested badges stay on the actual reachable cells.
SCNNode *BreachTacticsCreateAPBadge(void);
void BreachTacticsSetAPBadgeValue(SCNNode *badge, int remaining);
