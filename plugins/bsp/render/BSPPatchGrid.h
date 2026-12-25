#pragma once
#import <Foundation/Foundation.h>

// Optional compiler output; absence or rejection always means the original 8×8.
NSData *BSPReadPatchGrid(NSURL *mapURL,NSData *map);
const uint8_t *BSPPatchGridLevels(NSData *document, NSData *map, float scale, uint32_t spans);
