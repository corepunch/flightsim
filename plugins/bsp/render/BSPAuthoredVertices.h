#pragma once
#import <Foundation/Foundation.h>
#include <simd/simd.h>

// AVF4 v1 is a render-only companion for the exact compiled Q3 world.
// Header: magic[4], little-endian uint32 version/count, SHA256(BSP)[32].
// One exact finite float4 per Q3 draw vertex, in compiled vertex order.
// Returned pointer borrows the document: the caller keeps it alive while
// copying the authored attributes into immutable native vertex streams.
const float *BSPReadAuthoredVertices(NSData *file,NSData *document,NSUInteger count);
