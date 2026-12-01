#pragma once

#import <SceneKit/SceneKit.h>

// Encodes a parts-based model and verifies it using the game decoder.
NSData *PackModel(NSArray<SCNNode *> *nodes);
