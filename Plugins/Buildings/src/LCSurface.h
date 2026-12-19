#pragma once
#import <SceneKit/SceneKit.h>
#import "LCFootprint.h"

SCNNode *LCSurfaceNode(NSData *vertices, NSData *indices, SCNMaterial *material, BOOL detail);
